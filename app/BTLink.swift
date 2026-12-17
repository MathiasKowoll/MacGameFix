// The controller's Bluetooth link kept awake.
//
// macOS puts a game controller's Bluetooth link into its power saving mode a moment after every
// transfer, which leaves about 5 KB/s each way: rumble costs a game frames, haptics come out
// choppy, and the pad's input stops for about 73 ms every 3 s. bluetoothd leaves a car stereo
// awake, and a device remembered as "Car Kit" counts as one. btlink/mgf-btlink.c is the helper
// that gives the paired pads that name and keeps it through restarts and macOS updates: a
// LaunchDaemon, installed and removed here through macOS's own password prompt, like the fan
// helper. It needs Full Disk Access, which the person gives it in System Settings: MacGameFix
// itself never needs it. Measured on 2026-12-17 (docs/bluetooth-link.md): input 60 -> about 600
// reports a second, output about ten times, the 3 s gap gone, and rumble no longer costs
// Marvel's Spider-Man 2 frames.
//
// A rename in System Settings › Bluetooth does not do it: that is an alias, and bluetoothd keeps
// the pad a gamepad (measured the same day, with bluetoothd restarted).
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

enum BTLink {
    static let label = "io.github.macgamefix.btlink"

    /// MACGAMEFIX_BTLINK_PREFIX stands in for / in the tests, as MGF_BTLINK_PREFIX does for the helper.
    static var prefix: String { ProcessInfo.processInfo.environment["MACGAMEFIX_BTLINK_PREFIX"] ?? "" }
    /// A bare program, as macOS expects one in PrivilegedHelperTools. Its own Info.plist names
    /// MacGameFix as its app, so macOS counts its file access as MacGameFix's: MacGameFix is what
    /// the person gives Full Disk Access (macOS 27 keeps a helper of its own out of that list).
    static var installed: URL { URL(fileURLWithPath: prefix + "/Library/PrivilegedHelperTools/" + label) }
    static var daemonPlist: URL { URL(fileURLWithPath: prefix + "/Library/LaunchDaemons/" + label + ".plist") }
    static var folder: URL { URL(fileURLWithPath: prefix + "/Library/Application Support/MacGameFix/btlink") }
    /// The helper this app carries.
    static var bundled: URL? { Bundle.main.resourceURL?.appendingPathComponent("btlink/" + label) }

    /// The two pads it knows, by their USB product IDs.
    enum Model: String, CaseIterable, Identifiable {
        case dualsense, edge
        var id: String { rawValue }
        var productID: String { self == .dualsense ? "0x0CE6" : "0x0DF2" }
        var title: String { self == .dualsense ? "DualSense" : "DualSense Edge" }
    }

    /// A paired pad, as System Information lists it: no permission needed.
    struct Pad: Identifiable, Equatable {
        let model: Model
        let connected: Bool
        /// Its link is awake: macOS takes it for a car stereo.
        let awake: Bool
        var id: String { model.rawValue + (connected ? "-on" : "-off") }
    }

    enum State: Equatable { case absent, outdated, installed }

    /// What the helper last wrote: its state word and a sentence, or nil when it wrote nothing yet.
    struct Status: Equatable {
        let state: String
        let note: String
        let when: Date?
    }

    static var present: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: installed.path) && fm.fileExists(atPath: daemonPlist.path)
    }

    static func state() -> State {
        guard present else { return .absent }
        guard let bundled, let ours = version(of: bundled) else { return .installed }
        return (version(of: installed) ?? 0) < ours ? .outdated : .installed
    }

    static func version(of helper: URL) -> Int? {
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { return nil }
        let (status, output) = run(helper.path, ["--version"], environment: [:])
        return status == 0 ? Int(output) : nil
    }

    /// The pads switched on in the helper's settings.
    static func switchedOn() -> Set<Model> {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("pads"), encoding: .utf8) else { return [] }
        return Set(Model.allCases.filter { text.contains($0.rawValue) })
    }

    static func status() -> Status? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("status"), encoding: .utf8) else { return nil }
        var fields: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            fields[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        guard let state = fields["state"] else { return nil }
        let when = fields["when"].flatMap(TimeInterval.init).map { Date(timeIntervalSince1970: $0) }
        return Status(state: state, note: fields["note"] ?? "", when: when)
    }

    /// The paired DualSense pads, read from System Information. MACGAMEFIX_BTLINK_PROFILE names a
    /// file with its JSON, for the tests.
    static func pads() -> [Pad] {
        let data: Data?
        if let file = ProcessInfo.processInfo.environment["MACGAMEFIX_BTLINK_PROFILE"] {
            data = try? Data(contentsOf: URL(fileURLWithPath: file))
        } else {
            let (status, output) = run("/usr/sbin/system_profiler", ["-json", "SPBluetoothDataType"], environment: [:])
            data = status == 0 ? output.data(using: .utf8) : nil
        }
        return parse(data)
    }

    static func parse(_ data: Data?) -> [Pad] {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let report = (root["SPBluetoothDataType"] as? [[String: Any]])?.first else { return [] }
        var found: [Pad] = []
        for (section, connected) in [("device_connected", true), ("device_not_connected", false)] {
            for entry in report[section] as? [[String: Any]] ?? [] {
                for case let fields as [String: Any] in entry.values {
                    let product = (fields["device_productID"] as? String ?? "").uppercased().replacingOccurrences(of: "0X", with: "0x")
                    guard (fields["device_vendorID"] as? String ?? "").uppercased() == "0X054C",
                          let model = Model.allCases.first(where: { $0.productID == product }) else { continue }
                    found.append(Pad(model: model, connected: connected,
                                     awake: (fields["device_minorType"] as? String) == "Car Stereo"))
                }
            }
        }
        return found
    }

    /// Installs the helper for these pads, or removes it when there are none: macOS asks for the
    /// password. What went wrong, or nil.
    static func change(_ models: Set<Model>) -> String? {
        guard let bundled, FileManager.default.isExecutableFile(atPath: bundled.path) else {
            return "This build of MacGameFix carries no Bluetooth link helper."
        }
        let args = models.isEmpty ? ["--remove"]
            : ["--install", Model.allCases.filter(models.contains).map(\.rawValue).joined(separator: ",")]
        // A remove runs the helper that is in place: it is the one with Full Disk Access.
        let program = models.isEmpty && present ? installed.path : bundled.path
        let status: Int32
        let output: String
        if !prefix.isEmpty {
            (status, output) = run(program, args, environment: ["MGF_BTLINK_PREFIX": prefix])
        } else {
            let quoted = "\"" + program.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
            let script = "do shell script (quoted form of \(quoted)) & \" \(args.joined(separator: " "))\" with prompt "
                + "\"MacGameFix \(models.isEmpty ? "removes" : "installs") the helper that keeps the controller's Bluetooth link awake.\" "
                + "with administrator privileges"
            (status, output) = run("/usr/bin/osascript", ["-e", script], environment: [:])
        }
        if status == 0 { return nil }
        if output.contains("-128") { return "Cancelled." }
        return output.isEmpty ? "The helper could not be \(models.isEmpty ? "removed" : "installed")." : output
    }

    /// System Settings › Privacy & Security › Full Disk Access.
    static func openFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// MacGameFix in the Finder, to drag into the Full Disk Access list.
    static func revealHelper() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// The sentence under the switch, from the helper's status and the pads macOS lists.
    static func line(status: Status?, pads: [Pad], on: Set<Model>) -> String {
        guard let status else { return "The helper has not looked at the pads yet." }
        switch status.state {
        case "no-access":
            return "MacGameFix needs Full Disk Access for the helper to change the pads' names. Turn it on below; the helper looks again within a minute."
        case "waiting-game":
            return "A pad needs its name again. The helper waits until no game runs, as restarting Bluetooth drops the pad."
        case "held":
            return "macOS gave a pad its own name back three times this hour. The helper waits an hour before it tries again."
        case "error":
            return status.note.isEmpty ? "The helper could not change the pads." : status.note
        case "no-pad", "no-list":
            return "No paired " + on.map(\.title).sorted().joined(separator: " or ") + " yet. Pair one, and the helper renames it."
        default:
            let awake = pads.filter { on.contains($0.model) && $0.awake }
            let asleep = pads.filter { on.contains($0.model) && !$0.awake }
            if asleep.isEmpty && !awake.isEmpty { return "Awake: the link stays at full speed." }
            if !asleep.isEmpty { return "Renamed. If the pad is still asleep, switch it off and on again with the PS button." }
            return status.note
        }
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
}
