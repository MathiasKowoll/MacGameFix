// Fans at full speed for every game.
//
// macOS raises the fans about a minute after a game starts to load its world. By
// then the chip is at 73-78 C, and the kernel's power manager sets a thermal power
// budget that holds the performance cores at 1.8 GHz of 4.5 for minutes. Measured
// on 2026-11-14 with Forza Horizon 6 on an M4 Max: with the fans at their maximum
// from launch, the chip levelled at 66-69 C, the cores stayed at 4.5 GHz and no
// budget was set at all.
//
// The fans are the SMC's, and writing to it needs root. fans/mgf-fans.c is the
// helper: a LaunchDaemon, installed and removed here through macOS's own password
// prompt. It forces the fans while a game NotProton started, or a recomp, is running,
// and hands them back to macOS when none is (helper version 5; the user, 2026-12-14:
// every game, where before a game had to ask). A game leaves its fans to macOS with
// MGF_FANS=0 in its NotProton launch options; a row for it goes into NotProton's panel
// in Steam, where a game's other options are. A Mac with no fans, a MacBook Air, gets
// no switch and no row.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum Fans {
    static let label = "io.github.macgamefix.fans"

    /// MACGAMEFIX_FANS_PREFIX stands in for / in the tests, as MGF_FANS_PREFIX does for the helper.
    static var prefix: String { ProcessInfo.processInfo.environment["MACGAMEFIX_FANS_PREFIX"] ?? "" }
    static var installed: URL { URL(fileURLWithPath: prefix + "/Library/PrivilegedHelperTools/" + label) }
    static var daemonPlist: URL { URL(fileURLWithPath: prefix + "/Library/LaunchDaemons/" + label + ".plist") }
    static var log: URL { URL(fileURLWithPath: prefix + "/var/log/" + label + ".log") }
    /// The helper this app carries.
    static var bundled: URL? { Bundle.main.resourceURL?.appendingPathComponent("fans/" + label) }
    /// NotProton's panel row, in its plugins folder.
    static var notProtonRow: URL { Engine.notproton.appendingPathComponent("plugins/mgf-fans.conf") }

    /// noFans: a Mac with no fans, where there is nothing to install (its rawValue is what
    /// --fans-state prints).
    enum State: String { case absent, outdated, installed, noFans = "nofans" }

    /// The first helper that leaves every game's fans at full speed unless the game opts out, and
    /// reads the "Leave the fans to macOS" row. An older one only forces them for a game that asks.
    static let everyGameVersion = 5

    /// Whether the helper is in place, and whether the app carries a newer one. The helper says
    /// its version itself: every build is signed anew, so two builds of one source are different
    /// files, and comparing them would ask for the password after every update of the app.
    static func state() -> State {
        if fanCount == 0 { return .noFans }
        guard present else { return .absent }
        guard let bundled, let ours = version(of: bundled) else { return .installed }
        // A helper from before it had a version answers nothing: older than any.
        return (version(of: installed) ?? 0) < ours ? .outdated : .installed
    }

    /// Whether a helper is in place, whatever the Mac: one brought by Migration Assistant to a Mac
    /// with no fans is offered for removal.
    static var present: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: installed.path) && fm.fileExists(atPath: daemonPlist.path)
    }

    /// How many fans the Mac has, as the helper this app carries reads them with --fans, which
    /// needs no root: nil when it cannot say (no helper, no SMC), which is taken as a Mac with
    /// fans. Read once: the fans do not come and go.
    static let fanCount: Int? = {
        guard let bundled, FileManager.default.isExecutableFile(atPath: bundled.path) else { return nil }
        let (status, output) = run(bundled.path, ["--fans"], environment: [:])
        // "fans: 2, mode key: Md"
        guard status == 0, output.hasPrefix("fans: ") else { return nil }
        return Int(output.dropFirst(6).prefix { $0.isNumber })
    }()

    /// What a helper answers to --version, or nil when it does not say.
    static func version(of helper: URL) -> Int? {
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { return nil }
        let (status, output) = run(helper.path, ["--version"], environment: [:])
        return status == 0 ? Int(output) : nil
    }

    /// Installs or updates the helper, or removes it, as root: macOS asks for the password.
    /// What went wrong, or nil.
    static func change(install: Bool) -> String? {
        guard let bundled, FileManager.default.isExecutableFile(atPath: bundled.path) else {
            return "This build of MacGameFix carries no fan helper."
        }
        let verb = install ? "--install" : "--remove"
        let status: Int32
        let output: String
        if !prefix.isEmpty {
            // The tests: no root, no prompt, nothing started.
            (status, output) = run(bundled.path, [verb], environment: ["MGF_FANS_PREFIX": prefix])
        } else {
            let quoted = "\"" + bundled.path.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
            let script = "do shell script (quoted form of \(quoted)) & \" \(verb)\" with prompt "
                + "\"MacGameFix \(install ? "installs" : "removes") the helper that runs the fans at full speed while a game runs.\" "
                + "with administrator privileges"
            (status, output) = run("/usr/bin/osascript", ["-e", script], environment: [:])
        }
        if status == 0 {
            stageNotProtonRow(install)
            return nil
        }
        // -128: the user cancelled the password prompt.
        if output.contains("-128") { return "Cancelled." }
        return output.isEmpty ? "The helper could not be \(install ? "installed" : "removed")." : output
    }

    private static func run(_ executable: String, _ arguments: [String], environment: [String: String]) -> (Int32, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        for (k, v) in environment { env[k] = v }
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do { try proc.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (proc.terminationStatus, text)
    }

    /// The row in NotProton's panel, for the games started through it. Only where NotProton is;
    /// taken away with the helper. A panel row's id has to start with NOTPROTON_ (NotProton
    /// refuses the old MGF_FANS one). Whether it wrote the row.
    ///
    /// With a helper of version 5 or later in place every game has the fans at full speed, and
    /// the row is "Leave the fans to macOS" (the user, 2026-12-14): switched on it writes
    /// NOTPROTON_MGF_FANS=0, which the helper reads from NotProton's log. `on = 0` also keeps it
    /// unticked for a game that still has the old row's NOTPROTON_MGF_FANS=1, which asks for what
    /// every game now gets. With an older helper the row stays "Max fan speed", which writes
    /// NOTPROTON_MGF_FANS=1, as that helper only forces the fans for a game that asks: the new row
    /// would say every game has them while none had.
    ///
    /// Both are for a recomp too (the user, 2026-12-09), started by NightSight Recomp's tool: a
    /// row that names no tool is NotProton's Rosetta and FEX ones alone, so the three are named.
    /// For a tool that is not its own NotProton's panel shows only a row that names it and gives
    /// the game something, and switched on it writes the row's env lines, not its id: MGF_FANS=0
    /// (or =max), which the helper reads, and which NotProton's own tools set too.
    @discardableResult
    static func stageNotProtonRow(_ on: Bool) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Engine.notproton.path) else { return false }
        guard on else { try? fm.removeItem(at: notProtonRow); return false }
        let everyGame = (version(of: installed) ?? 0) >= everyGameVersion
        // An older NotProton refuses a row with a field it does not know.
        let grouped = NotProtonRow.knowsGroups()
        var lines = [
            "[NOTPROTON_MGF_FANS]",
            NotProtonRow.label(everyGame ? "Leave the fans to macOS" : "Max fan speed", grouped: grouped),
        ]
        if grouped { lines.append("group = MacGameFix / Performance") }
        lines += [
            everyGame ? "description = The fans wait for macOS, so a hot game may slow down."
                : "description = The Mac's fans run at full speed while this game runs",
            "section = dev",
            everyGame ? "on = 0" : "on = 1",
            "requires = /Library/PrivilegedHelperTools/\(label)",
            everyGame ? "env = MGF_FANS=0" : "env = MGF_FANS=max",
            "tools = rosetta",
            "tools = fex",
            "tools = \(RecompHUDRows.tool)",
        ]
        let row = lines.joined(separator: "\n") + "\n"
        try? fm.createDirectory(at: notProtonRow.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? String(contentsOf: notProtonRow, encoding: .utf8)) != row else { return false }
        return (try? row.write(to: notProtonRow, atomically: true, encoding: .utf8)) != nil
    }

    /// The row kept as this MacGameFix writes it while the helper is in place: an earlier
    /// MacGameFix wrote one NotProton refuses, a NotProton updated since may know groups, and an
    /// updated helper takes the "Leave the fans to macOS" row. On a Mac with no fans there is no
    /// row, and one left there is taken away. What it did, or nil.
    @discardableResult
    static func keepNotProtonRow() -> String? {
        switch state() {
        case .absent: return nil
        case .noFans:
            guard FileManager.default.fileExists(atPath: notProtonRow.path) else { return nil }
            stageNotProtonRow(false)
            return "fans row: removed, this Mac has no fans"
        case .installed, .outdated:
            return stageNotProtonRow(true) ? "fans row: written" : nil
        }
    }

    /// What the helper last said: "a game is running: full speed on", "no game wants full speed:
    /// automatic".
    static func lastLine() -> String {
        guard let text = try? String(contentsOf: log, encoding: .utf8),
              let line = text.split(separator: "\n").last else { return "" }
        return String(line)
    }
}
