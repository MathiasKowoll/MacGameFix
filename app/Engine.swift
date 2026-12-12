// The Wine modules: the one part of MacGameFix that changes CrossOver itself.
//
// Patched Wine files (engine/README.md) go into a CrossOver app or a NotProton
// runner. They are two improvements, each installed and removed on its own: the
// DualSense's controls, turned on and off in the CrossOver tab's Improvements, and Rosetta's
// CPU for copy protection, which is no longer put into a CrossOver and can only be
// taken out of one that has it (EnginePart.offered). Of the CrossOver apps, MacGameFix keeps
// up the latest CrossOver Preview's alone (the user, 2026-12-08): the stable CrossOver (26.3)
// and the older Previews left the catalog, and an app of theirs is told so (Engine.notKeptUp),
// with what an earlier install left in it still taken out on request, never unasked.
// As with the game fixes, the app decides nothing: engine-modules.sh,
// carried in the catalog with the modules, answers --status, installs on a plain
// run and undoes with --restore, for one improvement with --part. This file finds
// the places they can go and runs it.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SwiftUI

/// A CrossOver the modules can go into: an app, or a NotProton runner.
struct EngineTarget: Identifiable, Hashable {
    /// The folder that holds lib/wine.
    let root: URL
    /// CrossOver's build, as CFBundleVersion and the runner folders name it.
    let build: String
    /// "CrossOver Preview 20261006", or "NotProton runner crossover-27.0.0.41069-fex".
    let name: String
    /// The app, for a CrossOver app; nil for a runner.
    let app: URL?
    /// Whether it has the FEX (arm64) side as well as the Intel one.
    let fex: Bool
    /// How people tell the release apart: "Preview 20261006", or "26.3" for a stable one.
    var release: String = ""

    var id: String { root.path }
    /// The folder with symlinks resolved, as the settings keep it: /var and
    /// /private/var are one place.
    var key: String { root.resolvingSymlinksInPath().path }
}

/// One improvement the Wine modules make, installed and removed on its own
/// (engine-modules.sh --part).
enum EnginePart: String, CaseIterable, Identifiable {
    case controls, rosetta

    var id: String { rawValue }
    var argument: String { "--part=\(rawValue)" }

    /// The improvements MacGameFix still puts into a CrossOver. Rosetta's CPU for copy protection
    /// is no longer one (the user, 2026-12-06: it is no longer for CrossOver; under NotProton a
    /// game gets the same from the Engine fixes row). So Improvements has no section for it, the
    /// agent neither installs it nor puts it back, and Update All leaves it alone. A CrossOver
    /// that still has it from an earlier version is not listed either (a list with a Remove
    /// button was there for a day; the user took it out, 2026-12-06): it keeps the files until a
    /// CrossOver update replaces them, or engine-modules.sh --restore --part=rosetta takes them
    /// out by hand. The installer and the command line still know the part, and the reports
    /// still say where it is.
    static let offered: [EnginePart] = [.controls]

    var title: String {
        switch self {
        case .controls: return "DualSense controllers"
        case .rosetta: return "Copy protection under Rosetta"
        }
    }

    /// What it does, in one line under its title.
    var summary: String {
        switch self {
        case .controls: return "Haptics, adaptive triggers, Bluetooth as a cable and XInput vibration."
        case .rosetta: return "Rosetta's CPU as copy protection expects it."
        }
    }

    /// The longer account, for the section's help.
    var detail: String {
        switch self {
        case .controls:
            return "Patched Wine modules for the DualSense. Game Feel sets the options per game."
        case .rosetta:
            return "Patched Wine modules no longer put into a CrossOver app. NotProton's runner for CrossOver Preview "
                + "20261015 still takes them for Forza Horizon 6; elsewhere a game gets its fix from its own row in NotProton."
        }
    }

    /// Its symbol beside the title.
    var symbol: String {
        switch self {
        case .controls: return "gamecontroller"
        case .rosetta: return "cpu"
        }
    }

    /// The one thing to know under its switches.
    var footer: String {
        switch self {
        case .controls: return "Quit a CrossOver's games before changing it."
        case .rosetta: return "Intel side only."
        }
    }

    /// The short name in a status line or a log.
    var short: String {
        switch self {
        case .controls: return "controllers"
        case .rosetta: return "Rosetta CPU"
        }
    }

    /// Whether a build of the modules carries this improvement, from its file list.
    func carried(by build: EngineBuild) -> Bool {
        switch self {
        case .controls: return build.files.keys.contains { $0.hasSuffix("unix/winecoreaudio.so") }
        case .rosetta: return build.files.keys.contains("x86_64-unix/ntdll.so")
        }
    }
}

/// The installer's word for one CrossOver.
enum EngineState: Equatable {
    case unknown, installed, outdated, half, absent, noModules

    var label: String {
        switch self {
        case .unknown: return "…"
        case .installed: return "Installed"
        case .outdated: return "Update available"
        case .half: return "Partly installed"
        case .absent: return "Not installed"
        case .noModules: return "Not available for this build yet"
        }
    }

    var color: Color {
        switch self {
        case .installed: return .green
        case .outdated, .half: return .orange
        default: return .secondary
        }
    }
}

/// One CrossOver build the catalog carries modules for, from engine-modules.json.
struct EngineBuild: Decodable {
    let build: String
    let crossover: String
    let wine: String
    let files: [String: String]
    /// "maintained" or "kept" (engine/support.json); a catalog older than that file says nothing.
    var support: String?

    /// The same for the build's CrossOver apps: "maintained" for the latest CrossOver Preview's,
    /// "none" for a build kept for its NotProton runner alone (from 2026-12-08: no CrossOver app
    /// of it gets modules, app/bundle-engine.py). An older catalog says "kept" for an app that
    /// still got the modules as last built, or nothing, where apps go by `support`.
    var appSupport: String?

    /// An older Preview's modules: they stay as they were last built, and nothing new is
    /// built or checked for them. The latest CrossOver Preview is maintained.
    var kept: Bool { support == "kept" }

    /// Whether a CrossOver app of this build gets no modules at all (appSupport "none").
    func dropped(for target: EngineTarget) -> Bool { target.app != nil && appSupport == "none" }

    /// Whether this CrossOver's modules are only kept: a CrossOver app goes by `appSupport`,
    /// a runner by `support`.
    func kept(for target: EngineTarget) -> Bool {
        kept || (target.app != nil && appSupport == "kept")
    }
}

enum Engine {
    static let script = "engine-modules.sh"
    /// CrossOver's own files, kept while the modules are in.
    static var backups: URL { Paths.support.appendingPathComponent("engine-backup") }
    /// NotProton's folder, which holds its runners.
    static var notproton: URL { Paths.home.appendingPathComponent("Library/Application Support/notproton") }

    /// A value of a CrossOver .conf file, written as "Key" = "value".
    static func confValue(_ key: String, in conf: String) -> String? {
        for line in conf.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("\"\(key)\"") else { continue }
            let parts = t.split(separator: "\"", omittingEmptySubsequences: false)
            if parts.count >= 4 { return String(parts[3]) }
        }
        return nil
    }

    /// What a CrossOver whose modules are only kept is told, wherever it is listed.
    static let keptNote = "No longer maintained"
    static let keptDetail = "Its modules stay as they were last built: nothing new is built or tested for this CrossOver. "
        + "MacGameFix keeps up the latest CrossOver Preview alone."

    /// Why MacGameFix keeps nothing up any more in this CrossOver app, in plain words, or nil: an
    /// app of a build the catalog keeps for its NotProton runner alone, or of a Preview older than
    /// the one it maintains, or a stable CrossOver the catalog has no modules for (26.3 from
    /// 2026-12-08: the user, MacGameFix keeps up CrossOver Preview alone). A Preview newer than the
    /// catalog's has nil: its modules may come. Nil too while the catalog says nothing, so that an
    /// unread catalog is no reason. What to do next depends on what else is installed (`among`):
    /// with a CrossOver Preview app MacGameFix keeps up already there, it says to use that one;
    /// without, to install CrossOver Preview, or to update it for an older Preview's app.
    static func notKeptUp(_ target: EngineTarget, builds: [EngineBuild], among targets: [EngineTarget] = []) -> String? {
        guard target.app != nil, !builds.isEmpty else { return nil }
        let preview = target.release.hasPrefix("Preview")
        let behind: Bool
        if let build = builds.first(where: { $0.build == target.build }) {
            behind = build.dropped(for: target)
        } else if preview {
            let maintained = builds.filter { !$0.kept }.map(\.build)
            behind = !maintained.isEmpty
                && maintained.allSatisfy { target.build.compare($0, options: .numeric) == .orderedAscending }
        } else {
            behind = true
        }
        guard behind else { return nil }
        let head = preview ? "MacGameFix no longer keeps up CrossOver \(target.release): it keeps up the latest CrossOver Preview alone."
            : "MacGameFix no longer keeps up CrossOver \(target.release)."
        if let current = keptUpApp(among: targets, builds: builds) {
            return head + " It keeps up \(current.name), which you have: play with that one, and turn DualSense controllers on for it in the CrossOver tab."
        }
        return head + (preview ? " Update CrossOver Preview to keep using MacGameFix with CrossOver."
            : " Install CrossOver Preview to keep using MacGameFix with CrossOver.")
    }

    /// The CrossOver app MacGameFix keeps up, of those found, if one is: a CrossOver Preview app of a
    /// build the catalog maintains.
    static func keptUpApp(among targets: [EngineTarget], builds: [EngineBuild]) -> EngineTarget? {
        targets.first { target in
            target.app != nil && target.release.hasPrefix("Preview")
                && builds.contains { $0.build == target.build && !$0.kept(for: target) && !$0.dropped(for: target) }
        }
    }

    /// The latest CrossOver Preview the catalog maintains, as people tell it apart ("20261111"), or nil.
    /// Not its major version: every Preview MacGameFix ever had modules for is a 27.
    static func keptUpPreview(_ builds: [EngineBuild]) -> String? {
        builds.filter { !$0.kept && $0.appSupport != "none" && $0.crossover.contains("Preview") }
            .max { $0.build.compare($1.build, options: .numeric) == .orderedAscending }
            .map { $0.crossover.replacingOccurrences(of: "CrossOver Preview", with: "").trimmingCharacters(in: .whitespaces) }
    }

    static func builds(in catalog: URL) -> [EngineBuild] {
        struct Table: Decodable { let builds: [EngineBuild] }
        let data = (try? Data(contentsOf: catalog.appendingPathComponent("engine-modules.json"))) ?? Data()
        return (try? JSONDecoder().decode(Table.self, from: data))?.builds ?? []
    }

    /// Every CrossOver app in /Applications and ~/Applications, and every
    /// NotProton runner.
    /// The release, from the BuildTag CodeWeavers writes into every CrossOver's
    /// etc/CrossOver.conf ("cxpreview-20261006-rc2"); a stable one by its version.
    static func release(of root: URL, build: String) -> String {
        let conf = (try? String(contentsOf: root.appendingPathComponent("etc/CrossOver.conf"), encoding: .utf8)) ?? ""
        if let tag = confValue("BuildTag", in: conf), tag.hasPrefix("cxpreview-") {
            return "Preview " + tag.dropFirst("cxpreview-".count).prefix(8)
        }
        let parts = build.split(separator: ".")
        return parts.count >= 2 ? "\(parts[0]).\(parts[1])" : build
    }

    static func targets() -> [EngineTarget] {
        let fm = FileManager.default
        var found: [EngineTarget] = []
        func wine(_ root: URL) -> Bool {
            fm.fileExists(atPath: root.appendingPathComponent("lib/wine/x86_64-unix/ntdll.so").path)
        }
        func fex(_ root: URL) -> Bool {
            fm.fileExists(atPath: root.appendingPathComponent("lib/wine/aarch64-unix").path)
        }
        // The tests' home stands for the whole Mac: the CrossOver apps in this Mac's /Applications
        // are not theirs (a real CrossOver 26.3 beside the tests' own made both read as "CrossOver
        // 26.3 (CrossOver.app)", found on 2026-12-08).
        let tests = ProcessInfo.processInfo.environment["MACGAMEFIX_HOME"] != nil
        let dirs = (tests ? [] : [URL(fileURLWithPath: "/Applications")]) + [Paths.home.appendingPathComponent("Applications")]
        for dir in dirs {
            for app in ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where app.pathExtension == "app" && app.lastPathComponent.lowercased().hasPrefix("crossover") {
                let root = app.appendingPathComponent("Contents/SharedSupport/CrossOver")
                let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
                guard wine(root), let build = info?["CFBundleVersion"] as? String else { continue }
                let release = release(of: root, build: build)
                found.append(EngineTarget(root: root, build: build, name: "CrossOver \(release)", app: app,
                                          fex: fex(root), release: release))
            }
        }
        let runners = notproton.appendingPathComponent("runners")
        // A runner variant (crossover-<build>+<variants>@<hash>) is NotProton's copy of a runner with
        // a variant's files over it, which NotProton remakes from the runner when the runner changes:
        // it is never one the modules go into.
        for runner in ((try? fm.contentsOfDirectory(at: runners, includingPropertiesForKeys: nil)) ?? [])
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where runner.lastPathComponent.hasPrefix("crossover-") && !runner.lastPathComponent.contains("+") {
            let root = runner.appendingPathComponent("CrossOver")
            guard wine(root) else { continue }
            let build = String(runner.lastPathComponent.dropFirst("crossover-".count).split(separator: "-").first ?? "")
            let release = release(of: root, build: build)
            found.append(EngineTarget(root: root, build: build, name: "NotProton runner · CrossOver \(release)",
                                      app: nil, fex: fex(root), release: release))
        }
        // Several copies of one CrossOver (CrossOver.app and a patched copy, or two runners of one
        // release) are told apart by their app or runner folder.
        let names = found.map(\.name)
        for i in found.indices where names.filter({ $0 == names[i] }).count > 1 {
            let file = found[i].app?.lastPathComponent ?? found[i].root.deletingLastPathComponent().lastPathComponent
            found[i] = EngineTarget(root: found[i].root, build: found[i].build, name: "\(found[i].name) (\(file))",
                                    app: found[i].app, fex: found[i].fex, release: found[i].release)
        }
        return found
    }

    static func status(_ target: EngineTarget, part: EnginePart? = nil, catalog: URL) async -> EngineState {
        await statusDetail(target, part: part, catalog: catalog).state
    }

    /// The state; whether an update would only take the improvement out: the modules no
    /// longer go into this CrossOver (a NotProton runner left to CodeWeavers' files) and ones an
    /// earlier install put there are still in it, which the installer says with "leaving" before
    /// "outdated"; and whether files of ours from an earlier install are in it that nothing puts
    /// in any more, which only --restore takes out ("left": in a CrossOver app MacGameFix no
    /// longer keeps up, or Rosetta's in any CrossOver app).
    static func statusDetail(_ target: EngineTarget, part: EnginePart? = nil,
                             catalog: URL) async -> (state: EngineState, leaving: Bool, left: Bool) {
        let out = Collected()
        let code = await run(target, part: part, catalog: catalog, ["--status"]) { out.add($0) }
        let lines = out.all.map { $0.trimmingCharacters(in: .whitespaces) }
        let word = lines.first { ["installed", "outdated", "half", "absent", "nomodules"].contains($0) }
        guard code == 0, let word else { return (.unknown, false, false) }
        let left = lines.contains("left")
        switch word {
        case "installed": return (.installed, false, left)
        case "outdated": return (.outdated, lines.contains("leaving"), left)
        case "half": return (.half, false, left)
        case "nomodules": return (.noModules, false, left)
        default: return (.absent, false, left)
        }
    }

    /// Runs engine-modules.sh on one CrossOver, under the lock the game
    /// installers take, so it never runs beside one of them.
    static func run(_ target: EngineTarget, part: EnginePart? = nil, catalog: URL, _ extra: [String],
                    onLine: @escaping @Sendable (String) -> Void) async -> Int32 {
        let lock = InstallLock()
        defer { lock.release() }
        let script = catalog.appendingPathComponent(Self.script).path
        return await runStreaming("/bin/bash", [script, target.root.path] + extra + (part.map { [$0.argument] } ?? []),
                                  environment: ["MGVF_ENGINE_BACKUP": backups.path], onLine: onLine)
    }

    static func resolved(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }

    /// Whether a folder the settings keep (AutoSettings.modulesKept) is a CrossOver app's, by its
    /// place: <app>.app/Contents/SharedSupport/CrossOver, as targets() names it. A NotProton
    /// runner's is not; nothing on disk is asked.
    static func isApp(_ path: String) -> Bool {
        resolved(path).hasSuffix(".app/Contents/SharedSupport/CrossOver")
    }

    /// Whether a Wine of this CrossOver runs: its processes name its folder.
    static func running(_ target: EngineTarget) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "args="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        guard (try? proc.run()) != nil else { return true }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(decoding: data, as: UTF8.self).contains(target.root.path + "/")
    }

    /// The agent's part. With the Wine modules on automatic it keeps each improvement
    /// in the NotProton runners the user put it into -- after a CrossOver or NotProton
    /// update put CrossOver's own files back, or when newer modules came -- and puts
    /// it into a runner that appears for a new CrossOver build, once it is in a
    /// runner already and the user left "new CrossOver builds" on; always after that
    /// CrossOver's games close. Asked first, it says so instead, once. A CrossOver
    /// app is only ever reported: changing one needs App Management and signs the
    /// app again, which is the user's to do. One MacGameFix no longer keeps up (CrossOver
    /// 26.3, from 2026-12-08) is said once, with what to install instead, and nothing of it is
    /// asked for or taken out. Off, it does nothing.
    static func keep(_ settings: inout AutoSettings, state: inout AgentState, now: Date) async -> [AgentEvent] {
        guard settings.modulesUpdates else { return [] }
        let catalog = Catalog.active(.modules).dir
        let targets = Engine.targets()
        let builds = Engine.builds(in: catalog)
        // The first look only learns what is there: those runners are not new.
        let firstLook = state.engineSeen == nil
        let seen = Set(state.engineSeen ?? [])
        state.engineSeen = targets.map(\.key)
        var events: [AgentEvent] = []
        func once(_ key: String, _ message: String, failed: Bool) {
            guard state.engineNoted[key] != message else { return }
            state.engineNoted[key] = message
            events.append(AgentEvent(date: now, game: "", message: message, failed: failed))
        }
        // What was noted for an improvement that is no longer offered is not owed any more.
        for part in EnginePart.allCases where !EnginePart.offered.contains(part) {
            state.engineNoted = state.engineNoted.filter { !$0.key.hasSuffix("#\(part.rawValue)") }
        }
        for part in EnginePart.offered {
            let runnerKept = targets.contains { $0.app == nil && settings.kept(part, $0.key) }
            for target in targets {
                let path = target.key
                // The controls keep the key they always had, so what was noted before stays noted.
                let noted = part == .controls ? path : "\(path)#\(part.rawValue)"
                guard !settings.declined(part, path) else { continue }
                // A CrossOver app MacGameFix no longer keeps up, where the user kept the improvement:
                // said once, and nothing is put back or taken out of it (the user, 2026-12-08). Whether
                // anything of ours is still in it decides what is said; with nothing left, it is no
                // longer counted as kept there.
                if settings.kept(part, path), let why = notKeptUp(target, builds: builds, among: targets) {
                    let detail = await statusDetail(target, part: part, catalog: catalog)
                    // An installer that could not answer says nothing either way: asked again next time.
                    guard detail.state != .unknown else { continue }
                    if detail.left {
                        once(noted, "\(why) \(part.title) stays in \(target.name) as an earlier MacGameFix left it, "
                             + "and is not put back after a CrossOver update. Take Out on its row in the CrossOver tab puts CrossOver's own files back.",
                             failed: false)
                    } else {
                        settings.forget(part, path)
                        once(noted, "\(why) Nothing of MacGameFix's is in \(target.name) any more.", failed: false)
                    }
                    continue
                }
                let kept = settings.kept(part, path)
                // A NotProton runner the catalog has no build for any more (the one for 26.3, from
                // 2026-12-08), where the improvement was kept: what an earlier install put there still
                // goes back to CodeWeavers' (engine-modules.sh, LEAVE), so it goes on below.
                if let build = builds.first(where: { $0.build == target.build }) {
                    guard part.carried(by: build) else { continue }
                } else {
                    guard target.app == nil, kept else { continue }
                }
                let fresh = !firstLook && !seen.contains(path) && target.app == nil && runnerKept && settings.modulesNewBuilds
                guard kept || fresh else { continue }
                let (before, leaving, _) = await statusDetail(target, part: part, catalog: catalog)
                let needs: String
                if leaving, target.app != nil || settings.modulesAskFirst {
                    // Not "needs a newer improvement": the update only takes it out.
                    once(noted, "\(part.title) is no longer put into \(target.name). Update it in MacGameFix's "
                         + "Improvements tab to put CrossOver's own files back.", failed: false)
                    continue
                } else if before == .outdated {
                    needs = "a newer \(part.title) improvement"
                } else if before == .absent || before == .half {
                    needs = kept ? "the \(part.title) improvement again: something replaced it, such as a CrossOver or NotProton update"
                        : "the \(part.title) improvement: it is a new CrossOver build"
                } else {
                    // A runner with no build in the catalog and nothing of ours left: nothing is kept there.
                    if before == .noModules, target.app == nil, !builds.contains(where: { $0.build == target.build }) {
                        settings.forget(part, path)
                    }
                    state.engineNoted[noted] = nil
                    continue
                }
                if target.app != nil || settings.modulesAskFirst {
                    once(noted, "\(target.name) needs \(needs). Install it from MacGameFix's Improvements tab.", failed: false)
                    continue
                }
                if running(target) { continue }
                let out = Collected()
                let code = await run(target, part: part, catalog: catalog, []) { out.add($0) }
                let after = await status(target, part: part, catalog: catalog)
                if code == 0, after == .installed {
                    if !kept { settings.setKept(part, path, true) }
                    state.engineNoted[noted] = nil
                    let did = before == .outdated ? "updated in" : kept ? "put back in" : "installed in the new"
                    events.append(AgentEvent(date: now, game: "", message: "\(part.title) \(did) \(target.name).", failed: false))
                } else if code == 0, after == .noModules, target.app == nil {
                    // The modules no longer go into this runner (LEAVE in engine-modules.sh): the
                    // install took out what an earlier one put there, and nothing is kept here now.
                    settings.forget(part, path)
                    state.engineNoted[noted] = nil
                    events.append(AgentEvent(date: now, game: "", message: "\(part.title) taken out of \(target.name): "
                        + "it is no longer put into this runner, which has CrossOver's own files again.", failed: false))
                } else {
                    once(noted, "\(part.title) could not go into \(target.name): \(out.all.last ?? "see the log").",
                         failed: true)
                }
            }
        }
        return events
    }

    /// The D3DMetal builds a CrossOver carries, by the folder each sits in and the
    /// version its framework's Info.plist gives: lib64/apple_gptk and
    /// lib64/apple_gptk_4 in stable 26.3, lib/apple_gptk and lib/apple_gptk3 in
    /// Preview 27 (read 2026-10-23). Which one a game ran on is not read here.
    static func d3dmetal(in root: URL) -> [(folder: String, version: String)] {
        let fm = FileManager.default
        var found: [(folder: String, version: String)] = []
        for lib in ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted() where lib.hasPrefix("lib") {
            for gptk in ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(lib).path)) ?? []).sorted()
            where gptk.hasPrefix("apple_gptk") {
                let plist = root.appendingPathComponent("\(lib)/\(gptk)/external/D3DMetal.framework/Resources/Info.plist")
                if let version = NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String {
                    found.append(("\(lib)/\(gptk)", version))
                }
            }
        }
        return found
    }
}

