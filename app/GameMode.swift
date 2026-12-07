// What "Game Mode for CrossOver's games" left on a Mac, taken away.
//
// Until 2026-11-28 MacGameFix had a switch that made macOS turn Game Mode on for a game started
// from a CrossOver bottle. A game in CrossOver is in no app: CrossOver's ntdll (CW HACK 22144,
// create_preloader_link in dlls/ntdll/unix/loader.c) starts each process again from a link named
// after its exe, in $TMPDIR/winetemp-<inode>-<size>-<mtime>-<nsec>/ of the loader, and keeps a
// link that is already there. The switch left one for each game's exe, pointing at a copy of the
// loader inside a bundle that says it is a game, under Application Support/MacGameFix/GameMode.
//
// It was taken out because NotProton does this for the games it runs, by itself and for every
// one of them, with NOTPROTON_GAME_MODE=0 to leave a game out; the switch reached only games
// started from CrossOver's own bottles, and knew CrossOver 26.1, 26.3 and two Previews, not the
// current one (27.0.0.41303). What it measured is still true and is in docs/notproton.md: Game Mode
// doubles what a DualSense's Bluetooth link carries.
//
// What is kept here is the way out: on a Mac where the switch was on, the links and the bundles
// are taken away, once, by the agent or the window.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum GameMode {
    static var root: URL { Paths.support.appendingPathComponent("GameMode") }

    /// The user's temporary folder, as ntdll asks for it; MACGAMEFIX_TEMP_DIR for the tests.
    static var temporary: URL {
        if let dir = ProcessInfo.processInfo.environment["MACGAMEFIX_TEMP_DIR"] { return URL(fileURLWithPath: dir) }
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0 else {
            return URL(fileURLWithPath: NSTemporaryDirectory())
        }
        return URL(fileURLWithPath: String(cString: buffer))
    }

    /// Whether the switch left anything: its folder is there.
    static var left: Bool { FileManager.default.fileExists(atPath: root.path) }

    /// Takes every link of ours out of ntdll's folders, and the bundles with them. A link of
    /// somebody else's, and ntdll's own, stay. Whether there was anything to take.
    @discardableResult
    static func remove() -> Bool {
        guard left else { return false }
        let fm = FileManager.default
        for dir in (try? fm.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)) ?? []
        where dir.lastPathComponent.hasPrefix("winetemp-") {
            for link in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                if let to = try? fm.destinationOfSymbolicLink(atPath: link.path), to.hasPrefix(root.path) {
                    try? fm.removeItem(at: link)
                }
            }
        }
        try? fm.removeItem(at: root)
        return true
    }
}
