#!/usr/bin/env bash
# The folders Games searches (LibraryFolders.swift), with no app and no GUI: a library's own
# folder or its steamapps searched at its steamapps/common, and a folder's status -- a disk not
# connected, a folder not there, one this app may not read. Pass --volumes to also mount a
# throwaway read-only disk image and see it said read-only (hdiutil; nothing else is mounted).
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
        precondition(LibraryFolder.status(of: locked) == .noAccess, "no access")
        precondition(!LibraryFolder.Status.noAccess.readable && LibraryFolder.Status.readOnly(format: "ntfs").readable)
        precondition(LibraryFolder.Status.readOnly(format: "ntfs").words!.contains("NTFS"))
        precondition(LibraryFolder.Status.ok.words == nil)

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

if [[ "${1:-}" == "--volumes" ]]; then
    hdiutil create -size 32m -fs ExFAT -volname MGFTEST "$TEMP/disk.dmg" >/dev/null 2>&1
    MOUNT="$(hdiutil attach -nobrowse "$TEMP/disk.dmg" 2>/dev/null | awk -F'\t' '/\/Volumes\//{print $NF}')"
    mkdir -p "$MOUNT/SteamLibrary/steamapps/common/Some Game"
    hdiutil detach "$MOUNT" >/dev/null 2>&1
    MOUNT="$(hdiutil attach -nobrowse -readonly "$TEMP/disk.dmg" 2>/dev/null | awk -F'\t' '/\/Volumes\//{print $NF}')"
    "$TEMP/test" "$TEMP" "$MOUNT"
else
    "$TEMP/test" "$TEMP"
fi
