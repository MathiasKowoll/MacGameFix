#!/usr/bin/env bash
# Test the report's serialization without game installations or a GUI.
# Pass --integration after build-app.sh to test discovery in an isolated home.
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
cat > "$TEMP/Test.swift" <<'SWIFT'
import Foundation
@main enum Test {
    static func main() throws {
        let name = "Game | \"quoted\"\nsecond line"
        let report = GamesReport(appVersion: "test", games: [.init(name: name,
            executable: "game.exe", requirement: "D3DMetal", manualInstall: false,
            needsPrefix: true, prefixCount: 2)])
        let data = try report.encoded()
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(root["schemaVersion"] as? Int == 1)
        precondition(root["appVersion"] as? String == "test")
        let game = (root["games"] as! [[String: Any]])[0]
        precondition(game["name"] as? String == name)
        precondition(game["prefixCount"] as? Int == 2)
        precondition(Set(game.keys) == Set(["name", "executable", "requirement", "manualInstall", "needsPrefix", "prefixCount"]))
        let empty = try GamesReport(appVersion: "test", games: []).encoded()
        let object = try JSONSerialization.jsonObject(with: empty) as! [String: Any]
        precondition((object["games"] as! [Any]).isEmpty)
        let secondEncoding = try report.encoded()
        precondition(data == secondEncoding)
        print("games-report-json serialization checks passed")
    }
}
SWIFT
swiftc "$HERE/GamesReport.swift" "$TEMP/Test.swift" -parse-as-library -o "$TEMP/test"
"$TEMP/test"

if [[ "${1:-}" == "--integration" ]]; then
    BIN="$HERE/MacGameFix.app/Contents/MacOS/MacGameFix"
    [[ -x "$BIN" ]] || { echo "build MacGameFix.app first (build-app.sh)" >&2; exit 1; }
    export MACGAMEFIX_HOME="$TEMP/home"
    mkdir -p "$MACGAMEFIX_HOME"
    "$BIN" --games-report-json > "$TEMP/empty.json"
    GAME="$MACGAMEFIX_HOME/Library/Application Support/Steam/steamapps/common/The Witcher 3"
    mkdir -p "$GAME/bin/x64_dx12"
    touch "$GAME/bin/x64_dx12/witcher3.exe"
    "$BIN" --games-report-json > "$TEMP/game.json"

    # Move the game out of the default library. Pass the same array of folder
    # paths as Add Folder uses, in Foundation's process-local argument domain.
    EXTRA="$TEMP/Added games"
    mkdir -p "$EXTRA"
    mv "$GAME" "$EXTRA/"
    "$BIN" --games-report-json > "$TEMP/no-extra.json"
    "$BIN" --games-report-json -extraFolders "(\"$EXTRA\")" > "$TEMP/extra.json"
    "$BIN" --games-report -extraFolders "(\"$EXTRA\")" > "$TEMP/extra.txt"

    python3 - "$TEMP" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
empty = json.loads((root / 'empty.json').read_text())
assert empty['schemaVersion'] == 1 and empty['games'] == []
assert json.loads((root / 'no-extra.json').read_text())['games'] == []
for filename in ('game.json', 'extra.json'):
    text = (root / filename).read_text()
    report = json.loads(text)
    assert report['schemaVersion'] == 1
    assert any(g['executable'] == 'witcher3.exe' for g in report['games']), filename
    assert str(root) not in text, filename
    assert all(set(g) == {'name', 'executable', 'requirement', 'manualInstall', 'needsPrefix', 'prefixCount'} for g in report['games'])
assert 'The Witcher 3: Wild Hunt | ' in (root / 'extra.txt').read_text()
print('games-report-json isolated discovery checks passed')
PY
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :MacGameFixGamesReportSchemaVersion' "$HERE/MacGameFix.app/Contents/Info.plist")" == 1 ]]
fi
