#!/usr/bin/env bash
# The folders Games searches (LibraryFolders.swift), with no app and no GUI: a library's own
# folder or its steamapps searched at its steamapps/common, a folder's status -- a disk not
# connected, a folder not there, one this app may not read, and which privacy switch guards it --
# and one scan's folders (LibraryFolder.Searched), with a library root saved before 2026-12-09.
# Pass --volumes to also mount a throwaway read-only disk image and see it said read-only
# (hdiutil; nothing else is mounted). Pass --integration after build-app.sh to also search added
# folders with the app (Libraries.all) in a throwaway home, as test-games-report-json.sh does.
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TEMP="$(mktemp -d)"
MOUNT=""
trap '[ -n "$MOUNT" ] && hdiutil detach "$MOUNT" >/dev/null 2>&1; chmod -R u+rwx "$TEMP" 2>/dev/null; rm -rf "$TEMP"' EXIT

cat > "$TEMP/Test.swift" <<'SWIFT'
import Foundation
@main enum Test {
    static func main() {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let fm = FileManager.default
        let lib = root.appendingPathComponent("SteamLibrary")
        let common = lib.appendingPathComponent("steamapps/common")
        let game = common.appendingPathComponent("Some Game")
        try! fm.createDirectory(at: game, withIntermediateDirectories: true)
        let other = root.appendingPathComponent("Games by hand")
        try! fm.createDirectory(at: other, withIntermediateDirectories: true)

        // A: what a chosen folder is searched as.
        precondition(LibraryFolder.common(for: lib).path == common.path, "library root")
        precondition(LibraryFolder.common(for: lib.appendingPathComponent("steamapps")).path == common.path, "steamapps")
        precondition(LibraryFolder.common(for: common).path == common.path, "steamapps/common")
        precondition(LibraryFolder.common(for: game).path == game.path, "game folder")
        precondition(LibraryFolder.common(for: other).path == other.path, "other folder")

        // B: a folder's status.
        precondition(LibraryFolder.status(of: common) == .ok, "readable")
        precondition(LibraryFolder.status(of: root.appendingPathComponent("gone")) == .missing, "missing")
        let unplugged = URL(fileURLWithPath: "/Volumes/MGF No Such Disk \(getpid())/SteamLibrary/steamapps/common")
        precondition(LibraryFolder.status(of: unplugged) == .notMounted(volume: "MGF No Such Disk \(getpid())"), "not mounted")
        let locked = root.appendingPathComponent("locked")
        try! fm.createDirectory(at: locked, withIntermediateDirectories: true)
        chmod(locked.path, 0)
        precondition(LibraryFolder.status(of: locked) == .noAccess(privacy: nil), "no access")
        precondition(!LibraryFolder.Status.noAccess(privacy: nil).readable && LibraryFolder.Status.readOnly(format: "ntfs").readable)
        precondition(LibraryFolder.Status.readOnly(format: "ntfs").words!.contains("NTFS"))

        // The privacy switch named for a refused folder is the one for where it is (2026-12-14).
        let home = "/Users/someone"
        func guarded(_ path: String, local: Bool? = true) -> String? {
            LibraryFolder.privacySwitch(for: path, home: home, local: local)
        }
        precondition(guarded("/Users/someone/Documents/SteamLibrary/steamapps/common") == "Documents Folder", "documents")
        precondition(guarded("/Users/someone/documents") == "Documents Folder", "documents, any case")
        precondition(guarded("/Users/someone/Desktop/Games") == "Desktop Folder", "desktop")
        precondition(guarded("/Users/someone/Downloads/SteamLibrary/steamapps/common") == "Downloads Folder", "downloads")
        precondition(guarded("/Users/someone/Documents Old/SteamLibrary") == nil, "a name that starts the same")
        precondition(guarded("/Users/someone/Games/SteamLibrary") == nil, "home, unguarded")
        precondition(guarded("/Users/other/Documents/SteamLibrary") == nil, "another user's home")
        precondition(guarded("/Volumes/Disk/SteamLibrary", local: true) == "Removable Volumes", "removable")
        precondition(guarded("/Volumes/Share/SteamLibrary", local: false) == "Network Volumes", "network")
        precondition(guarded("/Volumes/Disk/SteamLibrary", local: nil) == "Removable or Network Volumes", "volume, unknown")
        let documents = LibraryFolder.Status.noAccess(privacy: "Documents Folder").words!
        precondition(documents.contains("Documents Folder") && !documents.contains("Volumes"), "documents words")
        let unguarded = LibraryFolder.Status.noAccess(privacy: nil).words!
        precondition(unguarded.contains("permissions") && !unguarded.contains("Privacy"), "unguarded words")
        precondition(!LibraryFolder.userHome.isEmpty)

        // A folder not there is said only of one the user added; the rest of every one.
        precondition(LibraryFolder.said(.missing, added: false) == nil, "default folder never there")
        precondition(LibraryFolder.said(.missing, added: true) == .missing, "added folder gone")
        precondition(LibraryFolder.said(.notMounted(volume: "X"), added: false) == .notMounted(volume: "X"), "vdf disk unplugged")
        precondition(LibraryFolder.said(.noAccess(privacy: "Documents Folder"), added: false) == .noAccess(privacy: "Documents Folder"), "vdf folder refused")
        precondition(LibraryFolder.said(nil, added: true) == nil)
        precondition(LibraryFolder.notice(unsearched: 0) == nil)
        precondition(LibraryFolder.notice(unsearched: 1)!.hasPrefix("One folder"))
        precondition(LibraryFolder.notice(unsearched: 2)!.hasPrefix("2 folders"))
        precondition(LibraryFolder.Status.ok.words == nil)

        // C: one scan's folders, from one mapping. A library's own folder saved before 2026-12-09
        // is searched at its steamapps/common and keeps its Remove button there; the default
        // Steam folder is listed and has none, and it is not said missing.
        let gone = root.appendingPathComponent("gone by hand")
        let saved = [lib, other, gone]
        let mapping = LibraryFolder.mapping(saved)
        precondition(mapping.map(\.searched.path) == [common.path, other.path, gone.path], "mapping")
        let steamDefault = root.appendingPathComponent("Steam/steamapps/common")
        let libs = [steamDefault] + mapping.map(\.searched)
        let searched = LibraryFolder.Searched(libraries: libs, mapping: mapping)
        precondition(Set(searched.added.keys).isSubset(of: Set(searched.status.keys)), "one set of keys")
        precondition(searched.isAdded(common) && !searched.isAdded(lib), "old root's Remove at steamapps/common")
        precondition(searched.added[LibraryFolder.key(common)]!.map(\.path) == [lib.path], "old root kept as saved")
        precondition(searched.isAdded(other) && searched.isAdded(gone) && !searched.isAdded(steamDefault))
        precondition(searched.state(of: common) == .ok && searched.state(of: other) == .ok, "readable")
        precondition(searched.state(of: steamDefault) == nil, "default folder never there")
        precondition(searched.state(of: gone) == .missing, "added folder gone")
        precondition(searched.notice == LibraryFolder.notice(unsearched: 1), "notice from the same statuses")
        precondition(searched.removing(common, from: saved).map(\.path) == [other.path, gone.path], "remove the old root")
        precondition(searched.removing(other, from: saved).map(\.path) == [lib.path, gone.path], "remove a folder")
        // Saved both ways, one library is one row, and its Remove takes both.
        let twice = LibraryFolder.mapping([lib, common])
        let both = LibraryFolder.Searched(libraries: [common], mapping: twice)
        precondition(both.added[LibraryFolder.key(common)]!.count == 2 && both.removing(common, from: [lib, common]).isEmpty)
        precondition(LibraryFolder.Searched().notice == nil && LibraryFolder.Searched().libraries.isEmpty)

        if CommandLine.arguments.count > 2 {
            let mounted = URL(fileURLWithPath: CommandLine.arguments[2])
            let status = LibraryFolder.status(of: mounted.appendingPathComponent("SteamLibrary/steamapps/common"))
            precondition(status == .readOnly(format: "exfat"), "read-only disk: \(status)")
            print("read-only disk image checks passed")
        }
        print("library folder checks passed")
    }
}
SWIFT
swiftc "$HERE/LibraryFolders.swift" "$TEMP/Test.swift" -parse-as-library -o "$TEMP/test"

VOLUMES=0 INTEGRATION=0
for arg in "$@"; do
    case "$arg" in
        --volumes) VOLUMES=1 ;;
        --integration) INTEGRATION=1 ;;
        *) echo "usage: $0 [--volumes] [--integration]" >&2; exit 2 ;;
    esac
done

if [[ $VOLUMES == 1 ]]; then
    hdiutil create -size 32m -fs ExFAT -volname MGFTEST "$TEMP/disk.dmg" >/dev/null 2>&1
    MOUNT="$(hdiutil attach -nobrowse "$TEMP/disk.dmg" 2>/dev/null | awk -F'\t' '/\/Volumes\//{print $NF}')"
    mkdir -p "$MOUNT/SteamLibrary/steamapps/common/Some Game"
    hdiutil detach "$MOUNT" >/dev/null 2>&1
    MOUNT="$(hdiutil attach -nobrowse -readonly "$TEMP/disk.dmg" 2>/dev/null | awk -F'\t' '/\/Volumes\//{print $NF}')"
    "$TEMP/test" "$TEMP" "$MOUNT"
else
    "$TEMP/test" "$TEMP"
fi

if [[ $INTEGRATION == 1 ]]; then
    # Libraries.all with the app: folders added (-extraFolders, in Foundation's process-local
    # argument domain, which only a MACGAMEFIX_HOME reads) are searched through LibraryFolder.common.
    BIN="$HERE/MacGameFix.app/Contents/MacOS/MacGameFix"
    [[ -x "$BIN" ]] || { echo "build MacGameFix.app first (build-app.sh)" >&2; exit 1; }
    export MACGAMEFIX_HOME="$TEMP/home"
    mkdir -p "$MACGAMEFIX_HOME"
    LIB="$TEMP/Old Library"
    GAME="$LIB/steamapps/common/The Witcher 3"
    mkdir -p "$GAME/bin/x64_dx12"
    touch "$GAME/bin/x64_dx12/witcher3.exe"
    report() { "$BIN" --games-report-json "$@"; }
    report > "$TEMP/none.json"
    # A library root, as Add Folder... saved it before 2026-12-09.
    report -extraFolders "(\"$LIB\")" > "$TEMP/root.json"
    report -extraFolders "(\"$LIB/steamapps\")" > "$TEMP/steamapps.json"
    report -extraFolders "(\"$LIB/steamapps/common\")" > "$TEMP/common.json"
    # The same library saved both ways is searched once.
    report -extraFolders "(\"$LIB\", \"$LIB/steamapps/common\")" > "$TEMP/both.json"
    python3 - "$TEMP" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
def found(name):
    return sum(g['executable'] == 'witcher3.exe' for g in json.loads((root / name).read_text())['games'])
assert found('none.json') == 0, 'none'
for name in ('root.json', 'steamapps.json', 'common.json', 'both.json'):
    assert found(name) == 1, name
print('added folders checks passed with the app')
PY
fi
