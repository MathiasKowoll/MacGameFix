// MacGameFix's core: running an installer, the table of games, and finding the
// game folders and prefixes. The window (MacGameFix.swift) and the background
// agent (Automation.swift) both use exactly this.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SwiftUI

// MARK: - Paths

enum Paths {
    /// The user's home. MACGAMEFIX_HOME stands in for it in the automation
    /// tests, since Foundation reads the home from the account, not from $HOME.
    static let home: URL = ProcessInfo.processInfo.environment["MACGAMEFIX_HOME"]
        .map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
    /// What the app and the agent keep: settings, the agent's state, catalogs.
    static var support: URL { home.appendingPathComponent("Library/Application Support/MacGameFix") }
    static var catalogs: URL { support.appendingPathComponent("catalog") }
    /// The Wine modules' catalogs, kept apart from the fixes'.
    static var modules: URL { support.appendingPathComponent("modules") }
    /// The downloaded catalogs of NotProton plugins (CatalogKind.plugins), each under its version.
    static var plugins: URL { support.appendingPathComponent("plugins-catalog") }
    static var settings: URL { support.appendingPathComponent("automatic.json") }
    static var state: URL { support.appendingPathComponent("agent-state.json") }
    static var installLock: URL { support.appendingPathComponent("installer.lock") }
    /// The original executables of the macOS games whose app a fix changes.
    static var appBackup: URL { support.appendingPathComponent("app-backup") }
}

// MARK: - Running an installer

/// Collects bytes into lines across reads. A read can end in the middle of a
/// line, and handing that half to the log splits one message into two.
final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func take(_ chunk: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        var lines: [String] = []
        while let nl = data.firstIndex(of: 0x0A) {
            let line = data[data.startIndex..<nl]
            lines.append(String(decoding: line, as: UTF8.self))
            data.removeSubrange(data.startIndex...nl)
        }
        return lines
    }

    func flush() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard !data.isEmpty else { return nil }
        defer { data.removeAll() }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Runs a command, delivering each output line as it arrives, and returns the
/// exit status (-1 when it could not be started).
/// `control`, when given, can stop the run (RunControl.stop): the process gets a TERM.
func runStreaming(_ executable: String, _ arguments: [String],
                          environment extra: [String: String], control: RunControl? = nil,
                          onLine: @escaping @Sendable (String) -> Void) async -> Int32 {
    await withCheckedContinuation { (cont: CheckedContinuation<Int32, Never>) in
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        // The installers phrase their advice for a window rather than a
        // terminal when this is set -- and bottles.sh then insists on being told
        // which prefix, which is the behaviour wanted from any program.
        env["MGVF_FRONTEND"] = "app"
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        for (k, v) in extra { env[k] = v }
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        let buffer = LineBuffer()
        // The process can end before its last lines are read from the pipe, and
        // ending the run there lost them: with a game running on the Mac, 11
        // runs in 200 of a two-line script, and 9 --status runs in 30 of an
        // installed fix, read as "Cannot be fixed here" (measured 2026-10-23).
        // The run ends once the process has exited and the pipe is read to its
        // end, or a second after the exit, for a program the installer started
        // that keeps the pipe open.
        let end = RunEnd()
        @Sendable func finish() {
            guard let code = end.finished() else { return }
            pipe.fileHandleForReading.readabilityHandler = nil
            if let tail = buffer.flush(), !tail.isEmpty { onLine(tail) }
            cont.resume(returning: code)
        }
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; end.read(); finish(); return }
            for line in buffer.take(chunk) { onLine(line) }
        }
        proc.terminationHandler = { finished in
            end.exited(finished.terminationStatus)
            finish()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { end.read(); finish() }
        }
        do {
            try proc.run()
            control?.started(proc)
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            proc.terminationHandler = nil
            onLine("could not start \(executable): \(error.localizedDescription)")
            cont.resume(returning: -1)
        }
    }
}

/// What the window holds of an installer it runs: a way to stop it, and whether it waits for another
/// install to finish (InstallLock), which it says in the game's row. Stop sends the installer a TERM
/// once it runs, and one asked for before then is sent as it starts; the window's own flag, not the
/// exit code, says the run was stopped.
final class RunControl: @unchecked Sendable {
    private let lock = NSLock()
    private var proc: Process?
    private var stopAsked = false
    /// Called with true while the install waits for another one to finish, and false once it goes on.
    let onWaiting: @Sendable (Bool) -> Void

    init(onWaiting: @escaping @Sendable (Bool) -> Void = { _ in }) { self.onWaiting = onWaiting }

    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return stopAsked }

    func stop() {
        lock.lock(); stopAsked = true; let p = proc; lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    func started(_ p: Process) {
        lock.lock(); proc = p; let stop = stopAsked; lock.unlock()
        if stop, p.isRunning { p.terminate() }
    }
}

/// Whether a run is over: its process exited and its output read, in either
/// order, from the pipe's thread and the process's.
final class RunEnd: @unchecked Sendable {
    private let lock = NSLock()
    private var code: Int32?
    private var isRead = false
    private var done = false
    func exited(_ status: Int32) { lock.lock(); code = status; lock.unlock() }
    func read() { lock.lock(); isRead = true; lock.unlock() }
    /// The exit status, once, when both have come.
    func finished() -> Int32? {
        lock.lock(); defer { lock.unlock() }
        guard !done, isRead, let code else { return nil }
        done = true
        return code
    }
}

/// Lines collected from one run, safe to append from the pipe's thread.
final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ s: String) { lock.lock(); lines.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}

// MARK: - Model

/// A folder of the person's that a fix installed from the window only takes (MGVF-BY-HAND-FOLDER):
/// the variable the installer reads it from, what the folder panel says, and the files that make it
/// the right one. The window checks it as the installer would (FC 27's is_editor and editor_in), so
/// a wrong folder is said before anything runs.
struct ByHandFolder: Decodable, Hashable {
    let variable: String
    let prompt: String
    let files: [String]
    /// What the alert says of a folder that is not the one (an optional fourth field): FC 27's
    /// "That folder has no Live Editor in it. …"; without it, the files it lacks.
    let wrong: String?

    /// The folder itself when it holds every file, non-empty; else the one folder inside it that
    /// does, when exactly one does; else nil. The download unpacks to a folder of its own, and either
    /// is a fair thing to point at.
    func find(in folder: URL) -> URL? {
        // As bash's -s: there, through a link too, and not empty.
        func holds(_ dir: URL) -> Bool {
            files.allSatisfy { name in
                let size = (try? FileManager.default.attributesOfItem(
                    atPath: dir.appendingPathComponent(name).resolvingSymlinksInPath().path))?[.size] as? NSNumber
                return (size?.intValue ?? 0) > 0
            }
        }
        if holds(folder) { return folder }
        // As bash's "$d"/*/: the folders inside, through a link too, not the hidden ones.
        let inside = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                    options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .filter(holds)
        // Named under the folder as the person gave it, not as the listing resolves it (/private/var).
        return inside.count == 1 ? folder.appendingPathComponent(inside[0].lastPathComponent, isDirectory: true) : nil
    }
}

/// The free space a fix installed from the window only needs, in a folder under the home
/// (MGVF-BY-HAND-SPACE): Ori's shaders, about 3 GB in ~/Library/Caches.
struct ByHandSpace: Decodable, Hashable {
    let gb: Double
    let under: String
}

/// One title, as build-app.sh wrote it into games.json.
struct Game: Decodable, Identifiable, Hashable {
    let name: String
    let exe: String
    /// Other executables the title runs as (Mortal Kombat 11's DirectX 11 one);
    /// absent from catalogs older than the field.
    let alsoRuns: [String]?
    /// Files that must sit beside a generic executable name for this folder to
    /// count as this game: any one present matches (an installer's MGVF-BESIDE
    /// line, e.g. Persona 5 Strikers's amd_ags_x64.dll or its saved
    /// amd_ags_x64_real.dll, so RPG Maker titles shipping Game.exe do not match).
    /// Absent from catalogs older than the field.
    var beside: [String]? = nil
    /// Steam AppIDs this title is known under (an installer's MGVF-APPID line).
    /// Checked only when the folder belongs to a Steam library with an
    /// appmanifest, so non-Steam and manually added copies still match by
    /// executable and `beside`. Absent from catalogs older than the field.
    var steamAppIds: [String]? = nil
    /// The logs the fix's DLL writes beside itself while the game runs, by name
    /// (an installer's MGVF-LOG line); absent from catalogs older than the field.
    let logs: [String]?
    /// The improvements (EnginePart) the fix needs in the CrossOver that runs the game,
    /// from the installer's MGVF-NEEDS line; absent from catalogs older than the field.
    let improvements: [String]?
    /// "registry" for a fix in the prefix that writes registry values alone; empty, or
    /// absent from older catalogs, for one that puts DLLs there too.
    let inPrefixWhat: String?
    /// The ways the fix goes in (an installer's MGVF-WAYS line): "plugin" beside "folder" for one
    /// NotProton's "Game fix" row can load with nothing put in the game's folder; absent for a
    /// fix with one way and from catalogs older than the field.
    let ways: [String]?
    /// The way to start from where none is chosen and none in place (MGVF-WAY-FIRST): "folder"
    /// for a fix whose row's way has not been played yet. Absent for the rest: the row's way
    /// wherever the row can load the fix.
    var wayFirst: String? = nil
    /// "notproton" for a fix whose installer refuses a CrossOver bottle (MGVF-ONLY); absent
    /// for the rest and from catalogs older than the field.
    let only: String?
    /// Whether the fix puts rows into NotProton where NotProton keeps the game's prefix;
    /// absent for one that does not and from catalogs older than the field.
    let rows: Bool?
    let carrierDir: String
    let script: String
    let needsPrefix: Bool
    /// "prefix" for a fix whose DLLs go into the game's prefix and not its
    /// folder; "app" for one that changes a macOS game's own app; "folder", or
    /// absent in catalogs older than the field, for the rest.
    let scope: String?
    let symptom: String
    let backend: String
    let gptk: String
    /// A second toolkit generation measured working, beside `gptk`.
    let gptkAlso: String
    /// The CrossOver that ships the codec this title's videos need, or empty
    /// when it needs none. Stable 26.3 ships none of them.
    let codecShippedBy: String
    /// A CrossOver on which a fix that needs an engine of ours on 26.3 was
    /// measured needing none; empty otherwise.
    let engineFreeOn: String
    /// A Game Porting Toolkit from which the title plays without this fix.
    let notNeededFrom: String
    let why: String
    /// For a fix still being tested, who is testing it (the installer's MGVF-TESTING
    /// line); absent for a validated fix and from catalogs older than the field.
    let testing: String?
    /// WIP can have played evidence without claiming complete support.
    var supportStatus: String? = nil
    /// The work it stands on, as "name | url" (the installer's MGVF-CREDIT lines);
    /// absent from catalogs older than the field.
    let credits: [String]?
    /// Special instructions the user needs, as Markdown (the installer's MGVF-INSTRUCTIONS
    /// file); absent for most fixes and from catalogs older than the field.
    let instructions: String?
    /// For a fix installed only from the window, never by the agent, why (the installer's
    /// MGVF-BY-HAND line): one that works for minutes. Only in games.json's "byHand" table,
    /// which apps older than the field never read.
    var byHand: String? = nil
    /// What taking such a fix out does, said before Remove Fix… does it (the installer's
    /// MGVF-BY-HAND-REMOVE line): each one leaves something behind. Absent from catalogs older
    /// than the field.
    var byHandRemove: String? = nil
    /// The word its row shows for "broken", where the fix must be done again by hand (the
    /// installer's MGVF-BY-HAND-BROKEN line): "Compile again", "Needs a new Live Editor". The
    /// global "Needs repair" says nothing of what to do. Absent from catalogs older than the field.
    var byHandBroken: String? = nil
    /// What its row says under that word, in place of the installer's reason (MGVF-BY-HAND-BROKEN-LINE):
    /// FC 27's "The game updated. Live Editor works only with the version it was made for…".
    var byHandBrokenLine: String? = nil
    /// A page the person needs to do it again, as a button beside the row's own (MGVF-BY-HAND-PAGE):
    /// its title and its address, FC 27's Live Editor's Page. Absent from catalogs older than the field.
    var byHandPage: [String]? = nil
    /// What the window asks before installing such a fix (the installer's MGVF-BY-HAND-ASK line):
    /// the alert's title, its text and its first button. Absent from catalogs older than the field.
    var byHandAsk: [String]? = nil
    /// Its row's button, by what is in place (MGVF-BY-HAND-BUTTONS): not installed, installed, and,
    /// when it differs, to do again ("Compile Shaders…", "Compile Again…").
    var byHandButtons: [String]? = nil
    /// The grey line under such a fix not installed yet (MGVF-BY-HAND-LINE): what it does for the
    /// person, how long it takes, what it needs.
    var byHandLine: String? = nil
    /// A folder of the person's the window asks for with its own panel before the installer runs
    /// (MGVF-BY-HAND-FOLDER): FC 27's Live Editor.
    var byHandFolder: ByHandFolder? = nil
    /// The last step a Stop ends with nothing changed (MGVF-BY-HAND-STOP); nil: no Stop.
    var byHandStop: Int? = nil
    /// The free space the install needs, looked at before the window asks (MGVF-BY-HAND-SPACE).
    var byHandSpace: ByHandSpace? = nil
    /// The title of the sheet that shows, after an install that worked, what the installer wrote
    /// after "installed" (MGVF-BY-HAND-AFTER): FC 27's and F1 25's "Before you play". Any fix may
    /// have it; the agent's installs in the background show nothing.
    var byHandAfter: String? = nil

    var id: String { name }

    /// NINJA GAIDEN 3's: its DLLs and overrides go into the prefix, a CrossOver
    /// bottle or a Steam Play prefix, and nothing into the game folder.
    /// Whether NotProton's "Game fix" row can load this fix, where the installer says it can.
    var hasRowWay: Bool { ways?.contains("plugin") == true }
    var notProtonOnly: Bool { only == "notproton" }
    var hasRows: Bool { rows == true }

    /// Of the places found for the game, those its fix is offered: where the game is played
    /// (Hit.crossOver), its bottles for a game of CrossOver's and the prefix NotProton keeps for
    /// any other. Until 2026-12-08 a NotProton game with no such prefix was offered the bottles
    /// whose Steam lists its library; it is played with NotProton, so it waits for its prefix.
    func places(among found: [Prefix], crossOver: Bool) -> [Prefix] {
        found.filter { $0.kind == (crossOver ? .bottle : .steamPlay) }
    }

    /// Whether the fix can go beside the game alone, which is all MacGameFix still does for a
    /// game played in CrossOver (the user, 2026-12-08: "the future is NotProton, for simplicity
    /// and maintenance"): its installer has the folder's way (MGVF-WAYS, or one way into the
    /// game's folder), and it writes nothing into a prefix or bottle, needs no improvement
    /// MacGameFix no longer puts into a CrossOver app, and changes no macOS app. Only such a game
    /// can be moved to CrossOver; any other in the CrossOver tab works only with NotProton.
    var besideTheGame: Bool {
        !inPrefix && !inApp && !needsPrefix && !notProtonOnly
            && (ways?.contains("folder") ?? true)
            && neededParts.allSatisfy(EnginePart.offered.contains)
    }
    var inPrefix: Bool { scope == "prefix" }

    /// Cyberpunk 2077's: a macOS game, whose executable the fix changes and
    /// whose app it signs again ad hoc. No Wine runs it.
    var inApp: Bool { scope == "app" }

    /// The improvements it needs, those this app knows.
    var neededParts: [EnginePart] { (improvements ?? []).compactMap(EnginePart.init(rawValue:)) }

    /// A fix in the prefix that puts DLLs there (NINJA GAIDEN 3's), not registry values alone.
    var prefixDLLs: Bool { inPrefix && inPrefixWhat != "registry" }

    /// Where the fix's part outside the game folder goes, said before the place.
    var prefixWhat: String { prefixDLLs ? "Its DLLs and overrides go into" : "Registry keys go into" }

    /// Is this folder this game? Identity is the shipping executable, looked for
    /// where these titles keep it: the folder itself, the carrier's folder (The
    /// Witcher 3 keeps both in bin/x64_dx12), and Unreal's
    /// <Project>/Binaries/Win64. Titles with a generic executable name (such as
    /// Persona 5 Strikers's game.exe) may also require a companion file (`beside`)
    /// and, when an appmanifest is present, a matching Steam AppID (`steamAppIds`).
    func isRooted(at folder: URL) -> Bool {
        let fm = FileManager.default
        var foundExe = false
        if fm.fileExists(atPath: folder.appendingPathComponent(exe).path) {
            foundExe = true
        } else if !carrierDir.isEmpty,
                  fm.fileExists(atPath: folder.appendingPathComponent(carrierDir).appendingPathComponent(exe).path) {
            foundExe = true
        } else {
            let subs = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for sub in subs where sub.lastPathComponent != "Engine" {
                if fm.fileExists(atPath: sub.appendingPathComponent("Binaries/Win64").appendingPathComponent(exe).path) {
                    foundExe = true
                    break
                }
            }
        }
        guard foundExe else { return false }
        if let beside, !beside.isEmpty {
            let base = carrierDir.isEmpty ? folder : folder.appendingPathComponent(carrierDir)
            let hasCompanion = beside.contains { name in
                fm.fileExists(atPath: folder.appendingPathComponent(name).path)
                    || (!carrierDir.isEmpty && fm.fileExists(atPath: base.appendingPathComponent(name).path))
            }
            guard hasCompanion else { return false }
        }
        if let steamAppIds, !steamAppIds.isEmpty,
           let steam = SteamApp.of(folder: folder), !steam.appid.isEmpty {
            guard steamAppIds.contains(steam.appid) else { return false }
        }
        return true
    }

    /// Whose work the fix is, and for one being tested, that nobody has validated it
    /// yet: added to the game's help in Games.
    var aboutTesting: String {
        var text = ""
        let names = (credits ?? []).compactMap { $0.split(separator: "|").first?.trimmingCharacters(in: .whitespaces) }
        if !names.isEmpty { text += "\n\nBy " + ListFormatter.localizedString(byJoining: names) + "." }
        if let who = testing {
            text += "\n\nBeing tested" + (who.isEmpty ? "" : " by \(who)")
                + ": not validated yet. Say how it went with It Works… or Report."
        }
        return text
    }

    /// What the backend and toolkit fields mean to someone choosing settings.
    var requirementNote: String? {
        var parts: [String] = []
        if inApp { parts.append("macOS app; changes its executable") }
        switch backend {
        case "dxmt": parts.append("runs on DXMT")
        case "d3dmetal": parts.append("runs on D3DMetal")
        case "dxvk": parts.append("runs on DXVK")
        default: break
        }
        if !gptk.isEmpty {
            parts.append(gptkAlso.isEmpty ? "needs D3DMetal \(gptk)"
                                          : "needs D3DMetal \(gptk) or \(gptkAlso)")
        }
        if !codecShippedBy.isEmpty {
            parts.append("its videos need \(codecShippedBy), which ships their codec")
        }
        if !notNeededFrom.isEmpty {
            parts.append("not needed on D3DMetal \(notNeededFrom) or later; kept for earlier ones")
        }
        if !engineFreeOn.isEmpty {
            parts.append("needs \(engineFreeOn); stable CrossOver 26.3 needed MacGameVideoFix's engine, now archived")
        }
        for part in neededParts { parts.append("needs \(part.title) (Improvements)") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// Where a title's registry keys can go: a Steam Play prefix or a CrossOver
/// bottle. Both are a directory holding drive_c, which is what the installer
/// takes as MGVF_BOTTLE.
struct Prefix: Hashable, Identifiable {
    enum Kind: Hashable { case steamPlay, bottle }
    let kind: Kind
    let path: URL
    var id: String { path.path }
    var label: String {
        switch kind {
        case .steamPlay: return "Steam Play prefix (\(path.deletingLastPathComponent().lastPathComponent))"
        case .bottle: return "CrossOver bottle “\(path.lastPathComponent)”"
        }
    }
}

enum FixState: Equatable {
    case unknown, installed, outdated, absent, half, broken, noCarrier, noRecipe, blocked
    /// Its installer says the fix is not needed where the game runs now, and nothing of it is
    /// in place (a codec-only fix where MacGameFix's Video codecs row plays the videos).
    case notNeeded

    var label: String {
        switch self {
        case .unknown: return "…"
        case .installed: return "Installed"
        case .outdated: return "Older build: install to update"
        case .absent: return "Not installed"
        case .half: return "Half installed"
        case .broken: return "Needs repair"
        case .noCarrier: return "Cannot be fixed here"
        case .noRecipe: return "No recipe for this build yet"
        case .blocked: return "Cannot be installed here"
        case .notNeeded: return "Not needed here"
        }
    }

    var color: Color {
        switch self {
        case .installed: return .green
        case .outdated: return .blue
        case .half, .broken: return .orange
        case .noCarrier, .blocked: return .red
        default: return .secondary
        }
    }
}

/// One game found on disk.
struct Hit: Identifiable {
    let game: Game
    let folder: URL
    var prefixes: [Prefix] = []
    /// Where a fix that writes registry keys puts them: one or more of
    /// `prefixes`, each a run of its installer.
    var chosen: [Prefix] = []
    var state: FixState = .unknown
    /// The game's build, when its installer names it: a fix made for each build
    /// of the game says which one it found.
    var build: String?
    /// Why, in the installer's words, when it says so on a "Why:" line: what a
    /// fix for a macOS game's app gives for a row it cannot install.
    var note: String?
    /// Whether --status stopped on an "error:" line instead of giving a word (Fixer.Look.error).
    var stopped = false
    /// The way the fix is in place, as its installer's --status says on a "way:" line:
    /// "plugin" (loaded by NotProton's row) or "folder" (beside the game); nil when it is not
    /// installed or its installer has one way.
    var way: String?
    /// Whether the fix can go in by NotProton's row here, and why not when it cannot (the
    /// installer's "plugin:" line).
    var rowCan = false
    var rowWhy: String?
    /// The Steam Play tool Steam maps the game to, as the installer's "tool:" line says; nil
    /// when it does not say.
    var tool: String?
    /// Whether the game is played in CrossOver, by where it is (Libraries.Placement, the user,
    /// 2026-12-08): a game the Steam of macOS cannot see, in a bottle or in a library only a
    /// bottle's Steam lists, or one in a library both Steams list that the person moved to
    /// CrossOver (AutoSettings.crossOverGames). Every other game is NotProton's and gets its fix
    /// from NotProton's plugins alone; CrossOver's games are listed in the CrossOver tab, which
    /// Settings shows, and their fixes go beside the game.
    var crossOver = false
    /// Whether the game's library is one both Steams list, macOS's and a bottle's: the game can
    /// be played either way, and one whose fix goes beside the game (Game.besideTheGame) can be
    /// moved between Games and the CrossOver tab.
    var shared = false

    /// A game in the CrossOver tab whose fix needs more than files beside the game: that is
    /// done for NotProton alone (the user, 2026-12-08). Listed, greyed, with no Install or Keep.
    var onlyNotProton: Bool { crossOver && !game.besideTheGame }

    /// Such a game with something of its fix still in place, as an earlier MacGameFix put it into
    /// the game's bottle or folder: Remove Selected takes it out, and nothing else can.
    var leftover: Bool { onlyNotProton && [.installed, .outdated, .half, .broken].contains(state) }

    /// A game played in CrossOver whose fix is in NotProton's plugins, where it was while the game
    /// was played with NotProton: a bottle never loads them, so the game is not fixed until Install
    /// puts the fix beside it. Not shown as Installed, nor under Fixed.
    var notBesideYet: Bool { crossOver && game.hasRowWay && way == "plugin" && state == .installed }

    /// Whether the person can move the game between NotProton and CrossOver here: one in a
    /// library both Steams list whose fix can go beside the game, and not one installed from the
    /// window only.
    var movable: Bool { shared && game.besideTheGame && game.byHand == nil }
    var selected = false
    /// What went wrong the last time this game's fix was installed or removed, in the
    /// installer's words (GameRowWords.failure).
    var outcome: String?
    /// Every line that run wrote, for What happened (Show Details…); nil when it went well.
    var outcomeLines: [String]?
    /// The outcome is a Stop the person asked for ("Stopped. Nothing was changed."): grey, not orange.
    var outcomeStopped = false
    var key: String { gameKey(folder, game.name) }

    var id: String { folder.path + "|" + game.name }

    /// Why no button may touch this row, in the user's terms.
    var blocker: String? {
        if onlyNotProton {
            // Every such game is one the Steam of macOS cannot see (Libraries.Placement): a game it
            // sees is never CrossOver's unless its fix goes beside the game.
            return leftover
                ? "MacGameFix put part of its fix in place before; Remove Selected takes it out. To fix the game, "
                    + "install it with Steam for macOS and play it with NotProton."
                : "Its fix needs more than files beside the game. To fix it, install the game with Steam for macOS "
                    + "and play it with NotProton."
        }
        if state == .noCarrier {
            return note ?? (stopped ? "The installer stopped before it could check the fix here."
                                    : "The installer found nothing in this folder for the fix to ride on.")
        }
        if state == .notNeeded {
            return note ?? "The installer says the fix is not needed where the game runs now."
        }
        // The installer's reason first, when it gives one: "norecipe" with a "Why:" says, in the
        // person's words, which recipe a catalog brings (FH6's Xbox sign-in fix for another
        // CrossOver). A plain missing recipe for the game's build gives no "Why:" (Cyberpunk 2077,
        // Need for Speed Unbound, FH6), so this says the build and that a catalog brings it. What no
        // catalog ends (a runner, a bottle, no prefix) is "blocked" (FC 27, F1 25, Red Dead).
        if state == .noRecipe {
            if let note, !note.isEmpty { return note }
            return "MacGameFix waits for a recipe for " + (build.map { "the game's build \($0)" } ?? "the game's new build")
                + "; a catalog update brings it."
        }
        // A fix for a macOS game's app that its installer will not install
        // here: an executable changed outside MacGameFix, patched or not, or a
        // Mac the fix is not for. Its installer says which, and what to do.
        if state == .blocked {
            return note ?? "The installer cannot install the fix here."
        }
        if state == .half && game.inApp {
            return note ?? "The executable was patched outside MacGameFix; nothing can be installed or removed here."
        }
        if game.needsPrefix && prefixes.isEmpty {
            // Only a NotProton game gets here (a CrossOver game whose fix needs this is onlyNotProton),
            // and NotProton makes the place its fix goes into at the game's first start.
            return Hit.firstStart
        }
        if game.needsPrefix && chosen.isEmpty {
            return game.prefixDLLs ? "Choose at least one place for its DLLs." : "Choose at least one place for its registry keys."
        }
        // Under NotProton a fix goes in by NotProton's plugins alone (the user, 2026-12-08: no
        // second way beside the game): where they cannot load it here, nothing is put in.
        if !crossOver && game.hasRowWay && !rowCan && state == .absent {
            return "NotProton's plugins cannot load this fix here" + (rowWhy.map { ": " + $0 } ?? "") + "."
        }
        return nil
    }

    /// The blocker of a NotProton game whose fix needs the prefix NotProton makes at the game's
    /// first start. Orange, not red: the person ends it by playing the game once (the user,
    /// 2026-12-09), and the window looks again when it comes back to the front.
    static let firstStart = "Start the game once from Steam for macOS with NotProton, then Scan again."
    var needsFirstStart: Bool { blocker == Hit.firstStart }

    /// A NotProton game that needs nothing of its own where it runs, with nothing of its fix in
    /// place: it plays as it is. Two kinds:
    /// - its installer says "notneeded": a fix that was only a decoder for the game's videos,
    ///   where the Video codecs plugin plays them (RESIDENT EVIL 2 and 3, Devil May Cry 5);
    /// - its fix is one the D3DMetal of its NotProton tool makes unneeded (Game.notNeededFrom:
    ///   only the CrossOver 26 tool still needs it).
    /// A fix still in place reads outdated, and is not this. Games lists such a game under All fixes
    /// alone, greyed (the user, 2026-12-09: someone looking for RESIDENT EVIL 2 finds it there).
    var notNeededHere: Bool {
        guard !crossOver else { return false }
        if state == .notNeeded { return true }
        guard !game.notNeededFrom.isEmpty, let tool, !tool.hasPrefix("notproton-26") else { return false }
        return state == .absent
    }

    /// Whether Keep can be turned on: not for a row that is blocked, but for
    /// one waiting for a recipe, which the agent installs once it comes, and one
    /// not needed where the game runs now, which it puts back if that changes. A
    /// kept row can always be turned off.
    /// A fix installed only from the window (Game.byHand) is never kept.
    var keepable: Bool {
        game.byHand == nil && !onlyNotProton && (blocker == nil || state == .noRecipe || state == .notNeeded)
    }

    /// Whether the row can be selected: one that is not blocked, one
    /// waiting for a recipe, which Remove Selected may still clear of the
    /// copies kept for the game's earlier builds, and a game that works only with
    /// NotProton with something of its fix left in place (leftover), which Remove
    /// Selected takes out. Install skips both: they have a blocker.
    var selectable: Bool { onlyNotProton ? leftover : blocker == nil || state == .noRecipe }
}

// MARK: - Finding libraries and prefixes

enum Libraries {
    static var home: URL { Paths.home }

    /// Every steamapps/common worth scanning: the native Steam's libraries (a
    /// Steam Play tool installs Windows games there), the libraries of the Steam
    /// inside each CrossOver bottle, and the folders the user added.
    static func all(extra: [URL]) -> [URL] {
        all(searching: LibraryFolder.mapping(extra).map(\.searched))
    }

    /// The same, with the folders the user added already as they are searched
    /// (LibraryFolder.mapping): the window's scan makes that mapping once, for this list and
    /// for its Remove buttons alike (2026-12-14).
    static func all(searching added: [URL]) -> [URL] {
        var found: [URL] = []
        var seen = Set<String>()
        func add(_ common: URL) {
            let key = common.standardizedFileURL.path.lowercased()
            guard seen.insert(key).inserted else { return }
            found.append(common)
        }
        for common in macLibraries() { add(common) }
        for common in bottleLibraries() { add(common) }
        // A library or its steamapps chosen by hand is searched at its steamapps/common.
        for u in added { add(u) }
        return found
    }

    /// The steamapps/common of each library the Steam of macOS lists: its own, and those its
    /// libraryfolders.vdf names. A game there is one macOS's Steam can start with NotProton.
    static func macLibraries() -> [URL] {
        var found: [URL] = []
        var seen = Set<String>()
        func add(_ common: URL) {
            if seen.insert(common.standardizedFileURL.path.lowercased()).inserted { found.append(common) }
        }
        let steam = home.appendingPathComponent("Library/Application Support/Steam")
        add(steam.appendingPathComponent("steamapps/common"))
        for vdf in [steam.appendingPathComponent("config/libraryfolders.vdf"),
                    steam.appendingPathComponent("steamapps/libraryfolders.vdf")] {
            guard let text = try? String(contentsOf: vdf, encoding: .utf8) else { continue }
            for p in paths(in: text) where p.hasPrefix("/") {
                add(URL(fileURLWithPath: p).appendingPathComponent("steamapps/common"))
            }
        }
        return found
    }

    /// A path as every comparison of places here makes it: symlinks resolved (the bottles' root
    /// is often a link to another disk, and /var is /private/var), and lower case, as the Mac's
    /// disks compare names. One way for all of them: libraries were compared in lower case and
    /// a game's folder against the bottles as written, until 2026-12-08.
    static func norm(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
    }

    /// The steamapps/common of the Steam inside each CrossOver bottle, wherever its
    /// libraries are.
    static func bottleLibraries() -> [URL] {
        var found: [URL] = []
        var seen = Set<String>()
        for bottle in bottles() {
            let vdf = bottle.appendingPathComponent(
                "drive_c/Program Files (x86)/Steam/config/libraryfolders.vdf")
            guard let text = try? String(contentsOf: vdf, encoding: .utf8) else { continue }
            for p in paths(in: text) {
                guard let mac = translate(p, inBottle: bottle) else { continue }
                let common = mac.appendingPathComponent("steamapps/common")
                if seen.insert(common.standardizedFileURL.path.lowercased()).inserted { found.append(common) }
            }
        }
        return found
    }

    /// Bottle directories in every root a CrossOver on this Mac uses: the default
    /// one, and any CX_BOTTLE_PATH a copy's etc/CrossOver.conf redirects to.
    static func bottles() -> [URL] {
        let fm = FileManager.default
        var roots = [home.appendingPathComponent("Library/Application Support/CrossOver/Bottles")]
        let apps = ((try? fm.contentsOfDirectory(at: URL(fileURLWithPath: "/Applications"),
                                                 includingPropertiesForKeys: nil)) ?? [])
            + ((try? fm.contentsOfDirectory(at: home.appendingPathComponent("Applications"),
                                            includingPropertiesForKeys: nil)) ?? [])
        for app in apps where app.pathExtension == "app" {
            let conf = app.appendingPathComponent("Contents/SharedSupport/CrossOver/etc/CrossOver.conf")
            guard let text = try? String(contentsOf: conf, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") where line.hasPrefix("\"CX_BOTTLE_PATH\"") {
                let parts = line.split(separator: "\"")
                if let v = parts.last, v.hasPrefix("/") { roots.append(URL(fileURLWithPath: String(v))) }
            }
        }
        var out: [URL] = []
        var seen = Set<String>()
        for root in roots {
            // The default root is often a symlink to the folder CrossOver's
            // BottleDir points at on another disk; FileManager lists a symlink
            // as "Not a directory", so list what it points to.
            for b in (try? fm.contentsOfDirectory(at: root.resolvingSymlinksInPath(), includingPropertiesForKeys: nil)) ?? []
            where fm.fileExists(atPath: b.appendingPathComponent("drive_c").path) {
                if seen.insert(b.standardizedFileURL.path).inserted { out.append(b) }
            }
        }
        return out
    }

    /// The "path" values of a libraryfolders.vdf, unescaped.
    static func paths(in vdf: String) -> [String] {
        vdf.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
            guard parts.count >= 4, parts[1] == "path" else { return nil }
            return String(parts[3]).replacingOccurrences(of: "\\\\", with: "\\")
        }
    }

    /// A Windows path to a macOS one, through the bottle's own drive map.
    static func translate(_ windowsPath: String, inBottle bottle: URL) -> URL? {
        let chars = Array(windowsPath)
        guard chars.count >= 2, chars[1] == ":" else { return nil }
        let link = bottle.appendingPathComponent("dosdevices/\(String(chars[0]).lowercased()):")
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return nil }
        let base = target.hasPrefix("/") ? URL(fileURLWithPath: target)
            : bottle.appendingPathComponent("dosdevices").appendingPathComponent(target)
        let rest = String(chars.dropFirst(2)).replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return (rest.isEmpty ? base : base.appendingPathComponent(rest)).standardizedFileURL
    }

    /// The places a game's registry keys could go.
    ///
    /// A Steam Play tool keeps one prefix per game, at
    /// steamapps/compatdata/<appid>/pfx beside the library, and the appid is read
    /// from the appmanifest whose installdir is this folder. A CrossOver bottle
    /// qualifies when its Steam declares the library the game sits in -- the
    /// same rule the installer uses, and never "any bottle with a dinput8", which
    /// once put a KINGDOM HEARTS key into a Battle.net bottle.
    static func prefixes(for folder: URL) -> [Prefix] {
        let fm = FileManager.default
        var out: [Prefix] = []
        let common = folder.deletingLastPathComponent()
        let steamapps = common.deletingLastPathComponent()
        if common.lastPathComponent == "common", steamapps.lastPathComponent == "steamapps" {
            let manifests = ((try? fm.contentsOfDirectory(at: steamapps, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix("appmanifest_") && $0.pathExtension == "acf" }
            for m in manifests {
                guard let text = try? String(contentsOf: m, encoding: .utf8),
                      installDir(in: text) == folder.lastPathComponent else { continue }
                let appid = m.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "appmanifest_", with: "")
                let pfx = steamapps.appendingPathComponent("compatdata/\(appid)/pfx")
                if fm.fileExists(atPath: pfx.appendingPathComponent("user.reg").path) {
                    out.append(Prefix(kind: .steamPlay, path: pfx))
                }
            }
            let library = steamapps.deletingLastPathComponent().standardizedFileURL.path.lowercased()
            for bottle in bottles() {
                let vdf = bottle.appendingPathComponent(
                    "drive_c/Program Files (x86)/Steam/config/libraryfolders.vdf")
                guard let text = try? String(contentsOf: vdf, encoding: .utf8),
                      fm.fileExists(atPath: bottle.appendingPathComponent("drive_c/windows/system32/dinput8.dll").path)
                else { continue }
                let declared = paths(in: text).compactMap { translate($0, inBottle: bottle)?.path.lowercased() }
                if declared.contains(library) { out.append(Prefix(kind: .bottle, path: bottle)) }
            }
        }
        return out
    }

    private static func installDir(in acf: String) -> String? {
        for line in acf.split(separator: "\n") {
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
            if parts.count >= 4, parts[1] == "installdir" { return String(parts[3]) }
        }
        return nil
    }
}

/// The key settings and state keep a game folder under. The same folder can
/// be written /var/... or /private/var/..., depending on which call returned
/// it; resolving it makes the two one.
func gameKey(_ folder: URL, _ name: String) -> String {
    folder.resolvingSymlinksInPath().standardizedFileURL.path + "|" + name
}

// MARK: - Finding the games

extension Libraries {
    /// Every supported game in these libraries, with the prefixes a fix that writes registry keys
    /// could use and where the game is played (Placement). `crossOver` is the games the person
    /// moved to CrossOver (AutoSettings.crossOverGames), read from the settings file when not given.
    static func find(_ games: [Game], extra: [URL], crossOver chosen: Set<String>? = nil)
        -> (libraries: [URL], hits: [Hit]) {
        let libs = all(extra: extra)
        return (libs, find(games, in: libs, crossOver: chosen))
    }

    /// The same, in these folders as Libraries.all lists them.
    static func find(_ games: [Game], in libs: [URL], crossOver chosen: Set<String>? = nil) -> [Hit] {
        let fm = FileManager.default
        let placement = Placement(chosen: chosen ?? Set(AutoSettings.load().crossOverGames))
        var hits: [Hit] = []
        var seen = Set<String>()
        for lib in libs {
            // A folder the user added may be a game folder itself.
            var candidates = [lib]
            candidates += ((try? fm.contentsOfDirectory(at: lib, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            for folder in candidates {
                for g in games where g.isRooted(at: folder) {
                    let key = folder.standardizedFileURL.path + "|" + g.name
                    guard seen.insert(key).inserted else { continue }
                    var h = Hit(game: g, folder: folder)
                    (h.crossOver, h.shared) = placement.of(folder, g)
                    if g.needsPrefix {
                        var found = prefixes(for: folder)
                        // A game inside a bottle that no Steam library holds (a folder added by hand
                        // from an Epic or Battle.net bottle): that bottle.
                        if let bottle = placement.bottle(holding: folder), !found.contains(where: { norm($0.path) == norm(bottle) }) {
                            found.append(Prefix(kind: .bottle, path: bottle))
                        }
                        h.prefixes = g.places(among: found, crossOver: h.crossOver)
                        h.chosen = Array(h.prefixes.prefix(1))
                    }
                    hits.append(h)
                }
            }
        }
        hits.sort { $0.game.name.lowercased() < $1.game.name.lowercased() }
        return hits
    }

    /// Where a game is played, which decides which tab lists it and how its fix goes in (the user,
    /// 2026-12-08). A game's folder no longer decides it: one Steam library is often listed by both
    /// the Steam of macOS and the Steam inside a CrossOver bottle (SteamLibraryCross, on the user's
    /// external disk), and until that day every game there counted as CrossOver's.
    /// - A game the Steam of macOS can see is NotProton's: its library is one macOS's Steam lists,
    ///   or, for a folder added by hand outside every library, macOS's Steam has an appmanifest for
    ///   its app id. In a library a bottle's Steam lists too (shared), the person may move one
    ///   whose fix can go beside the game (Game.besideTheGame) to CrossOver, game by game.
    /// - A game macOS's Steam cannot see, in a bottle or in a library only a bottle's Steam lists,
    ///   is CrossOver's.
    /// - Any other folder added by hand, outside every bottle and with no app id macOS's Steam
    ///   knows, is NotProton's, as it was before this rule.
    /// The agent asks the same of a kept game (Agent.pass), so the window and the agent agree.
    struct Placement {
        let mac: Set<String>
        let macAppids: Set<String>
        let bottleLibraries: Set<String>
        /// Each bottle, with its path as norm() gives it.
        let bottles: [(url: URL, path: String)]
        let chosen: Set<String>

        init(chosen: Set<String>) {
            let macCommons = Libraries.macLibraries()
            mac = Set(macCommons.map(Libraries.norm))
            // The app ids of macOS's Steam, from its appmanifests' names: nothing is read inside them.
            var ids = Set<String>()
            for common in macCommons {
                let steamapps = common.deletingLastPathComponent()
                for file in (try? FileManager.default.contentsOfDirectory(atPath: steamapps.path)) ?? []
                where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
                    ids.insert(String(file.dropFirst("appmanifest_".count).dropLast(".acf".count)))
                }
            }
            macAppids = ids
            bottleLibraries = Set(Libraries.bottleLibraries().map(Libraries.norm))
            bottles = Libraries.bottles().map { ($0, Libraries.norm($0)) }
            self.chosen = chosen
        }

        /// The bottle a folder is inside, if any.
        func bottle(holding folder: URL) -> URL? {
            let path = Libraries.norm(folder)
            return bottles.first { path == $0.path || path.hasPrefix($0.path + "/") }?.url
        }

        /// Whether the game in this folder is played in CrossOver, and whether its library is one
        /// both Steams list.
        func of(_ folder: URL, _ game: Game) -> (crossOver: Bool, shared: Bool) {
            let common = Libraries.norm(folder.deletingLastPathComponent())
            let inLibrary = mac.contains(common) || bottleLibraries.contains(common)
            let macSees = mac.contains(common)
                || (!inLibrary && SteamApp.of(folder: folder).map { !$0.appid.isEmpty && macAppids.contains($0.appid) } == true)
            let crossOverSees = bottleLibraries.contains(common) || bottle(holding: folder) != nil
            if macSees {
                let shared = crossOverSees
                // A choice is kept only where the game can move: a library a bottle stops listing,
                // or a fix that no longer goes beside the game, brings it back to NotProton.
                let moved = shared && game.besideTheGame && game.byHand == nil
                    && chosen.contains(gameKey(folder, game.name))
                return (moved, shared)
            }
            return (crossOverSees, false)
        }
    }

    /// Where the window keeps the folders the user added, in the app's defaults.
    static let extraKey = "extraFolders"

    /// The agent and CLI share the folders added in the window.
    /// A test home can take process-local arguments, but never the user's saved folders.
    static var extraFolders: [URL] {
        let defaults = UserDefaults.standard
        let paths: [String]?
        if ProcessInfo.processInfo.environment["MACGAMEFIX_HOME"] != nil {
            paths = defaults.volatileDomain(forName: UserDefaults.argumentDomain)[extraKey] as? [String]
        } else {
            paths = defaults.stringArray(forKey: extraKey)
        }
        return (paths ?? []).map { URL(fileURLWithPath: $0) }
    }
}

// MARK: - The catalog in use

/// What a catalog of fixes carries: the installers and every file they name,
/// with games.json. The bundle holds one; a newer, verified one downloaded from
/// the releases replaces it without a new app (Automation.swift).
struct CatalogManifest: Codable {
    /// When the catalog was built, in seconds: the newer one wins.
    var version: Int
    /// The app version it needs, for a catalog that asks more of the app.
    var minimumApp: String
    /// Every file, by name, with its SHA-256.
    var files: [String: String]
    /// In a release's catalog.json only: the SHA-256 of catalog.zip.
    var zipSHA256: String?
    /// What this catalog brings, a line for each thing, for the notice and the
    /// notification: fixes/WHATS-NEW.txt or engine/WHATS-NEW.txt as the build found it.
    /// A catalog from before 1.6.4 has none.
    var notes: String?
}

/// What an update brings, as its publisher wrote it: a catalog's notes, a line for
/// each thing, or a release's notes in Markdown.
enum Notes {
    /// The things it brings, one short line each: of a list, each item's bold lead
    /// ("- **Fans at full speed.** macOS raises…" gives "Fans at full speed.") or its
    /// first sentence; of plain lines, each line's first sentence. Headings, nested
    /// items and whatever follows the first `limit` are left out.
    static func highlights(_ text: String?, limit: Int = 4) -> [String] {
        let lines = (text ?? "").components(separatedBy: .newlines)
        let items = lines.filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }.map { String($0.dropFirst(2)) }
        let plain = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix(" ") }
        return (items.isEmpty ? plain : items).compactMap { item -> String? in
            var lead = item.trimmingCharacters(in: .whitespaces)
            if lead.hasPrefix("**"), let end = lead.dropFirst(2).range(of: "**") {
                lead = String(lead.dropFirst(2)[..<end.lowerBound])
            } else if let stop = firstSentenceEnd(lead) {
                lead = String(lead[..<stop])
            }
            lead = lead.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespaces)
            return lead.isEmpty ? nil : lead
        }.prefix(limit).map { $0 }
    }

    /// Where the first sentence ends: after the first ". " that does not close an
    /// abbreviation of single letters, as "A.O.T. 3" does. Until 2026-12-09 the first ". "
    /// ended it, and the fixes catalog's note for A.O.T. 3 DEMO read "A.O.T." alone.
    static func firstSentenceEnd(_ text: String) -> String.Index? {
        var from = text.startIndex
        while let stop = text.range(of: ". ", range: from..<text.endIndex) {
            let word = text[..<stop.lowerBound].split(separator: " ").last ?? ""
            let parts = word.split(separator: ".", omittingEmptySubsequences: false)
            if !parts.allSatisfy({ $0.count == 1 && $0.first!.isLetter }) { return stop.upperBound }
            from = stop.upperBound
        }
        return nil
    }

    /// The same in one line, for a notification.
    static func line(_ text: String?) -> String {
        highlights(text, limit: 3).map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }
}

/// The three catalogs a release carries, each signed and versioned on its own, so
/// that new Wine modules for a new CrossOver come without touching the game
/// fixes, and the other way round, and a NotProton plugin without either. The fixes
/// and the Wine modules each have a setting for updates; the plugins follow the fixes'.
/// The plugins' catalog is from 2026-12-08: a release from before has none, and an app
/// from before does not look for it.
enum CatalogKind: String, CaseIterable {
    case fixes, modules, plugins

    /// The manifest's name, in the bundle and among a release's assets; the
    /// zip and the signature share the stem (catalog.zip, modules.json.sig).
    var stem: String {
        switch self {
        case .fixes: return "catalog"
        case .modules: return "modules"
        case .plugins: return "plugins"
        }
    }
    /// Where downloaded catalogs of this kind go, each under its version.
    var store: URL {
        switch self {
        case .fixes: return Paths.catalogs
        case .modules: return Paths.modules
        case .plugins: return Paths.plugins
        }
    }
    /// For the lines the agent and the window write.
    var noun: String {
        switch self {
        case .fixes: return "fixes"
        case .modules: return "Wine modules"
        case .plugins: return "NotProton plugins"
        }
    }
    /// What a catalog taken is called: "New fixes installed", "New Wine modules are ready".
    var news: String { "New " + noun }
}

enum Catalog {
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func manifest(in dir: URL, _ kind: CatalogKind = .fixes) -> CatalogManifest? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("\(kind.stem).json")) else { return nil }
        return try? JSONDecoder().decode(CatalogManifest.self, from: data)
    }

    /// The catalog to use: a downloaded one when it is newer than the bundle's
    /// and this app is new enough for it, else the bundle's own.
    static func active(_ kind: CatalogKind = .fixes) -> (dir: URL, manifest: CatalogManifest?) {
        let bundled = Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
        let mine = manifest(in: bundled, kind)
        let current = kind.store.appendingPathComponent("current").resolvingSymlinksInPath()
        if let theirs = manifest(in: current, kind),
           theirs.version > (mine?.version ?? 0),
           !versionLess(appVersion, theirs.minimumApp) {
            return (current, theirs)
        }
        return (bundled, mine)
    }

    /// The catalog's games: the validated ones, and with `testing` those still being
    /// tested too. Those are a table of their own, "testing", which an app older than
    /// the field never reads, so a fix nobody has validated reaches only someone who
    /// turned them on in Settings.
    /// The fixes installed only from the window are a table of their own too, "byHand", so that
    /// an app that would let the agent keep them never lists them.
    static func games(in dir: URL, testing: Bool = AutoSettings.load().testingFixes) -> [Game] {
        struct Table: Decodable { let games: [Game]; let testing: [Game]?; let byHand: [Game]? }
        let data = (try? Data(contentsOf: dir.appendingPathComponent("games.json"))) ?? Data()
        guard let table = try? JSONDecoder().decode(Table.self, from: data) else { return [] }
        let byHand = (table.byHand ?? []).filter { testing || $0.testing == nil }
        let more = (testing ? table.testing ?? [] : []) + byHand
        guard !more.isEmpty else { return table.games }
        return (table.games + more).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Dotted versions compared number by number: "1.10" is newer than "1.9".
    static func versionLess(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p < q }
        }
        return false
    }
}

// MARK: - One installer, from anywhere

enum Fixer {
    /// The installer's word for a folder: installed, outdated (an older build of
    /// the fix, which installing again replaces), absent, half, broken,
    /// noRecipe for a game build the fix has no recipe for yet, or blocked when
    /// it will not install here and says why; noCarrier when it found nothing
    /// there for the fix to ride on.
    static func status(_ game: Game, folder: URL, prefixes: [String], catalog: URL) async -> FixState {
        await look(game, folder: folder, prefixes: prefixes, catalog: catalog).state
    }

    /// What the installer says for each prefix, as one: the combined word, and the game's build and
    /// reason from a prefix that gave that word. A fix in a prefix keeps its "Why:" so: FC 27's
    /// half install says what is missing, and a runner it is not for says which one it needs.
    static func look(_ game: Game, folder: URL, prefixes: [String], catalog: URL) async -> Look {
        guard game.needsPrefix, !prefixes.isEmpty else {
            return await look(game, folder: folder, prefix: nil, catalog: catalog)
        }
        var looks: [Look] = []
        for p in prefixes { looks.append(await look(game, folder: folder, prefix: p, catalog: catalog)) }
        let state = combined(looks.map(\.state))
        let same = looks.filter { $0.state == state }
        var look = Look(state: state, build: (same.first ?? looks.first)?.build,
                        note: same.lazy.compactMap(\.note).first)
        look.error = same.first { !$0.error.isEmpty }?.error ?? []
        // The launch options are the game's, not a prefix's: off where any prefix reads them off.
        let switches = looks.compactMap(\.switchesOn)
        look.switchesOn = switches.isEmpty ? nil : !switches.contains(false)
        return look
    }

    /// One word for several prefixes: theirs when they agree; else a fix the
    /// installer could not place, one it will not install, one with no recipe
    /// for the game's build, a broken one, an older build, or a fix in some of
    /// them only.
    static func combined(_ states: [FixState]) -> FixState {
        guard let first = states.first else { return .unknown }
        if states.allSatisfy({ $0 == first }) { return first }
        if states.contains(.noCarrier) { return .noCarrier }
        if states.contains(.blocked) { return .blocked }
        if states.contains(.noRecipe) { return .noRecipe }
        if states.contains(.broken) { return .broken }
        if states.allSatisfy({ $0 == .installed || $0 == .outdated }) { return .outdated }
        return .half
    }

    static func status(_ game: Game, folder: URL, prefix: String?, catalog: URL) async -> FixState {
        await look(game, folder: folder, prefix: prefix, catalog: catalog).state
    }

    /// What an installer's --status says: the word, the game's build when it
    /// names it on a "Game build:" line, as one made for each build of the
    /// game does, and its reason when it gives one on a "Why:" line.
    struct Look {
        var state: FixState
        var build: String? = nil
        var note: String? = nil
        /// "plugin" or "folder" from a "way:" line; whether NotProton's row can load the fix
        /// here, and why not, from a "plugin: yes" or "plugin: no: <why>" line.
        var way: String? = nil
        var rowCan = false
        var rowWhy: String? = nil
        /// The tool Steam maps the game to, from a "tool:" line.
        var tool: String? = nil
        /// Whether every row switch of the fix is in the game's launch options, from a
        /// "switches: on" or "switches: off" line (a Game fix row installer's, 2026-12-14); nil
        /// where the installer says neither, as an older catalog's do. With them on, the agent
        /// puts the fix's files in with Steam and NotProton's app open (Agent.adoptFound).
        var switchesOn: Bool? = nil
        /// The installer's first "error:" line and the indented lines under it, as it wrote them:
        /// why --status gave no word (a prefix whose runner it cannot find, for one). For a report,
        /// not for the person: they name variables and paths, and some end on the line after.
        var error: [String] = []
        /// Only the word, the error and the switches of a look: what the agent keeps of several prefixes.
        static func wordAndError(_ other: Look) -> Look {
            var look = Look(state: other.state)
            look.error = other.error
            look.switchesOn = other.switchesOn
            return look
        }
    }

    static func look(_ game: Game, folder: URL, prefix: String?, catalog: URL) async -> Look {
        await statusRun(game, folder: folder, prefix: prefix, catalog: catalog).look
    }

    /// --status as it ran, every line it wrote, and what look makes of them: for
    /// a fix's report, which carries the installer's whole answer. `env`: more for the installer's
    /// environment (MGVF_STATUS_ONLY=1 from the agent for a fix installed from the window only: an
    /// installer that knows it answers --status whatever else it is given).
    static func statusRun(_ game: Game, folder: URL, prefix: String?, catalog: URL,
                          env more: [String: String] = [:]) async -> (lines: [String], look: Look) {
        let out = Collected()
        let code = await run(game, folder: folder, prefix: prefix, catalog: catalog, ["--status"], env: more) { out.add($0) }
        return (out.all, look(of: out.all, code: code))
    }

    /// "norecipe" is the word of an installer made for each build of the game
    /// for a build it has no recipe for yet; "blocked", of one that will not
    /// install here, with its reason on the "Why:" line.
    private static func look(of output: [String], code: Int32) -> Look {
        let lines = output.map { $0.trimmingCharacters(in: .whitespaces) }
        let word = lines.first { ["installed", "outdated", "broken", "half", "absent", "norecipe", "blocked", "notneeded"].contains($0) }
        func after(_ prefix: String) -> String? {
            lines.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }
        var look = Look(state: .noCarrier, build: after("Game build: "), note: after("Why: "))
        look.way = after("way: ")
        look.tool = after("tool: ")
        switch after("switches: ") {
        case "on": look.switchesOn = true
        case "off": look.switchesOn = false
        default: break
        }
        if let start = output.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("error: ") }) {
            let rest = output[(start + 1)...].prefix { $0.first == " " || $0.first == "\t" }
            look.error = [lines[start]] + rest.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if let row = after("plugin: ") {
            look.rowCan = row == "yes"
            if row.hasPrefix("no: ") { look.rowWhy = String(row.dropFirst(4)) }
        }
        guard code == 0, let word else { return look }
        switch word {
        case "installed": look.state = .installed
        case "outdated": look.state = .outdated
        case "half": look.state = .half
        case "broken": look.state = .broken
        case "norecipe": look.state = .noRecipe
        case "blocked": look.state = .blocked
        case "notneeded": look.state = .notNeeded
        default: look.state = .absent
        }
        return look
    }

    /// Runs the game's installer on its folder, holding the lock the app and the
    /// agent share, so the two never run an installer at once.
    /// The installer once for each prefix a fix that writes registry keys was
    /// given, stopping at the first that fails; once, for any other fix.
    /// An installer that takes minutes says how far it is, when asked to (MGVF_PROGRESS=1), with
    /// lines of "MGVF-PROGRESS <done> <total>". They go to `onProgress` as a fraction and never
    /// to `onLine`: whoever passes none simply does not see them.
    /// `way` names how a fix with two ways goes in ("plugin" or "folder", MGVF_FIX_WAY); with
    /// none, the installer keeps the way that is in place, and with none in place goes beside the
    /// game: the agent names the row's way for a NotProton game whose fix the row can load.
    /// `env`: more for the installer's environment (MGVF_UPDATE=1 for a fix installed from the
    /// window only whose row says Update: MacGameFix's newer parts go in, what the person chose stays).
    /// `control`: the window's Stop, and its row's "Waiting for another install to finish…".
    /// `unlessRunning`: the game is asked again once the lock is held, and with the game running
    /// no installer is started and `gameRunning` is returned (an install with Steam open, below).
    static func run(_ game: Game, folder: URL, prefixes: [String], catalog: URL, _ extra: [String], way: String? = nil,
                    env more: [String: String] = [:], control: RunControl? = nil, unlessRunning: Bool = false,
                    onProgress: (@Sendable (Double) -> Void)? = nil,
                    onLine: @escaping @Sendable (String) -> Void) async -> Int32 {
        guard game.needsPrefix, !prefixes.isEmpty else {
            return await run(game, folder: folder, prefix: nil, catalog: catalog, extra, way: way, env: more,
                             control: control, unlessRunning: unlessRunning, onProgress: onProgress, onLine: onLine)
        }
        for p in prefixes {
            // A stopped run goes into no other prefix.
            if control?.stopped == true { return 2 }
            // The way goes with each prefix too. Without it the installer keeps the way in place,
            // and with nothing in place that is the game's folder: NieR, chosen for NotProton's
            // plugins in the window, went in beside the game (2026-12-05).
            let code = await run(game, folder: folder, prefix: p, catalog: catalog, extra, way: way, env: more,
                                 control: control, unlessRunning: unlessRunning, onProgress: onProgress, onLine: onLine)
            if code != 0 { return code }
        }
        return 0
    }

    /// What `run` returns when asked `unlessRunning` and the game was running once the lock was
    /// held: no installer was started. Not an installer's status (those are 0 to 255; -1 is one
    /// that could not be started).
    static let gameRunning: Int32 = -2

    /// "MGVF-PROGRESS <done> <total>" as a fraction from 0 to 1; nil for any other line.
    static func progress(_ line: String) -> Double? {
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "MGVF-PROGRESS", let done = Double(parts[1]),
              let total = Double(parts[2]), total > 0 else { return nil }
        return min(1, max(0, done / total))
    }

    static func run(_ game: Game, folder: URL, prefix: String?, catalog: URL, _ extra: [String], way: String? = nil,
                    env more: [String: String] = [:], control: RunControl? = nil, unlessRunning: Bool = false,
                    onProgress: (@Sendable (Double) -> Void)? = nil,
                    onLine: @escaping @Sendable (String) -> Void) async -> Int32 {
        let lock = InstallLock(onWaiting: control?.onWaiting)
        defer { lock.release() }
        // The lock can be held for minutes (the window compiling Ori's shaders): with Steam open the
        // game may have been started meanwhile, and its fix's files are not changed under it (the
        // review of 2026-12-14: the agent asked only before it waited).
        if unlessRunning && isRunning(game) { return gameRunning }
        let script = catalog.appendingPathComponent(game.script).path
        var env: [String: String] = ["MGVF_MODULES": Catalog.active(.modules).dir.path, "MGVF_PROGRESS": "1"]
        env.merge(more) { _, new in new }
        if game.needsPrefix, let prefix { env["MGVF_BOTTLE"] = prefix }
        // Where a fix that changes a game's app keeps its original.
        if game.inApp { env["MGVF_APP_BACKUP"] = Paths.appBackup.path }
        if game.hasRowWay, let way { env["MGVF_FIX_WAY"] = way }
        return await runStreaming("/bin/bash", [script, folder.path] + extra, environment: env, control: control) { line in
            if let fraction = progress(line) { onProgress?(fraction) } else { onLine(line) }
        }
    }
}

/// An exclusive lock on a file in MacGameFix's support folder, held for one
/// installer run. Blocks until the other holder is done; `onWaiting` hears true when it has to
/// wait (the agent or another window is installing) and false once the lock is taken.
final class InstallLock: @unchecked Sendable {
    private var fd: Int32 = -1
    init(onWaiting: (@Sendable (Bool) -> Void)? = nil) {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        fd = open(Paths.installLock.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            onWaiting?(true)
            flock(fd, LOCK_EX)
            onWaiting?(false)
        }
    }
    func release() {
        if fd >= 0 { flock(fd, LOCK_UN); close(fd); fd = -1 }
    }
    deinit { release() }

    /// Whether an installer holds the lock now (the window compiling Ori's shaders for half an hour):
    /// asked without waiting, and let go at once.
    static func held() -> Bool {
        let fd = open(Paths.installLock.path, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { return true }
        flock(fd, LOCK_UN)
        return false
    }
}

// MARK: - What Steam says about a game folder

struct SteamApp {
    let appid: String
    let buildid: String
    /// 4 is "fully installed"; anything else is Steam still writing the game.
    let stateFlags: String

    var settled: Bool { stateFlags == "4" }

    /// The appmanifest whose installdir is this folder, beside its library.
    static func of(folder: URL) -> SteamApp? {
        let common = folder.deletingLastPathComponent(), steamapps = common.deletingLastPathComponent()
        guard common.lastPathComponent == "common", steamapps.lastPathComponent == "steamapps" else { return nil }
        let manifests = ((try? FileManager.default.contentsOfDirectory(at: steamapps, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("appmanifest_") && $0.pathExtension == "acf" }
        for m in manifests {
            guard let text = try? String(contentsOf: m, encoding: .utf8) else { continue }
            var fields: [String: String] = [:]
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
                if parts.count >= 4, fields[String(parts[1])] == nil { fields[String(parts[1])] = String(parts[3]) }
            }
            guard fields["installdir"] == folder.lastPathComponent else { continue }
            return SteamApp(appid: fields["appid"] ?? "", buildid: fields["buildid"] ?? "",
                            stateFlags: fields["StateFlags"] ?? "")
        }
        return nil
    }
}

/// Is the game running? Under Wine its executable's name is in the command
/// line of the process that runs it, and a macOS game's is in its path.
func isRunning(_ game: Game) -> Bool {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/ps")
    proc.arguments = ["-axo", "args="]
    let pipe = Pipe()
    proc.standardOutput = pipe
    guard (try? proc.run()) != nil else { return false }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    let exes = ([game.exe] + (game.alsoRuns ?? [])).map { $0.lowercased() }
    return String(decoding: data, as: UTF8.self).lowercased()
        .split(separator: "\n").contains { line in exes.contains { line.contains($0) } }
}
