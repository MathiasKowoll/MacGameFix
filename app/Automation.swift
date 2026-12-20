// MacGameFix in the background: an agent that keeps the fixes the user marked
// applied, a catalog of fixes that updates itself from the releases, and a
// report the user can send when a fix does not take.
//
// - The agent (a LaunchAgent running this binary with --agent, which lives in
//   the menu bar: MenuBar.swift) looks at every marked game every two minutes. When Steam has changed the game since the last
//   look (a new build, or a verify that put the original files back), or a new
//   catalog arrived, it asks the installer, and installs again when the fix is
//   gone -- only with the game closed and Steam done writing it.
// - The catalog is the installers and every file they name. A release carries
//   catalog.json (signed, with catalog.json.sig) and catalog.zip; the agent
//   takes a newer one only when the signature verifies with the key built into
//   this app and every file matches its hash, and switches to it at once.
// - Nothing is sent anywhere by itself. A failure becomes a notification whose
//   button opens GitHub's new-issue page, filled in and scrubbed of the user's
//   name, home folder and serial number, for the user to read and send.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CryptoKit
import Foundation
import IOKit
import UserNotifications

// MARK: - Settings the app writes and the agent reads

struct KeptGame: Codable, Hashable {
    var name: String
    var folder: String
    /// The prefixes chosen for a title that writes registry keys.
    var prefixes: [String] = []
    /// When the person turned Keep on in the window (Model.setKept), nil for a game the agent took
    /// up (adoptFound) or one kept before 2.1.1. The kept loop looks at a game it last looked at
    /// before this, as at a new build (2.1.1): until then a game whose fix was removed and kept
    /// again waited for the next change or `recheck`, up to six hours (the review of PR 3).
    var since: Date?
    var key: String { gameKey(URL(fileURLWithPath: folder), name) }

    init(name: String, folder: String, prefixes: [String] = [], since: Date? = nil) {
        self.name = name; self.folder = folder; self.prefixes = prefixes; self.since = since
    }

    private enum CodingKeys: String, CodingKey { case name, folder, prefixes, prefix, since }

    // Before 1.5.1 a game had one prefix, written as "prefix".
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        folder = try c.decode(String.self, forKey: .folder)
        prefixes = try c.decodeIfPresent([String].self, forKey: .prefixes)
            ?? (try c.decodeIfPresent(String.self, forKey: .prefix)).map { [$0] } ?? []
        since = try c.decodeIfPresent(Date.self, forKey: .since)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(folder, forKey: .folder)
        if !prefixes.isEmpty { try c.encode(prefixes, forKey: .prefixes) }
        if let since { try c.encode(since, forKey: .since) }
    }
}

struct AutoSettings: Codable {
    var kept: [KeptGame] = []
    /// Look for newer catalogs of fixes in the releases.
    var updates = true
    /// With `updates`, ask before installing a newer catalog instead of taking it.
    var askFirst = false
    /// The same two for the Wine modules, which update on their own (Engine.swift).
    var modulesUpdates = true
    var modulesAskFirst = false
    /// Look for a newer MacGameFix in the releases and say so (AppUpdate.swift). It is
    /// never installed without the user asking.
    var appUpdates = true
    /// How often the releases are asked, in minutes, for the two catalogs and the app
    /// alike: Settings › Updates chooses it (AutoSettings.intervals), and any other
    /// value written into this file is kept and said as it is. One pass asks GitHub's
    /// API once (Updater.release), and GitHub gives an address without an account 60
    /// answers an hour, so nothing under ten minutes is taken.
    var updateMinutes = 60
    var updateEvery: TimeInterval { TimeInterval(max(10, updateMinutes) * 60) }
    /// The intervals Settings offers, in minutes.
    static let intervals = [10, 60, 1440]
    /// The same in words, as Settings says it: "every hour", "every 10 minutes", "once a day".
    var updateWords: String { AutoSettings.words(updateMinutes) }
    static func words(_ minutes: Int) -> String {
        let minutes = max(10, minutes)
        if minutes == 60 { return "every hour" }
        if minutes == 1440 { return "once a day" }
        if minutes % 1440 == 0 { return "every \(minutes / 1440) days" }
        if minutes % 60 == 0 { return "every \(minutes / 60) hours" }
        return "every \(minutes) minutes"
    }
    /// Nothing is looked for: either catalog's switch off is the one choice at Off.
    var updatesOff: Bool { !updates || !modulesUpdates }
    /// The CrossOver folders the user put the Wine modules into, which the agent
    /// keeps them in, and those the user took them out of, which it leaves alone.
    var modulesKept: [String] = []
    var modulesDeclined: [String] = []
    /// The same for Rosetta's CPU (EnginePart.rosetta). It came after the controls, and
    /// is on wherever the controls are unless the user took it out: rosettaKept holds
    /// where it was put on its own, rosettaDeclined where it was taken out.
    var rosettaKept: [String] = []
    var rosettaDeclined: [String] = []
    /// On automatic, also put them into a runner NotProton adds for a new CrossOver build.
    var modulesNewBuilds = true
    /// When the user last opened the window: what the agent did before it has been seen.
    var seen = Date.distantPast
    /// The menu bar shows a connected controller's battery.
    var padBattery = true
    /// What stands beside it: "raccoon" (the raccoon and a gamepad), "gamepad", or "none".
    var batteryIcon = "raccoon"
    /// Games also lists the fixes still being tested: games.json's "testing" table.
    var testingFixes = false
    /// Each NotProton game's compiled shaders are kept whole (ShaderCache.swift).
    var shaderCache = true
    /// The notice above the tabs that NotProton's plugins are not installed was sent away.
    var pluginsNoticeOff = false
    /// The one-time offer above the tabs of the fans at full speed for every game was sent away,
    /// or the helper was installed: it is not shown again (the user, 2026-12-14). The switch stays
    /// in Improvements › Fans.
    var fansOfferOff = false
    /// Settings › CrossOver: the CrossOver tab, with the fixes beside a game in a CrossOver
    /// bottle and the DualSense controllers for CrossOver apps (the user, 2026-12-08: CrossOver
    /// shows only where it is asked for). Nil until it is chosen, and then off for everyone
    /// (Model.crossOverShown; the user, 2026-12-09).
    var crossOver: Bool? = nil
    /// Whether NotProton's Game fixes entry is installed (true) or was removed (false), as the
    /// window last did it; nil until either was recorded, when the agent reads it once from the
    /// entry itself (GameFixesAhead.state). While it is true the agent installs and keeps the fix
    /// of a NotProton game Steam installs later (Agent.adoptFound).
    var gameFixes: Bool? = nil
    /// The games (KeptGame.key) whose Keep the user turned off: the agent never takes them up by
    /// itself. Installing the Game fixes entry from the window keeps every game it finds again,
    /// and takes each of those off the list (Model.gameFixes).
    var keepDeclined: [String] = []
    /// The games (KeptGame.key) the person moved to CrossOver: each in a Steam library both the
    /// Steam of macOS and a bottle's list, with a fix that goes beside the game. Every other game
    /// macOS's Steam can see is NotProton's (the user, 2026-12-08; Libraries.Placement). Written by
    /// the window alone; the agent reads it to tell a kept game's way, and keeps it when it saves.
    var crossOverGames: [String] = []
    /// The last folder the person chose for a fix installed from the window only that asks for one
    /// (Game.byHandFolder), by game: its folder panel opens there next time, so choosing it again,
    /// after an install that stopped, is one click. Written by the window alone.
    var chosenFolders: [String: String] = [:]
    /// The fixes installed from the window only (Game.byHand) that went in, with their folder and
    /// prefix: recorded by the window after an install that worked and taken out after a removal
    /// that worked. The agent never installs them; it asks their installers --status alone
    /// (MGVF_STATUS_ONLY=1) when Steam's build, macOS or the catalog changes, and at each `recheck`,
    /// and says once when one needs installing again (Agent.byHandPass). Written by the window alone.
    var byHandInstalled: [KeptGame] = []
    /// Settings › Steam: MacGameFix switches NotProton rows on in Steam's launch options by itself
    /// (RowsByGame.pass: every game's rows, the catalog's, the ones laid down ahead, Game Feel's).
    /// Off until the person turns it on; off, what it switched on by itself is given back (the
    /// user, 2026-12-20, after NotProton's author found the Audio at any output rate row and
    /// others in his games' launch options). What the person asks for by hand, a game's fix
    /// installed or Game Feel's switch, still writes them.
    var launchOptionsRows = false

    init() {}

    // Fields a later version added are absent from an older file: read what is there.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kept = try c.decodeIfPresent([KeptGame].self, forKey: .kept) ?? []
        updates = try c.decodeIfPresent(Bool.self, forKey: .updates) ?? true
        askFirst = try c.decodeIfPresent(Bool.self, forKey: .askFirst) ?? false
        modulesUpdates = try c.decodeIfPresent(Bool.self, forKey: .modulesUpdates) ?? true
        modulesAskFirst = try c.decodeIfPresent(Bool.self, forKey: .modulesAskFirst) ?? false
        appUpdates = try c.decodeIfPresent(Bool.self, forKey: .appUpdates) ?? true
        updateMinutes = try c.decodeIfPresent(Int.self, forKey: .updateMinutes) ?? 60
        modulesKept = try c.decodeIfPresent([String].self, forKey: .modulesKept) ?? []
        modulesDeclined = try c.decodeIfPresent([String].self, forKey: .modulesDeclined) ?? []
        rosettaKept = try c.decodeIfPresent([String].self, forKey: .rosettaKept) ?? []
        rosettaDeclined = try c.decodeIfPresent([String].self, forKey: .rosettaDeclined) ?? []
        modulesNewBuilds = try c.decodeIfPresent(Bool.self, forKey: .modulesNewBuilds) ?? true
        seen = try c.decodeIfPresent(Date.self, forKey: .seen) ?? .distantPast
        padBattery = try c.decodeIfPresent(Bool.self, forKey: .padBattery) ?? true
        batteryIcon = try c.decodeIfPresent(String.self, forKey: .batteryIcon) ?? "raccoon"
        testingFixes = try c.decodeIfPresent(Bool.self, forKey: .testingFixes) ?? false
        shaderCache = try c.decodeIfPresent(Bool.self, forKey: .shaderCache) ?? true
        pluginsNoticeOff = try c.decodeIfPresent(Bool.self, forKey: .pluginsNoticeOff) ?? false
        fansOfferOff = try c.decodeIfPresent(Bool.self, forKey: .fansOfferOff) ?? false
        crossOver = try c.decodeIfPresent(Bool.self, forKey: .crossOver)
        gameFixes = try c.decodeIfPresent(Bool.self, forKey: .gameFixes)
        keepDeclined = try c.decodeIfPresent([String].self, forKey: .keepDeclined) ?? []
        crossOverGames = try c.decodeIfPresent([String].self, forKey: .crossOverGames) ?? []
        chosenFolders = try c.decodeIfPresent([String: String].self, forKey: .chosenFolders) ?? [:]
        byHandInstalled = try c.decodeIfPresent([KeptGame].self, forKey: .byHandInstalled) ?? []
        launchOptionsRows = try c.decodeIfPresent(Bool.self, forKey: .launchOptionsRows) ?? false
    }

    /// The Game fixes entry installed or removed outside the window (--plugins-install,
    /// --plugins-remove), recorded in the file as the window records it.
    static func recordGameFixes(_ on: Bool) {
        var settings = load()
        settings.gameFixes = on
        settings.save()
    }

    /// Whether the agent keeps an improvement in a CrossOver folder.
    func kept(_ part: EnginePart, _ path: String) -> Bool {
        let key = Engine.resolved(path)
        func has(_ list: [String]) -> Bool { list.contains { Engine.resolved($0) == key } }
        switch part {
        case .controls: return has(modulesKept)
        case .rosetta: return has(rosettaKept) || (has(modulesKept) && !has(rosettaDeclined))
        }
    }

    /// Whether the user took an improvement out of a CrossOver folder, which the agent then leaves alone.
    func declined(_ part: EnginePart, _ path: String) -> Bool {
        let key = Engine.resolved(path)
        return (part == .controls ? modulesDeclined : rosettaDeclined).contains { Engine.resolved($0) == key }
    }

    /// Neither kept nor taken out by the user: an improvement that is no longer put into this
    /// CrossOver folder (a NotProton runner the modules left to CodeWeavers' files).
    mutating func forget(_ part: EnginePart, _ path: String) {
        let key = Engine.resolved(path)
        switch part {
        case .controls:
            modulesKept.removeAll { Engine.resolved($0) == key }
            modulesDeclined.removeAll { Engine.resolved($0) == key }
        case .rosetta:
            rosettaKept.removeAll { Engine.resolved($0) == key }
            rosettaDeclined.removeAll { Engine.resolved($0) == key }
        }
    }

    /// Kept from now on, or taken out and left alone.
    mutating func setKept(_ part: EnginePart, _ path: String, _ on: Bool) {
        let key = Engine.resolved(path)
        switch part {
        case .controls:
            modulesKept.removeAll { Engine.resolved($0) == key }
            modulesDeclined.removeAll { Engine.resolved($0) == key }
            if on { modulesKept.append(key) } else { modulesDeclined.append(key) }
        case .rosetta:
            rosettaKept.removeAll { Engine.resolved($0) == key }
            rosettaDeclined.removeAll { Engine.resolved($0) == key }
            if on { rosettaKept.append(key) } else { rosettaDeclined.append(key) }
        }
    }

    static func load() -> AutoSettings {
        guard let data = try? Data(contentsOf: Paths.settings),
              let s = try? JSONDecoder().decode(AutoSettings.self, from: data) else { return AutoSettings() }
        return s
    }

    func save() {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Paths.settings, options: .atomic) }
    }
}

// MARK: - What the agent remembers

struct AgentEvent: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var game: String
    var message: String
    var failed: Bool
    /// GitHub's new-issue page, filled in, for a failure.
    var report: String?

    /// Something the user would want to look at: new fixes, or a failure.
    var asksForALook: Bool { failed || game.isEmpty }
}

struct GameMemory: Codable {
    var build = ""
    var catalog = 0
    /// The NotProton the game was last looked at with (NotProtonVersion.build): another one may
    /// read rows with other limits, and the rows MacGameFix wrote for it are written again.
    var notproton = ""
    var checked = Date.distantPast
    var state = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        build = try c.decodeIfPresent(String.self, forKey: .build) ?? ""
        catalog = try c.decodeIfPresent(Int.self, forKey: .catalog) ?? 0
        notproton = try c.decodeIfPresent(String.self, forKey: .notproton) ?? ""
        checked = try c.decodeIfPresent(Date.self, forKey: .checked) ?? .distantPast
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
    }
}

struct AgentState: Codable {
    var games: [String: GameMemory] = [:]
    var events: [AgentEvent] = []
    var lastUpdateCheck = Date.distantPast
    var lastUpdate = ""
    /// A newer, verified catalog the user was asked about and has not installed; 0 for none.
    var available = 0
    /// The same three for the Wine modules' catalog.
    var lastModulesCheck = Date.distantPast
    var lastModulesUpdate = ""
    var availableModules = 0
    /// And for the NotProton plugins' catalog.
    var lastPluginsCheck = Date.distantPast
    var lastPluginsUpdate = ""
    var availablePlugins = 0
    /// The same for the app itself: when the releases were last asked, what was said,
    /// and the newer MacGameFix found, with its release's page; "" for none.
    var lastAppCheck = Date.distantPast
    var lastApp = ""
    var availableApp = ""
    var availableAppPage = ""
    /// What each thing that waits brings, as its publisher wrote it (Notes): the two
    /// catalogs asked about first, and the newer MacGameFix.
    var availableNotes = ""
    var availableModulesNotes = ""
    var availablePluginsNotes = ""
    var availableAppNotes = ""
    /// The CrossOver folders the agent has seen, to tell a new NotProton runner
    /// from one the user simply never chose; and what it last said of each.
    var engineSeen: [String]?
    var engineNoted: [String: String] = [:]
    /// The catalog of fixes whose games on this Mac were last looked at (Agent.noteGames),
    /// and the fixes it had, by name: nil until the first look, which only learns them.
    var gamesCatalog = 0
    var fixesKnown: [String]?

    init() {}

    // Fields a later version added are absent from an older file: read what is there.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        games = try c.decodeIfPresent([String: GameMemory].self, forKey: .games) ?? [:]
        events = try c.decodeIfPresent([AgentEvent].self, forKey: .events) ?? []
        lastUpdateCheck = try c.decodeIfPresent(Date.self, forKey: .lastUpdateCheck) ?? .distantPast
        lastUpdate = try c.decodeIfPresent(String.self, forKey: .lastUpdate) ?? ""
        available = try c.decodeIfPresent(Int.self, forKey: .available) ?? 0
        lastModulesCheck = try c.decodeIfPresent(Date.self, forKey: .lastModulesCheck) ?? .distantPast
        lastModulesUpdate = try c.decodeIfPresent(String.self, forKey: .lastModulesUpdate) ?? ""
        availableModules = try c.decodeIfPresent(Int.self, forKey: .availableModules) ?? 0
        lastPluginsCheck = try c.decodeIfPresent(Date.self, forKey: .lastPluginsCheck) ?? .distantPast
        lastPluginsUpdate = try c.decodeIfPresent(String.self, forKey: .lastPluginsUpdate) ?? ""
        availablePlugins = try c.decodeIfPresent(Int.self, forKey: .availablePlugins) ?? 0
        availablePluginsNotes = try c.decodeIfPresent(String.self, forKey: .availablePluginsNotes) ?? ""
        lastAppCheck = try c.decodeIfPresent(Date.self, forKey: .lastAppCheck) ?? .distantPast
        lastApp = try c.decodeIfPresent(String.self, forKey: .lastApp) ?? ""
        availableApp = try c.decodeIfPresent(String.self, forKey: .availableApp) ?? ""
        availableAppPage = try c.decodeIfPresent(String.self, forKey: .availableAppPage) ?? ""
        availableNotes = try c.decodeIfPresent(String.self, forKey: .availableNotes) ?? ""
        availableModulesNotes = try c.decodeIfPresent(String.self, forKey: .availableModulesNotes) ?? ""
        availableAppNotes = try c.decodeIfPresent(String.self, forKey: .availableAppNotes) ?? ""
        engineSeen = try c.decodeIfPresent([String].self, forKey: .engineSeen)
        engineNoted = try c.decodeIfPresent([String: String].self, forKey: .engineNoted) ?? [:]
        gamesCatalog = try c.decodeIfPresent(Int.self, forKey: .gamesCatalog) ?? 0
        fixesKnown = try c.decodeIfPresent([String].self, forKey: .fixesKnown)
    }

    /// The waiting catalog, while it is still newer than the one in use.
    var waiting: Int? {
        available > (Catalog.active().manifest?.version ?? 0) ? available : nil
    }
    var waitingModules: Int? {
        availableModules > (Catalog.active(.modules).manifest?.version ?? 0) ? availableModules : nil
    }
    var waitingPlugins: Int? {
        availablePlugins > (Catalog.active(.plugins).manifest?.version ?? 0) ? availablePlugins : nil
    }
    /// Whether a catalog of any kind waits.
    var catalogsWait: Bool { waiting != nil || waitingModules != nil || waitingPlugins != nil }
    /// The newer MacGameFix found, while it is still newer than the one running: the
    /// app that took its place no longer has it waiting.
    var waitingApp: String? {
        !availableApp.isEmpty && Catalog.versionLess(Catalog.appVersion, availableApp) ? availableApp : nil
    }

    /// When anything new was last looked for, by the agent or by the window: the latest
    /// of the four questions, which one pass asks together. Nil before the first.
    var lastLook: Date? {
        let latest = max(lastUpdateCheck, lastModulesCheck, lastPluginsCheck, lastAppCheck)
        return latest > Date(timeIntervalSince1970: 0) ? latest : nil
    }

    /// Everything the releases bring, in one line: what waits for the user, or that
    /// nothing does. The menu's line, and the notification after Check for Updates.
    var updateSummary: String {
        var parts: [String] = []
        if let version = waitingApp { parts.append("MacGameFix \(version)") }
        if waiting != nil { parts.append("new fixes") }
        if waitingModules != nil { parts.append("new Wine modules") }
        if waitingPlugins != nil { parts.append("new NotProton plugins") }
        if !parts.isEmpty { return "An update is available: " + parts.joined(separator: ", ") + "." }
        if let failed = [lastUpdate, lastModulesUpdate, lastPluginsUpdate, lastApp].first(where: { $0.hasPrefix("Update check failed") }) {
            return failed
        }
        return "MacGameFix \(Catalog.appVersion) and its fixes are up to date."
    }

    /// What a look at the releases found of the app, kept for the menu and the window.
    mutating func note(app offer: AppUpdate.Offer?, at now: Date) {
        lastAppCheck = now
        availableApp = offer?.version ?? ""
        availableAppPage = offer?.page?.absoluteString ?? ""
        availableAppNotes = offer?.notes ?? ""
        lastApp = offer.map { "MacGameFix \($0.version) is available." }
            ?? "MacGameFix is up to date (\(Catalog.appVersion))."
    }

    /// Where each kind's check is remembered.
    static func checked(_ kind: CatalogKind) -> WritableKeyPath<AgentState, Date> {
        switch kind {
        case .fixes: return \.lastUpdateCheck
        case .modules: return \.lastModulesCheck
        case .plugins: return \.lastPluginsCheck
        }
    }
    static func line(_ kind: CatalogKind) -> WritableKeyPath<AgentState, String> {
        switch kind {
        case .fixes: return \.lastUpdate
        case .modules: return \.lastModulesUpdate
        case .plugins: return \.lastPluginsUpdate
        }
    }
    static func offered(_ kind: CatalogKind) -> WritableKeyPath<AgentState, Int> {
        switch kind {
        case .fixes: return \.available
        case .modules: return \.availableModules
        case .plugins: return \.availablePlugins
        }
    }
    static func offeredNotes(_ kind: CatalogKind) -> WritableKeyPath<AgentState, String> {
        switch kind {
        case .fixes: return \.availableNotes
        case .modules: return \.availableModulesNotes
        case .plugins: return \.availablePluginsNotes
        }
    }

    static func load() -> AgentState {
        guard let data = try? Data(contentsOf: Paths.state),
              let s = try? JSONDecoder().decode(AgentState.self, from: data) else { return AgentState() }
        return s
    }

    func save() {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Paths.state, options: .atomic) }
    }

    /// Whether something the agent did asks for a look and came after `seen`:
    /// the menu bar's dot.
    func news(since seen: Date) -> Bool { events.contains { $0.date > seen && $0.asksForALook } }

    mutating func record(_ event: AgentEvent) {
        events.append(event)
        if events.count > 50 { events.removeFirst(events.count - 50) }
    }
}

// MARK: - The agent

enum Agent {
    /// Looks again at a game that has not changed after this long anyway.
    static let recheck: TimeInterval = 6 * 3600

    /// One kind of catalog, when it is time or when asked: asked first, the
    /// release's catalog is verified and offered once and nothing is installed;
    /// otherwise it is taken. `force` is the user asking, which installs.
    private static func updateCatalog(_ kind: CatalogKind, now: Date, force: Bool, on: Bool, ask: Bool, every: TimeInterval,
                                      state: inout AgentState, events: inout [AgentEvent]) async {
        guard force || (on && now.timeIntervalSince(state[keyPath: AgentState.checked(kind)]) > every)
        else { return }
        state[keyPath: AgentState.checked(kind)] = now
        let what = kind.news
        if ask && !force {
            do {
                if let (version, notes) = try await Updater.check(kind) {
                    if state[keyPath: AgentState.offered(kind)] != version {
                        let brings = Notes.line(notes)
                        events.append(AgentEvent(date: now, game: "",
                                                 message: "\(what) are ready (catalog \(version)). Install them from the "
                                                     + "menu bar or MacGameFix's Settings." + (brings.isEmpty ? "" : " " + brings),
                                                 failed: false))
                    }
                    state[keyPath: AgentState.offered(kind)] = version
                    state[keyPath: AgentState.offeredNotes(kind)] = notes ?? ""
                    state[keyPath: AgentState.line(kind)] = "\(what) are ready: catalog \(version)."
                } else {
                    state[keyPath: AgentState.offered(kind)] = 0
                    state[keyPath: AgentState.offeredNotes(kind)] = ""
                    state[keyPath: AgentState.line(kind)] =
                        "The \(kind.noun) are up to date (catalog \(Catalog.active(kind).manifest?.version ?? 0))."
                }
            } catch {
                state[keyPath: AgentState.line(kind)] = "Update check failed: \(error.localizedDescription)"
            }
            return
        }
        let before = Set(Catalog.games(in: Catalog.active().dir).map(\.name))
        do {
            let line = try await Updater.update(kind)
            state[keyPath: AgentState.offered(kind)] = 0
            state[keyPath: AgentState.offeredNotes(kind)] = ""
            state[keyPath: AgentState.line(kind)] = line
            let added = kind == .fixes
                ? Catalog.games(in: Catalog.active().dir).map(\.name).filter { !before.contains($0) } : []
            // What the catalog taken brings, in its publisher's words, after what is said anyway.
            let brings = line.hasPrefix(what) ? Notes.line(Catalog.active(kind).manifest?.notes) : ""
            if !added.isEmpty {
                events.append(AgentEvent(date: now, game: "", message: "New fixes: " + added.joined(separator: ", ")
                                             + (brings.isEmpty ? "" : ". " + brings), failed: false))
            } else if line.hasPrefix(what) {
                events.append(AgentEvent(date: now, game: "",
                                         message: "The \(kind.noun) were updated."
                                             + (brings.isEmpty ? "" : " " + brings),
                                         failed: false))
            }
        } catch {
            state[keyPath: AgentState.line(kind)] = "Update check failed: \(error.localizedDescription)"
        }
    }

    /// A newer MacGameFix, when it is time or when asked: said once for each version,
    /// and never installed from here. The window does that, when the user asks.
    private static func lookForApp(now: Date, force: Bool, on: Bool, every: TimeInterval,
                                   state: inout AgentState, events: inout [AgentEvent]) async {
        guard force || (on && now.timeIntervalSince(state.lastAppCheck) > every) else { return }
        do {
            let offer = try await AppUpdate.check()
            if let offer, state.availableApp != offer.version {
                let brings = Notes.line(offer.notes)
                events.append(AgentEvent(date: now, game: "",
                                         message: "MacGameFix \(offer.version) is available. Open MacGameFix to update."
                                             + (brings.isEmpty ? "" : " " + brings), failed: false))
            }
            state.note(app: offer, at: now)
        } catch {
            state.lastAppCheck = now
            state.lastApp = "Update check failed: \(error.localizedDescription)"
        }
    }

    /// The games on this Mac that a catalog of fixes coming into use touches, said once
    /// for each catalog: a fix that is installed and has a newer build in it, and a fix
    /// it did not have before for a game that is here. However the catalog came: taken
    /// by the agent, by Update in the window, or inside a new MacGameFix. A game marked
    /// Keep is left to the look after this one, which installs the newer build and says
    /// so. The first look only learns which fixes there are, so a MacGameFix that starts
    /// doing this does not begin with a notification about what was there all along.
    /// Each game's installer is asked with --status, which changes nothing; a game Steam
    /// is still writing is not asked.
    private static func noteGames(_ games: [Game], catalog dir: URL, version: Int, settings: AutoSettings,
                                  state: inout AgentState, now: Date) async -> [AgentEvent] {
        guard version != state.gamesCatalog else { return [] }
        let known = state.fixesKnown.map { Set($0) }
        state.gamesCatalog = version
        state.fixesKnown = games.map(\.name)
        guard let known else { return [] }
        let kept = Set(settings.kept.map(\.key)), declined = Set(settings.keepDeclined)
        let watched = Set(settings.byHandInstalled.map(\.key))
        // Each game is named with where its fix is installed from (Hint), one notice for each.
        var behind: [(name: String, hint: Hint)] = [], added: [(name: String, hint: Hint)] = []
        for hit in Libraries.find(games, extra: Libraries.extraFolders, crossOver: Set(settings.crossOverGames)).hits
        where !kept.contains(hit.key) {
            // While the Game fixes entry is installed, a NotProton game's fix is the agent's to
            // install (adoptFound), not one to go and install from the window.
            if settings.gameFixes == true && adoptable(hit) && !declined.contains(hit.key) { continue }
            // Its fix needs what MacGameFix does for NotProton alone: nothing to install there.
            if hit.onlyNotProton { continue }
            // Installed from the window and watched by byHandPass, which says it once, as the game's.
            if hit.game.byHand != nil && watched.contains(hit.key) { continue }
            if let steam = SteamApp.of(folder: hit.folder), !steam.settled { continue }
            if hit.game.needsPrefix && hit.chosen.isEmpty { continue }
            let word = await Fixer.status(hit.game, folder: hit.folder, prefixes: hit.chosen.map(\.path.path), catalog: dir)
            let name = hit.game.name, hint = Hint.of(hit, declined: declined.contains(hit.key),
                                                          entry: settings.gameFixes == true)
            if word == .outdated, !behind.contains(where: { $0.name == name }) { behind.append((name, hint)) }
            if word == .absent, !known.contains(name), !added.contains(where: { $0.name == name }) { added.append((name, hint)) }
        }
        var events: [AgentEvent] = []
        // The CrossOver tab is hidden until the person turns it on (Model.crossOverShown): until
        // then the notice says where it is shown.
        let tab = settings.crossOver == true ? "" : " " + Hint.showTab
        for hint in Hint.allCases {
            let late = behind.filter { $0.hint == hint }.map(\.name), new = added.filter { $0.hint == hint }.map(\.name)
            let more = hint == .crossOver ? tab : ""
            if !late.isEmpty {
                events.append(AgentEvent(date: now, game: "", message: UpdateWords.behind(late) + " " + hint.behind + more, failed: false))
            }
            if !new.isEmpty {
                events.append(AgentEvent(date: now, game: "", message: UpdateWords.added(new) + " " + hint.added + more, failed: false))
            }
        }
        return events
    }

    /// Where a game's fix is installed from, as the agent's notices say it (the user, 2026-12-08):
    /// a game played in CrossOver from the CrossOver tab; a NotProton game's from Game fixes, in
    /// Improvements › NotProton plugins, but one installed from the window only, from Games, and
    /// one whose Keep the person turned off, by turning it on again. "Install it from MacGameFix's
    /// Games tab" was said of every game until then, and Games has no Install for most of them.
    /// A game whose Keep is off is told to turn it on whatever its fix: from 2.1.1 installing
    /// Game fixes leaves such a game out (Model.gameFixes), so "Game fixes installs it" is not
    /// true of it. Until then only a fix NotProton's Game fix row loads was.
    /// With the entry installed (`entry`), a fix NotProton's plugins do not load (not adoptable,
    /// Cyberpunk 2077's among them) is told to turn Keep on too (2.1.1): Game
    /// fixes installed the fixes of the games found when it went in, and installs nothing for a game
    /// Steam installs later; only Keep does.
    enum Hint: CaseIterable {
        case crossOver, byHand, keepOff, gameFixes

        static func of(_ hit: Hit, declined: Bool, entry: Bool) -> Hint {
            if hit.crossOver { return .crossOver }
            if hit.game.byHand != nil { return .byHand }
            return declined || (entry && !adoptable(hit)) ? .keepOff : .gameFixes
        }

        /// After a CrossOver notice, unless the person turned the tab on.
        static let showTab = "If MacGameFix has no CrossOver tab, turn on Show CrossOver Tab in its Settings."

        /// After "A newer fix is ready for: …".
        var behind: String {
            switch self {
            case .crossOver: return "Install it from MacGameFix's CrossOver tab; a game marked Keep gets it by itself."
            case .byHand: return "Install it from MacGameFix's Games tab."
            case .keepOff: return "Turn Keep on for the game in MacGameFix's Games tab, and MacGameFix installs it."
            case .gameFixes: return "Game fixes, in MacGameFix's Improvements › NotProton plugins, installs it; a game marked Keep gets it by itself."
            }
        }

        /// After "MacGameFix now has a fix for: …, on this Mac."
        var added: String {
            switch self {
            case .crossOver: return "Install it from MacGameFix's CrossOver tab."
            case .byHand: return "Install it from MacGameFix's Games tab."
            case .keepOff: return "Turn Keep on for the game in MacGameFix's Games tab, and MacGameFix installs it."
            case .gameFixes: return "Game fixes, in MacGameFix's Improvements › NotProton plugins, installs it."
            }
        }
    }

    /// Whether adoptFound runs the game's installer for what its --status look found: not for a fix
    /// it keeps with nothing run (in place and not beside the game, not needed, waiting for a recipe),
    /// nor for one it refuses (blocked, nothing to ride on, unknown, or one the row cannot load).
    /// An installer's status for an install of the files only (MGVF_FILES_ONLY) refused because a
    /// switch is missing from the game's launch options while Steam is open: nothing was changed,
    /// and the fix waits for Steam to close (notproton-plugins.sh, np_files_only_gate).
    static let filesOnlyRefused: Int32 = 75

    /// Set for every install the agent starts having found Steam and NotProton's app closed: an
    /// installer that finds Steam open after all, a switch to write, refuses with filesOnlyRefused
    /// before anything is written, rather than put the files in with the rows off (the review of
    /// 2026-12-14; notproton-plugins.sh, np_files_only_gate). The window and the command line
    /// do not set it.
    static let hostMustBeClosed = "MGVF_HOST_MUST_BE_CLOSED"

    /// What a refusal with Steam found closed names as open: what is open now, and Steam, which
    /// the installer found open, where both have closed again since.
    private static func openSaid(_ open: [String]?) -> [String] {
        guard let open, !open.isEmpty else { return ["Steam"] }
        return open
    }

    /// What a game whose fix waits for Steam or NotProton's app (`open`) to close is told, and what
    /// is remembered of it under "wait:" + its key, apart from its own memory: the build and catalog
    /// it was looked at for, and when. Said once a Steam build and catalog, only for a fix the pass
    /// would install (`promised`) and a game that changed (`changed`). adoptFound's, and since the
    /// review of 2026-12-14 the kept games' loop's too, which until then asked a waiting game's
    /// --status, and ran its installer, at every pass while Steam stayed open.
    private static func waitTold(_ key: String, game: String, build: String, version: Int, changed: Bool,
                                 promised: Bool, open: [String], state: inout AgentState, now: Date) -> AgentEvent? {
        let waitKey = "wait:" + key
        var told = state.games[waitKey] ?? GameMemory()
        let fresh = told.build != build || told.catalog != version
        let sayIt = promised && changed && (fresh || told.state != "said")
        told.build = build
        told.catalog = version
        told.checked = now
        if sayIt { told.state = "said" } else if fresh { told.state = "quiet" }
        state.games[waitKey] = told
        guard sayIt else { return nil }
        let what = open.joined(separator: " and ") + (open.count == 1 ? " is" : " are")
        return AgentEvent(date: now, game: game, message: "Its fix goes in by itself once \(what) closed.", failed: false)
    }

    /// Whether a game is to be looked at while Steam or NotProton's app is open: one never told it
    /// waits, or told for another build or catalog, with `everything`, or after `recheck`.
    private static func waitDue(_ key: String, build: String, version: Int, everything: Bool,
                                state: AgentState, now: Date) -> Bool {
        guard let told = state.games["wait:" + key] else { return true }
        return told.build != build || told.catalog != version || everything || now.timeIntervalSince(told.checked) > recheck
    }

    static func willInstall(_ look: Fixer.Look) -> Bool {
        let word = look.state
        let besideIt = word == .installed && look.way == "folder"
        if (word == .installed && !besideIt) || word == .notNeeded || word == .noRecipe { return false }
        return !(word == .blocked || word == .noCarrier || word == .unknown || !look.rowCan)
    }

    /// A game whose fix the Game fixes entry installs and keeps: a NotProton game (not CrossOver's)
    /// whose fix NotProton's Game fix row can load, and not one installed from the window only.
    static func adoptable(_ hit: Hit) -> Bool {
        !hit.crossOver && hit.game.byHand == nil && hit.game.hasRowWay
    }

    /// What the Game fixes entry is, on a Mac from before AutoSettings.gameFixes: read once from the
    /// entry itself (its state runs a script, which is not something to do at every pass) and
    /// recorded, before noteGames and adoptFound go by it. No game is recorded as declined: an
    /// earlier MacGameFix lost the Keep of NotProton games when their fixes moved to the plugins,
    /// and those are taken up again (the user, 2026-12-08: "se perdió, que el agente los adopte").
    /// Returns the settings as saved, or those given when nothing was recorded.
    private static func seedGameFixes(_ games: [Game], settings: AutoSettings, state: AgentState) -> AutoSettings {
        guard settings.gameFixes == nil, FileManager.default.fileExists(atPath: Engine.notproton.path) else { return settings }
        let ahead = GameFixesAhead.state()
        var fresh = AutoSettings.load()
        guard fresh.gameFixes == nil else { return fresh }
        fresh.gameFixes = ahead == .inPlace || ahead == .behind
        fresh.save()
        settingsSaved()
        return fresh
    }

    /// An open window reads what the agent saved from the file (Model.reloadKept), so that its next
    /// save keeps it. Not from the tests, whose home is not the user's.
    private static func settingsSaved() {
        guard ProcessInfo.processInfo.environment["MACGAMEFIX_HOME"] == nil else { return }
        DistributedNotificationCenter.default().postNotificationName(Model.settingsNotification, object: nil,
                                                                     deliverImmediately: true)
    }

    /// The NotProton games Steam installed after the Game fixes entry, which installs and keeps
    /// every NotProton game's fix (the user, 2026-12-08), each taken up once: its fix installed by
    /// NotProton's Game fix row and the game marked Keep, so that the loop after this one puts it
    /// back after Steam updates it. It is how a fix that cannot be laid down before its game
    /// (game-fixes-ahead.txt) reaches it: Marvel's Spider-Man 2 rebuilds its shaders from the
    /// game's own executable, and Forza Horizon 6 needs its prefix, which exists only after a
    /// first start. A game whose fix was laid down ahead is marked Keep with nothing run. Only
    /// while the entry is installed, the game closed and Steam done writing it, and with Steam and
    /// NotProton closed (an install switches the row on in the game's launch options), unless the
    /// game's switches are in its launch options already (written ahead, RowsByGame): then its
    /// files alone go in with them open (2026-12-14). Never a game whose Keep the user turned off
    /// (AutoSettings.keepDeclined), and nothing with Settings › Steam off. A game is looked at again when
    /// Steam's build or the catalog changes, or after `recheck`; what stops it is said once a
    /// build, and a failure once a build and catalog. The settings are read again before each game
    /// and just before they are saved, and only the games taken up are added, so neither the
    /// window's save nor Engine.keep's is undone, and an entry removed meanwhile stops it. Returns
    /// the settings saved, nil when nothing was taken up.
    private static func adoptFound(_ games: [Game], catalog dir: URL, version: Int, settings: AutoSettings,
                                   everything: Bool, state: inout AgentState, now: Date) async
        -> (settings: AutoSettings?, events: [AgentEvent]) {
        // A fix installed this way switches its rows on in the game's launch options, which MacGameFix
        // does by itself only with Settings › Steam on (RowsByGame.switchesOn; the user, 2026-12-20).
        // Off, a game's fix goes in when the person installs it, and a kept game's is kept.
        guard settings.gameFixes == true, RowsByGame.switchesOn,
              FileManager.default.fileExists(atPath: Engine.notproton.path) else { return (nil, []) }
        let kept = Set(settings.kept.map(\.key)), declined = Set(settings.keepDeclined)
        var waiting: [(hit: Hit, steam: SteamApp, prefixes: [String], changed: Bool)] = []
        for hit in Libraries.find(games, extra: Libraries.extraFolders, crossOver: Set(settings.crossOverGames)).hits
        where adoptable(hit) && !kept.contains(hit.key) && !declined.contains(hit.key) {
            guard let steam = SteamApp.of(folder: hit.folder), steam.settled else { continue }
            // The prefix NotProton keeps for the game: none before its first start, and the game
            // waits for it (Forza Horizon 6).
            let prefixes = hit.game.needsPrefix
                ? Array(hit.prefixes.filter { $0.kind == .steamPlay }.prefix(1)).map(\.path.path) : []
            if hit.game.needsPrefix && prefixes.isEmpty { continue }
            let memory = state.games["adopt:" + hit.key] ?? GameMemory()
            let changed = memory.build != steam.buildid || memory.catalog != version
            guard changed || everything || now.timeIntervalSince(memory.checked) > recheck else { continue }
            waiting.append((hit, steam, prefixes, changed))
        }
        // The plugin install rule (the user, 2026-11-28): nothing went into NotProton's folder or
        // Steam's launch options while either was open. Narrowed on 2026-12-14 (the user's "option
        // 1"): writing the launch options still needs Steam closed, since Steam writes them back
        // when it quits, but a fix's files go in with Steam and NotProton's app open once the
        // game's switches are there, which RowsByGame writes ahead, with Steam closed, for the
        // games MacGameFix knows will use them. So while either is open each waiting game's
        // installer is asked --status first, which changes nothing: one whose switches it reads as
        // on goes in now, its files only (MGVF_FILES_ONLY), the way it goes in with both closed.
        // Any other waits, looked at again at the next pass with both closed. Steam is open most of
        // the time, so a game whose fix that pass would install is named once for each Steam build
        // and catalog, with what to close (the user, 2026-12-14: Marvel's Spider-Man 2 waited all
        // night for Steam with nothing said); a game that pass keeps with nothing run (laid down
        // ahead, not needed, waiting for a recipe) or refuses is not promised anything. What was
        // looked at and said is remembered under "wait:", apart from the game's "adopt:" memory,
        // whose once-a-build refusals and failures go by its own state: a game is asked again for a
        // new build or catalog, with `everything`, or after `recheck`.
        guard !waiting.isEmpty else { return (nil, []) }
        var open = NotProtonHost.open()
        var events: [AgentEvent] = []
        /// What a game that waits is told, once a build and catalog, where it is to be told at all.
        func waits(_ hit: Hit, _ steam: SteamApp, changed: Bool, promised: Bool) {
            if let said = waitTold(hit.key, game: hit.game.name, build: steam.buildid, version: version, changed: changed,
                                   promised: promised, open: open, state: &state, now: now) { events.append(said) }
        }
        var go = waiting
        if !open.isEmpty {
            go = []
            for one in waiting {
                guard waitDue(one.hit.key, build: one.steam.buildid, version: version, everything: everything,
                              state: state, now: now) else { continue }
                // A game running now is not asked: with Steam open it may run for hours, and its
                // --status was asked at every pass (the review of 2026-12-14). Asked once it is closed.
                if isRunning(one.hit.game) { continue }
                let look = await Fixer.look(one.hit.game, folder: one.hit.folder, prefix: one.prefixes.first, catalog: dir)
                // Its "wait:" memory is left for the install below: a game running now is asked again.
                if willInstall(look) && look.switchesOn == true { go.append(one); continue }
                waits(one.hit, one.steam, changed: one.changed, promised: willInstall(look))
            }
            guard !go.isEmpty else { return (nil, events) }
        }
        // Found closed, each install is told so (hostMustBeClosed): Steam opened since refuses it
        // with 75, nothing written, and the game waits as one whose switches are off.
        let filesOnly = !open.isEmpty
        let env = filesOnly ? ["MGVF_FILES_ONLY": "1"] : [hostMustBeClosed: "1"]
        struct Taken { let game: Game; let kept: KeptGame; let key: String; let build: String; let after: FixState; let ran: Bool }
        var adopted: [Taken] = []
        for (hit, steam, prefixes, changed) in go {
            let game = hit.game, build = steam.buildid
            if isRunning(game) { continue } // Looked at again once it is closed.
            // Read again before each game: while the games before it went in, the window may have
            // removed the entry, which stops this, or the user turned this game's Keep off or on.
            let current = AutoSettings.load()
            guard current.gameFixes == true else { break }
            // Moved to CrossOver meanwhile (Model.setPlaysInCrossOver): no longer one of Game fixes'.
            if current.keepDeclined.contains(hit.key) || current.kept.contains(where: { $0.key == hit.key })
                || current.crossOverGames.contains(hit.key) { continue }
            let memoryKey = "adopt:" + hit.key
            var memory = state.games[memoryKey] ?? GameMemory()
            let look = await Fixer.look(game, folder: hit.folder, prefix: prefixes.first, catalog: dir)
            let word = look.state
            var take = false, ran = false, after = word
            var event: AgentEvent?
            // Beside the game, where an earlier MacGameFix put it while the game counted as CrossOver's:
            // under NotProton it goes into the plugins alone (the user, 2026-12-08), so it is installed
            // again by the row, which takes it out of the game's folder first. Where the row cannot
            // load it, the game is not taken up: kept, it would stay beside the game, which decision 4
            // rules out; its fix is left where it is, and the reason said, as for an absent one.
            let besideIt = word == .installed && look.way == "folder"
            if (word == .installed && !besideIt) || word == .notNeeded || word == .noRecipe {
                // In place already (laid down ahead), not needed where the game runs, or waiting for
                // a recipe for this build: kept, and the loop after this one says what there is to say.
                take = true
            } else if word == .blocked || word == .noCarrier || word == .unknown || !look.rowCan {
                // Not a failure of the fix: the installer's reason, once a build.
                let why = word == .noCarrier
                    ? look.note ?? (look.error.isEmpty
                        ? "The installer found nothing in the game folder for the fix to ride on."
                        : "The installer stopped before it could check the fix.")
                    : word == .blocked || word == .unknown
                    ? look.note ?? "The installer cannot install the fix here."
                    : "NotProton's plugins cannot load this fix here" + (look.rowWhy.map { ": " + $0 } ?? "") + "."
                        + (besideIt ? " The fix beside the game stays there, and MacGameFix does not keep it." : "")
                if memory.state != "blocked" || memory.build != build {
                    event = AgentEvent(date: now, game: game.name, message: why, failed: false)
                }
                memory.state = "blocked"
            } else {
                // Absent, half, an older build or broken: installed by the row, the one way under
                // NotProton (Model.way). With Steam or NotProton open, its files only: an installer
                // that finds a switch missing after all refuses with 75, having changed nothing,
                // and the game waits as one whose switches are off.
                let out = Collected()
                let code = await Fixer.run(game, folder: hit.folder, prefixes: prefixes, catalog: dir, [], way: "plugin",
                                           env: env, unlessRunning: filesOnly) {
                    out.add($0)
                }
                // Started while this waited for another install (Fixer.run): nothing was run, and it
                // is looked at again once it is closed, as a game found running above.
                if code == Fixer.gameRunning { continue }
                if code == filesOnlyRefused {
                    // Refused with Steam found closed: Steam opened meanwhile, and is named.
                    if !filesOnly { open = openSaid(NotProtonHost.open()) }
                    waits(hit, steam, changed: changed, promised: true)
                    // The games after it are not run this pass: they would go as if Steam were
                    // closed, and one whose installer lays more than files (Forza Horizon 5 and 6,
                    // Phantom Blade Zero) and finds its switches there would go in whole with
                    // Steam open (the review of 2026-12-14). They are looked at again at the next
                    // pass, by the --status way above while Steam stays open.
                    if !filesOnly { break }
                    continue
                }
                after = await Fixer.status(game, folder: hit.folder, prefixes: prefixes, catalog: dir)
                if code == 0 && (after == .installed || after == .notNeeded) {
                    take = true
                    ran = true
                } else {
                    if changed || memory.state != "failed" {
                        event = failure(game, now,
                                        code != 0 ? "The installer failed (status \(code))." : "The fix did not take.",
                                        output: out.all, catalog: version)
                    }
                    memory.state = "failed"
                }
            }
            if take {
                adopted.append(Taken(game: game, kept: KeptGame(name: game.name, folder: hit.folder.path, prefixes: prefixes),
                                     key: hit.key, build: build, after: after, ran: ran))
            } else {
                memory.build = build
                memory.catalog = version
                memory.checked = now
                state.games[memoryKey] = memory
            }
            if let event { events.append(event) }
        }
        guard !adopted.isEmpty else { return (nil, events) }
        // Read again: the window, or Engine.keep earlier in this pass, may have saved meanwhile.
        var fresh = AutoSettings.load()
        let on = fresh.gameFixes == true
        var added = false, taken = false
        for one in adopted {
            // A game moved to CrossOver while its fix went in is not kept: its NotProton plugin stays
            // until Install Selected in the CrossOver tab puts the fix beside the game, which takes it out.
            if on && !fresh.keepDeclined.contains(one.key) && !fresh.crossOverGames.contains(one.key) {
                if !fresh.kept.contains(where: { $0.key == one.key }) {
                    fresh.kept.append(one.kept)
                    added = true
                }
                taken = true
                state.games["adopt:" + one.key] = nil
                state.games["wait:" + one.key] = nil
                // What the loop after this one would find, so that it does not ask again in this pass.
                // A game waiting for a recipe is left to it: it says so, once a build.
                if one.after == .installed || one.after == .notNeeded {
                    var keptMemory = GameMemory()
                    keptMemory.build = one.build
                    keptMemory.catalog = version
                    keptMemory.notproton = NotProtonVersion.build() // as the loop after this one reads it
                    keptMemory.checked = now
                    keptMemory.state = one.after == .installed ? "installed" : "notneeded"
                    state.games[one.key] = keptMemory
                }
                if one.ran {
                    events.append(AgentEvent(date: now, game: one.game.name,
                                             message: "The fix is installed by NotProton's Game fix row; MacGameFix keeps it "
                                                 + "after updates.", failed: false))
                }
            } else if one.ran && (!on || fresh.keepDeclined.contains(one.key)) {
                // The entry was removed while this fix went in, and the window took out the fixes of
                // the games it had found: this one goes out too, as the removal takes them out.
                // Likewise a game whose Keep the person switched off while this fix went in: the
                // window found nothing to take out then (Model.setKeepSwitch), and from 2.1.1 off
                // means the game is left out (the review of 2026-12-14).
                _ = await Fixer.run(one.game, folder: URL(fileURLWithPath: one.kept.folder), prefixes: one.kept.prefixes,
                                    catalog: dir, ["--restore"]) { _ in }
            }
            // A game moved to CrossOver meanwhile is not kept, and its fix stays: Install in the
            // CrossOver tab takes it out. So does a fix that was in place already (nothing ran).
        }
        if added {
            fresh.save()
            settingsSaved()
        }
        return (taken ? fresh : nil, events)
    }

    /// One look at every marked game, and at the releases when it is time.
    /// `everything` looks at each marked game even when nothing changed it, and
    /// `updateNow` asks the releases at once; the menu's two commands.
    /// Returns what it did, for the log and the tests.
    static func pass(now: Date = Date(), notify: Bool, everything: Bool = false,
                     updateNow: Bool = false, modulesNow: Bool = false, appNow: Bool = false) async -> [AgentEvent] {
        let settings = AutoSettings.load()
        var state = AgentState.load()
        var events: [AgentEvent] = []

        let every = settings.updateEvery
        await updateCatalog(.fixes, now: now, force: updateNow, on: settings.updates, ask: settings.askFirst,
                            every: every, state: &state, events: &events)
        await updateCatalog(.modules, now: now, force: modulesNow, on: settings.modulesUpdates,
                            ask: settings.modulesAskFirst, every: every, state: &state, events: &events)
        // The NotProton plugins' catalog follows the fixes' setting: the pass further down puts
        // what it brings into NotProton.
        await updateCatalog(.plugins, now: now, force: updateNow, on: settings.updates, ask: settings.askFirst,
                            every: every, state: &state, events: &events)
        await lookForApp(now: now, force: appNow, on: settings.appUpdates, every: every, state: &state, events: &events)
        var kept = settings
        events += await Engine.keep(&kept, state: &state, now: now)
        if kept.modulesKept != settings.modulesKept || kept.rosettaKept != settings.rosettaKept
            || kept.modulesDeclined != settings.modulesDeclined || kept.rosettaDeclined != settings.rosettaDeclined {
            // Onto the file as it is now, not the copy read at the start of the pass: the window may
            // have saved since (a game kept, the Game fixes entry removed), and that stays.
            var fresh = AutoSettings.load()
            fresh.modulesKept = kept.modulesKept
            fresh.rosettaKept = kept.rosettaKept
            fresh.modulesDeclined = kept.modulesDeclined
            fresh.rosettaDeclined = kept.rosettaDeclined
            fresh.save()
        }
        // What the Game Mode switch of an earlier version left (GameMode.swift): taken away, once.
        if GameMode.remove() { print("Game Mode for CrossOver's games is no longer part of MacGameFix: its links and helper apps were taken away") }
        // A game that was closed since the last look: its four cache files are made the same.
        if settings.shaderCache { ShaderCache.keepAll().forEach { print($0) } }
        // NotProton's rows for every game, made for this Mac (GeneralRows.swift), and the fans row.
        NotProtonRow.keepAll().forEach { print($0) }
        // NotProton rows the catalog and Game Feel want for a game, switched on once while Steam is closed.
        RowsByGame.pass().forEach { print($0) }
        if let line = Fans.keepNotProtonRow() { print(line) }
        // What the Wine modules saw each game do, kept before a restart empties /tmp.
        if PadStore.exists {
            // Which game each exe is, for the modules in a CrossOver bottle.
            PadExes.keep()
            var pad = PadStore.load()
            let installed = SteamGames.installed()
            if pad.absorbLog(names: { Dictionary(installed.map { ($0.appid, $0.name) },
                                                 uniquingKeysWith: { a, _ in a }) }) { pad.save() }
            // What the store says of a newly installed game decides its XInput by default.
            if await pad.learnStore(installed) {
                pad.save()
                pad.writeConfig(presets: PadPresets.load())
            }
        }

        let (catalogDir, manifest) = Catalog.active()
        let games = Catalog.games(in: catalogDir)
        let seeded = seedGameFixes(games, settings: settings, state: state)
        events += await noteGames(games, catalog: catalogDir, version: manifest?.version ?? 0, settings: seeded,
                                  state: &state, now: now)
        let adopted = await adoptFound(games, catalog: catalogDir, version: manifest?.version ?? 0, settings: seeded,
                                       everything: everything, state: &state, now: now)
        events += adopted.events
        // With the games just taken up, whose memory adoptFound wrote: a game installed there is
        // not asked again here. Where each game is played, as the window lists it (Libraries.Placement).
        let keptNow = adopted.settings ?? seeded
        let placement = Libraries.Placement(chosen: Set(keptNow.crossOverGames))
        // Read once a pass: a game is looked at again when another NotProton came in.
        let notproton = NotProtonVersion.build()
        // Which of Steam and NotProton's app are open: asked once a pass, and only when a fix is to go in
        // or a game waits for them.
        var hosts: [String]?
        for kept in keptNow.kept {
            guard let game = games.first(where: { $0.name == kept.name }) else { continue }
            // Installed from the window only: it works for minutes (Game.byHand).
            guard game.byHand == nil else { continue }
            let folder = URL(fileURLWithPath: kept.folder)
            guard game.isRooted(at: folder) else { continue }
            var memory = state.games[kept.key] ?? GameMemory()
            let steam = SteamApp.of(folder: folder)
            if let steam, !steam.settled { continue } // Steam is still writing the game.
            let build = steam?.buildid ?? ""
            let catalog = manifest?.version ?? 0
            // Kept again in the window since the last look (KeptGame.since): looked at as a change is.
            let changed = memory.build != build || memory.catalog != catalog || memory.notproton != notproton
                || kept.since.map { memory.checked < $0 } == true
            guard changed || everything || now.timeIntervalSince(memory.checked) > recheck else { continue }
            if isRunning(game) { continue } // Looked at again once it is closed.
            // Told it waits for Steam or NotProton to close (below): not asked again while they stay
            // open, until another build or catalog, `everything` or `recheck` (waitDue).
            if state.games["wait:" + kept.key] != nil {
                if hosts == nil { hosts = NotProtonHost.open() }
                if hosts?.isEmpty == false
                    && !waitDue(kept.key, build: build, version: catalog, everything: everything, state: state, now: now) { continue }
            }

            // A NotProton game's fix goes in by NotProton's Game fix row alone (the user, 2026-12-08;
            // Model.way). An install that names no way keeps the way in place, and with nothing in
            // place that is the game's folder (game-fix-row.sh), so the row's way is named. A
            // prefix fix with that way is asked whole for its one prefix, as the window asks it
            // (Model.probe): the way it is in and whether the row can be used there.
            // A game played in CrossOver gets its fix beside the game, and only a fix that goes
            // there (the user, 2026-12-08): any other is NotProton's alone, said once a build and
            // never run (Hit.onlyNotProton).
            let inCrossOver = placement.of(folder, game).crossOver
            let onlyNotProton = inCrossOver && !game.besideTheGame
            let rowWay = game.hasRowWay && !inCrossOver
            let whole = !game.needsPrefix || (rowWay && kept.prefixes.count == 1)
            // Asked for several prefixes, only the word and the installer's error count: no way, no row.
            let look = onlyNotProton ? Fixer.Look(state: .unknown) : whole
                ? await Fixer.look(game, folder: folder, prefix: game.needsPrefix ? kept.prefixes.first : nil, catalog: catalogDir)
                : Fixer.Look.wordAndError(await Fixer.look(game, folder: folder, prefixes: kept.prefixes, catalog: catalogDir))
            var word = look.state
            // The way each kept game's fix goes in: NotProton's row for a NotProton game where it
            // can load it, the game's folder for a game played in CrossOver. A fix in place the
            // other way is installed again, which moves it: a fix beside a NotProton game would load
            // beside the plugin, and the plugin is never loaded in a bottle.
            let wanted: String? = rowWay ? (look.rowCan ? "plugin" : nil) : game.hasRowWay ? "folder" : nil
            let moves = word == .installed && whole && wanted != nil && look.way != nil && look.way != wanted
            if moves { word = .outdated }
            // Where the row cannot load a fix that is not in, nothing is put beside the game
            // instead (Hit.blocker): the reason is said, as for a fix that is refused.
            let noRow = rowWay && whole && !look.rowCan && word == .absent
            // A fix for a macOS game's app that its installer will not install
            // here: an executable changed outside MacGameFix, patched or not, or
            // a Mac the fix is not for. Running it would only fail again.
            let refused = word == .blocked || (word == .half && game.inApp) || noRow || onlyNotProton
            var event: AgentEvent?
            if word == .installed {
                if memory.state != "installed" && !memory.state.isEmpty {
                    event = AgentEvent(date: now, game: game.name, message: "The fix is in place.", failed: false)
                }
            } else if word == .noCarrier {
                // Where the installer stopped on an error (FH6's prefix naming a runner NotProton had
                // replaced, 2026-12-12), that is said, and its lines go in the report: they are for
                // whoever reads it, not for the person (variables, paths).
                event = failure(game, now,
                                look.note ?? (look.error.isEmpty
                                    ? "The installer found nothing in the game folder for the fix to ride on."
                                    : "The installer stopped before it could check the fix; the report has its reason."),
                                output: look.error, catalog: catalog)
            } else if refused {
                // Not a failure of the fix, and nothing to report: the user is
                // told the installer's reason once a build, and the window
                // shows it beside the game.
                if memory.state != "blocked" || memory.build != build {
                    event = AgentEvent(date: now, game: game.name,
                                       message: onlyNotProton
                                           ? "Its fix works only with NotProton, and the game is played in CrossOver: nothing was installed."
                                           : noRow
                                           ? "NotProton's plugins cannot load this fix here" + (look.rowWhy.map { ": " + $0 } ?? "") + "."
                                           : look.note ?? "The installer cannot install the fix here.", failed: false)
                }
            } else if word == .notNeeded {
                // The installer says the game needs no fix where it runs now (a codec-only fix
                // where the Video codecs row plays its videos): said once a build.
                if memory.state != "notneeded" || memory.build != build {
                    event = AgentEvent(date: now, game: game.name,
                                       message: look.note ?? "The fix is not needed where the game runs now.", failed: false)
                }
            } else if word == .noRecipe {
                // A fix made for each build of the game, and none for this one
                // in the catalog yet: nothing to run and nothing to report, said
                // once a build. A newer catalog makes `changed` true, and the
                // look after it installs.
                if memory.state != "norecipe" || memory.build != build {
                    event = AgentEvent(date: now, game: game.name,
                                       message: "No recipe for this build yet; MacGameFix puts it back when one arrives.",
                                       failed: false)
                }
            } else {
                // A fix that goes into NotProton's plugins folder or Steam's launch options waits until
                // Steam and NotProton's app are closed, as adoptFound's do (the plugin install rule).
                // Installed with Steam open over an earlier install, Phantom Blade Zero's fix put its
                // files in and left the row new to it switched off, and read half (test-installers.sh,
                // 2026-12-11); this loop then reported a failure and did not look again for six hours.
                // Its memory is left as it was, so the next pass with both closed installs it. Since
                // 2026-12-14 a fix by the row whose switches its --status reads as on goes in with
                // them open, its files only, as adoptFound's do: so Steam's update of a kept game
                // gets its fix back at once. Refused after all (75: a switch missing), it waits.
                // Only asked of the game's one prefix, so that the row's way is named: an install that
                // names none could go beside the game. A game that waits is told so once a build and
                // catalog, and is not asked again while they stay open (waitTold, 2026-12-14). It is
                // promised to go in by itself only where the pass with both closed would put it in by
                // the row, as adoptFound promises (willInstall): not where the row cannot load it (a
                // tool the Game fix row is not offered on), which was promised until the review of
                // 2026-12-14. A fix with rows that does not go in by the Game fix row is.
                // Found closed, the install is told so (MGVF_HOST_MUST_BE_CLOSED): Steam opened since
                // refuses it with 75 before anything is written, and the game waits, rather than have
                // its files go in with the rows off (notproton-plugins.sh, np_files_only_gate).
                var filesOnly = false, hostClosed = false
                if !inCrossOver && (game.hasRows || wanted == "plugin") {
                    if hosts == nil { hosts = NotProtonHost.open() }
                    if let open = hosts, !open.isEmpty {
                        guard wanted == "plugin" && whole && look.switchesOn == true else {
                            if let said = waitTold(kept.key, game: game.name, build: build, version: catalog, changed: changed,
                                                   promised: !rowWay || wanted == "plugin", open: open,
                                                   state: &state, now: now) { events.append(said) }
                            continue
                        }
                        filesOnly = true
                    } else {
                        hostClosed = true
                    }
                }
                // Kept still, now: the window's Remove Fix… turns Keep off and takes the fix out
                // while this pass runs from the settings it read at its start, and would put it back.
                let current = AutoSettings.load()
                guard current.kept.contains(where: { $0.key == kept.key }), !current.keepDeclined.contains(kept.key)
                else { continue }
                let out = Collected()
                let code = await Fixer.run(game, folder: folder, prefixes: kept.prefixes, catalog: catalogDir, [],
                                           way: whole ? wanted : nil,
                                           env: filesOnly ? ["MGVF_FILES_ONLY": "1"] : hostClosed ? [hostMustBeClosed: "1"] : [:],
                                           unlessRunning: filesOnly) {
                    out.add($0)
                }
                // Started while this waited for another install: nothing was run (Fixer.run).
                if code == Fixer.gameRunning { continue }
                if (filesOnly || hostClosed) && code == filesOnlyRefused {
                    // Refused with Steam found closed: it opened meanwhile, and the games after this
                    // one in the pass go by that.
                    if hostClosed { hosts = NotProtonHost.open() }
                    if let said = waitTold(kept.key, game: game.name, build: build, version: catalog, changed: changed,
                                           promised: true, open: openSaid(hosts), state: &state, now: now) { events.append(said) }
                    continue
                }
                let after = await Fixer.status(game, folder: folder, prefixes: kept.prefixes, catalog: catalogDir)
                if code == 0 && (after == .installed || after == .notNeeded) {
                    let message = after == .notNeeded
                        ? "The fix is not needed where the game runs now and was taken out."
                        : moves
                        ? (wanted == "plugin" ? "The fix moved from beside the game into NotProton's plugins."
                                              : "The fix moved from NotProton's plugins to beside the game, for CrossOver.")
                        : word == .outdated
                        ? "The fix is updated to the newer build."
                        : memory.state == "norecipe"
                            ? "A recipe for this build arrived; the fix is in place."
                            : changed && !memory.build.isEmpty && memory.build != build
                                ? "Steam changed the game; the fix is back in place."
                                : "The fix was missing and is back in place."
                    event = AgentEvent(date: now, game: game.name, message: message, failed: false)
                } else {
                    event = failure(game, now,
                                    code != 0 ? "The installer failed (status \(code))." : "The fix did not take.",
                                    output: out.all, catalog: catalog)
                }
                memory.state = after == .installed ? "installed" : after == .notNeeded ? "notneeded" : "failed"
            }
            if word == .installed { memory.state = "installed" }
            if word == .noCarrier { memory.state = "failed" }
            if word == .noRecipe { memory.state = "norecipe" }
            if word == .notNeeded { memory.state = "notneeded" }
            if refused { memory.state = "blocked" }
            memory.build = build
            memory.catalog = catalog
            memory.notproton = notproton
            memory.checked = now
            state.games[kept.key] = memory
            // Looked at with Steam and NotProton closed, or put in with them open: it waits no more.
            state.games["wait:" + kept.key] = nil
            if let event { events.append(event) }
        }
        events += await byHandPass(games, catalog: catalogDir, version: manifest?.version ?? 0, everything: everything,
                                   state: &state, now: now)
        for e in events { state.record(e) }
        state.save()
        // An open window reads the events and asks again the rows of the games they name
        // (Model.refreshEventsAndRows): a fix the agent put in shows there without a Scan.
        if !events.isEmpty { settingsSaved() }
        if notify { for e in events { Notifier.post(e) } }
        return events
    }

    /// Whether a fix installed from the window only, in the state the agent last saw it in, needs the
    /// person: one to do again (Ori's shaders after macOS changed, FC 27 after a game update) or an
    /// older build of it. The menu says "Needs you: <game>…" for it (KeptLine.byHand).
    static func byHandNeedsYou(_ state: String) -> Bool { state == "broken" || state == "outdated" }

    /// The fixes installed from the window only that went in (AutoSettings.byHandInstalled), which
    /// the agent never installs: each one's installer is asked --status alone, with
    /// MGVF_STATUS_ONLY=1, when Steam's build of the game, macOS or the catalog changed, at each
    /// `recheck` (NotProton's runner or D3DMetal may have changed), and at every pass while it needs
    /// the person, so that the menu's "Needs you" goes once it is done again. When one goes from in
    /// place to needing installing again, that is said once, with the installer's reason (the user,
    /// 2026-12-09): the notification's title is the game. Its memory is "hand:" + the game's key; a
    /// fix no longer recorded (removed from the window) is forgotten. While an installer holds the
    /// lock (the window compiling Ori's shaders), nothing is asked: the next pass does it.
    private static func byHandPass(_ games: [Game], catalog dir: URL, version: Int, everything: Bool,
                                   state: inout AgentState, now: Date) async -> [AgentEvent] {
        let recorded = AutoSettings.load().byHandInstalled
        let keys = Set(recorded.map { "hand:" + $0.key })
        for key in state.games.keys where key.hasPrefix("hand:") && !keys.contains(key) { state.games[key] = nil }
        guard !recorded.isEmpty, !InstallLock.held() else { return [] }
        let macOS = ProcessInfo.processInfo.operatingSystemVersionString
        var events: [AgentEvent] = []
        for kept in recorded {
            let key = "hand:" + kept.key
            // A fix the catalog no longer has, or a folder that is there without the game (Steam
            // uninstalled it): nothing is left to say of it, and its memory goes. A folder that is
            // not there at all may be on a disk that is away: kept, and the menu leaves it out
            // meanwhile (KeptLine.byHand).
            guard let game = games.first(where: { $0.name == kept.name && $0.byHand != nil }) else {
                if !games.isEmpty { state.games[key] = nil }
                continue
            }
            let folder = URL(fileURLWithPath: kept.folder)
            guard game.isRooted(at: folder) else {
                if FileManager.default.fileExists(atPath: kept.folder) { state.games[key] = nil }
                continue
            }
            let steam = SteamApp.of(folder: folder)
            if let steam, !steam.settled { continue } // Steam is still writing the game.
            var memory = state.games[key] ?? GameMemory()
            // Recorded after an install that worked: in place until an installer says otherwise.
            let was = memory.state.isEmpty ? "installed" : memory.state
            let build = (steam?.buildid ?? "") + " | " + macOS
            let changed = memory.build != build || memory.catalog != version
            guard changed || everything || byHandNeedsYou(was) || now.timeIntervalSince(memory.checked) > recheck else { continue }
            let look = await Fixer.statusRun(game, folder: folder, prefix: game.needsPrefix ? kept.prefixes.first : nil,
                                             catalog: dir, env: ["MGVF_STATUS_ONLY": "1"]).look
            let word: String
            switch look.state {
            case .installed: word = "installed"
            case .broken: word = "broken"
            case .outdated: word = "outdated"
            case .half: word = "half"
            case .absent: word = "absent"
            case .blocked: word = "blocked"
            case .noRecipe: word = "norecipe"
            case .notNeeded: word = "notneeded"
            // No answer (the installer failed to run): nothing new is known.
            case .noCarrier, .unknown: word = was
            }
            if byHandNeedsYou(word) && !byHandNeedsYou(was) {
                events.append(AgentEvent(date: now, game: game.name, message: GameRowWords.needsAgain(look.note), failed: false))
            }
            memory.state = word
            memory.build = build
            memory.catalog = version
            memory.checked = now
            state.games[key] = memory
        }
        return events
    }

    static func failure(_ game: Game, _ now: Date, _ problem: String, output: [String], catalog: Int) -> AgentEvent {
        AgentEvent(date: now, game: game.name, message: problem, failed: true,
                   report: Report.url(game: game.name, problem: problem, output: output, catalog: catalog).absoluteString)
    }

    /// The LaunchAgent's process: a menu bar item, and a pass every two
    /// minutes, for as long as it runs. Quitting it from the menu ends it until
    /// the next login, or until the window opens again.
    @MainActor
    static func runForever() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = MenuBarAgent()
        app.delegate = delegate
        app.run()
        exit(0)
    }
}

// MARK: - Signed catalogs

enum Updater {
    /// The key catalogs are signed with (Ed25519). Its private half stays with
    /// whoever publishes the releases; build-app.sh signs with it.
    static let publicKey = "Sbhi1/RDnZXimFuFHqskaAkEABp+Uuigo/uIscg19SU="
    static var releases: URL {
        let tag = Bundle.main.object(forInfoDictionaryKey: "MacGameFixPrereleaseTag") as? String ?? ""
        let suffix = tag.isEmpty ? "latest" : "tags/" + tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        return URL(string: "https://api.github.com/repos/MathiasKowoll/MacGameFix/releases/" + suffix)!
    }

    enum Failure: LocalizedError {
        case missing(String), signature, hash(String), unsafe(String), app(String)
        var errorDescription: String? {
            switch self {
            case .missing(let s): return "the release has no \(s)"
            case .signature: return "catalog.json is not signed with MacGameFix's key"
            case .hash(let s): return "\(s) does not match the signed catalog"
            case .unsafe(let s): return "the catalog names a file it may not: \(s)"
            case .app(let v): return "the new fixes need MacGameFix \(v) or later"
            }
        }
    }

    /// Where the agent looks, and the key it trusts: the latest release and
    /// Updater.publicKey, unless the tests name a folder and a test key.
    static var source: URL? {
        ProcessInfo.processInfo.environment["MACGAMEFIX_CATALOG_SOURCE"].map { URL(fileURLWithPath: $0) }
    }
    static var key: String { ProcessInfo.processInfo.environment["MACGAMEFIX_CATALOG_PUBKEY"] ?? publicKey }

    /// The release's manifest of one kind, its signature checked, and where its zip is.
    private static func signedManifest(_ kind: CatalogKind, _ source: URL?, key: String) async throws
        -> (manifest: CatalogManifest, data: Data, zip: URL) {
        let (manifestURL, signatureURL, zipURL) = try await assets(kind, source)
        let manifestData = try await fetch(manifestURL)
        let signature = try await fetch(signatureURL)
        guard let raw = Data(base64Encoded: key),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              publicKey.isValidSignature(Data(base64Encoded: String(decoding: signature, as: UTF8.self)
                  .trimmingCharacters(in: .whitespacesAndNewlines)) ?? signature, for: manifestData)
        else { throw Failure.signature }
        return (try JSONDecoder().decode(CatalogManifest.self, from: manifestData), manifestData, zipURL)
    }

    /// The version of a newer catalog this app can take and what it says it brings,
    /// its signature checked but nothing downloaded or installed; nil when the fixes
    /// are up to date.
    static func check(_ kind: CatalogKind = .fixes, from source: URL? = Updater.source,
                      publicKey key: String = Updater.key) async throws -> (version: Int, notes: String?)? {
        guard try await offers(kind, source) else { return nil }
        let (manifest, _, _) = try await signedManifest(kind, source, key: key)
        guard manifest.version > (Catalog.active(kind).manifest?.version ?? 0) else { return nil }
        guard !Catalog.versionLess(Catalog.appVersion, manifest.minimumApp) else {
            throw Failure.app(manifest.minimumApp)
        }
        return (manifest.version, manifest.notes)
    }

    /// Takes a newer catalog of one kind from the latest release, or from
    /// `source`: a folder holding catalog.json, catalog.json.sig and catalog.zip
    /// (modules.json and so on for the Wine modules), for the tests. Returns a
    /// line saying what happened.
    @discardableResult
    static func update(_ kind: CatalogKind = .fixes, from source: URL? = Updater.source,
                       publicKey key: String = Updater.key) async throws -> String {
        guard try await offers(kind, source) else {
            return "The \(kind.noun) are up to date (catalog \(Catalog.active(kind).manifest?.version ?? 0))."
        }
        let (manifest, manifestData, zipURL) = try await signedManifest(kind, source, key: key)
        let active = Catalog.active(kind).manifest?.version ?? 0
        guard manifest.version > active else { return "The \(kind.noun) are up to date (catalog \(active))." }
        guard !Catalog.versionLess(Catalog.appVersion, manifest.minimumApp) else {
            throw Failure.app(manifest.minimumApp)
        }
        let zip = try await fetch(zipURL)
        guard hex(SHA256.hash(data: zip)) == manifest.zipSHA256 else { throw Failure.hash("\(kind.stem).zip") }

        let fm = FileManager.default
        let store = kind.store
        try fm.createDirectory(at: store, withIntermediateDirectories: true)
        let staging = store.appendingPathComponent(".incoming-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let zipFile = staging.appendingPathComponent("catalog.zip")
        try zip.write(to: zipFile)
        let files = staging.appendingPathComponent("files")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipFile.path, files.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Failure.hash("\(kind.stem).zip") }

        // Exactly the files the signed catalog names, flat, each with its hash.
        let present = Set((try? fm.contentsOfDirectory(atPath: files.path)) ?? [])
        for name in present where manifest.files[name] == nil { throw Failure.unsafe(name) }
        for (name, sum) in manifest.files {
            guard !name.contains("/"), !name.hasPrefix("."), name != "\(kind.stem).json" else { throw Failure.unsafe(name) }
            guard let data = fm.contents(atPath: files.appendingPathComponent(name).path),
                  hex(SHA256.hash(data: data)) == sum else { throw Failure.hash(name) }
            if name.hasPrefix("install-") && name.hasSuffix(".sh") {
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: files.appendingPathComponent(name).path)
            }
        }
        try manifestData.write(to: files.appendingPathComponent("\(kind.stem).json"))

        // In place under its version, then the switch, in one rename.
        let target = store.appendingPathComponent(String(manifest.version))
        try? fm.removeItem(at: target)
        try fm.moveItem(at: files, to: target)
        let link = store.appendingPathComponent(".current-\(UUID().uuidString)")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: String(manifest.version))
        guard rename(link.path, store.appendingPathComponent("current").path) == 0 else {
            try? fm.removeItem(at: link)
            throw Failure.missing("a place to put the catalog")
        }
        // Keep the one before, for a look back; drop the rest.
        let versions = ((try? fm.contentsOfDirectory(atPath: store.path)) ?? [])
            .compactMap(Int.init).sorted(by: >)
        for old in versions.dropFirst(2) {
            try? fm.removeItem(at: store.appendingPathComponent(String(old)))
        }
        return "\(kind.news) installed: catalog \(manifest.version)."
    }

    /// Whether the release has a catalog of this kind at all. One from before the plugins'
    /// catalog has none, which is nothing newer and no failure; a release without the fixes'
    /// or the modules' is still one.
    private static func offers(_ kind: CatalogKind, _ source: URL?) async throws -> Bool {
        guard kind == .plugins else { return true }
        let name = "\(kind.stem).json"
        if let source { return FileManager.default.fileExists(atPath: source.appendingPathComponent(name).path) }
        return try await release().assets.contains { $0.name == name }
    }

    private static func assets(_ kind: CatalogKind, _ source: URL?) async throws -> (URL, URL, URL) {
        let stem = kind.stem
        if let source {
            return (source.appendingPathComponent("\(stem).json"), source.appendingPathComponent("\(stem).json.sig"),
                    source.appendingPathComponent("\(stem).zip"))
        }
        let release = try await release()
        func named(_ n: String) throws -> URL {
            guard let a = release.assets.first(where: { $0.name == n }) else { throw Failure.missing(n) }
            return a.browser_download_url
        }
        return (try named("\(stem).json"), try named("\(stem).json.sig"), try named("\(stem).zip"))
    }

    /// A release as GitHub's API gives it: what the catalogs and the app (AppUpdate.swift)
    /// read of it.
    struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String?
        let html_url: URL?
        /// The release's notes, in Markdown.
        let body: String?
        let assets: [Asset]
    }

    private static let asked = NSLock()
    private static var answers: [URL: (at: Date, release: Release)] = [:]

    /// What GitHub says of a release, asked once for everything one pass wants of it:
    /// the answer is kept for a minute. An address without an account gets 60 answers
    /// an hour, and one GitHub answers with "not modified" counts as any other
    /// (measured 2026-11-17: x-ratelimit-used went from 2 to 3 on a 304).
    static func release(at url: URL = releases) async throws -> Release {
        if let kept = asked.withLock({ answers[url] }), Date().timeIntervalSince(kept.at) < 60 { return kept.release }
        let release = try JSONDecoder().decode(Release.self, from: try await fetch(url))
        asked.withLock { answers[url] = (Date(), release) }
        return release
    }

    static func fetch(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        var request = URLRequest(url: url)
        request.setValue("MacGameFix/\(Catalog.appVersion)", forHTTPHeaderField: "User-Agent")
        // Nothing here is a session: a cookie a server sets is neither kept nor sent back.
        request.httpShouldHandleCookies = false
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.missing(url.lastPathComponent) }
        return data
    }

    static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    /// For the release: a catalog folder (the app's Resources) becomes
    /// catalog.zip, catalog.json naming every file and the zip's hash, and the
    /// signature of catalog.json with the private key at `keyFile`; modules.zip
    /// and the rest for the Wine modules.
    static func makeRelease(_ kind: CatalogKind = .fixes, from resources: URL, to out: URL, keyFile: URL,
                            version: Int, minimumApp: String, names: [String], notes: String? = nil) throws {
        let fm = FileManager.default
        let stem = kind.stem
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let flat = out.appendingPathComponent(stem)
        try? fm.removeItem(at: flat)
        try fm.createDirectory(at: flat, withIntermediateDirectories: true)
        var files: [String: String] = [:]
        for name in names {
            // Copied as they are, extended attributes too: what goes into the zip is the zip step's
            // to decide (below), and the tests can give a file an attribute to see it left out.
            let data = try Data(contentsOf: resources.appendingPathComponent(name))
            try fm.copyItem(at: resources.appendingPathComponent(name), to: flat.appendingPathComponent(name))
            files[name] = hex(SHA256.hash(data: data))
        }
        let zip = out.appendingPathComponent("\(stem).zip")
        try? fm.removeItem(at: zip)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        // Without the files' resource forks and extended attributes: ditto -k otherwise stores
        // them as AppleDouble "._" entries, one beside every file (modules.zip carried 118).
        ditto.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", flat.path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        try? fm.removeItem(at: flat)
        let manifest = CatalogManifest(version: version, minimumApp: minimumApp, files: files,
                                       zipSHA256: hex(SHA256.hash(data: try Data(contentsOf: zip))), notes: notes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: out.appendingPathComponent("\(stem).json"))
        let keyText = try String(contentsOf: keyFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: keyText) else { throw Failure.signature }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
        try (try key.signature(for: manifestData)).base64EncodedString()
            .write(to: out.appendingPathComponent("\(stem).json.sig"), atomically: true, encoding: .utf8)
    }
}

// MARK: - A report the user sends

enum Report {
    static let newIssue = "https://github.com/MathiasKowoll/MacGameFix/issues/new"
    /// The most text, in UTF-8 bytes, a filled-in issue's address carries in one field.
    static let longest = 5000

    /// GitHub's new-issue page for a fix that failed, filled in. Nothing is sent
    /// until the user, signed in to GitHub, reads it and presses Submit.
    static func url(game: String, problem: String, output: [String], catalog: Int) -> URL {
        // The problem as well as the lines: What happened's is the installer's own failure line
        // (GameRowWords.failure), which often names a folder in the home.
        let problem = scrub(problem)
        let mac = ProcessInfo.processInfo.operatingSystemVersion
        var tail = output.suffix(60).map(scrub)
        var body = ""
        func compose() {
            body = """
            **Game:** \(game)
            **What happened:** \(problem)
            **MacGameFix:** \(Catalog.appVersion), catalog \(catalog)
            **macOS:** \(mac.majorVersion).\(mac.minorVersion).\(mac.patchVersion)

            **Installer output:**
            ```
            \(tail.joined(separator: "\n"))
            ```

            _Please say which runner you use (CrossOver, CrossOver Preview, NotProton), or that it is a macOS game, and what the game shows._
            """
        }
        compose()
        // GitHub reads a long address badly: keep the newest lines that fit.
        while body.utf8.count > longest && !tail.isEmpty {
            tail.removeFirst()
            compose()
        }
        var c = URLComponents(string: newIssue)!
        c.queryItems = [URLQueryItem(name: "title", value: "\(game): \(problem)"), URLQueryItem(name: "body", value: body)]
        return c.url!
    }

    /// The installer's output without the user in it: the home folder, the
    /// account and full names, and this Mac's serial number.
    static func scrub(_ line: String) -> String {
        var s = line.replacingOccurrences(of: Paths.home.path, with: "~")
        s = s.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        for name in [NSUserName(), NSFullUserName()] where name.count >= 3 {
            s = s.replacingOccurrences(of: name, with: "<user>")
        }
        if let serial = serialNumber(), !serial.isEmpty { s = s.replacingOccurrences(of: serial, with: "<serial>") }
        return s
    }

    static func serialNumber() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "IOPlatformSerialNumber" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }
}

// MARK: - Notifications

/// The agent's voice. A failure carries a button that opens the filled-in
/// report; nothing else happens until the user presses it.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    static func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        let report = UNNotificationAction(identifier: "report", title: "Report on GitHub…", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "failure", actions: [report], intentIdentifiers: [], options: [])
        ])
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    static func post(_ event: AgentEvent) {
        let content = UNMutableNotificationContent()
        content.title = event.game.isEmpty ? "MacGameFix" : event.game
        content.body = event.message
        if event.failed, let report = event.report {
            content.categoryIdentifier = "failure"
            content.userInfo = ["report": report]
        }
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: event.id.uuidString, content: content, trigger: nil))
    }

    /// From the window, which never started the agent's voice: asks for the permission the agent
    /// would have asked for, then says it. Without the permission nothing is shown.
    static func say(_ game: String, _ message: String) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = game
        content.body = message
        try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if response.actionIdentifier == "report",
           let s = response.notification.request.content.userInfo["report"] as? String, let url = URL(string: s) {
            NSWorkspace.shared.open(url)
        }
        done()
    }
}

// MARK: - The LaunchAgent

enum LaunchAgent {
    static let label = "io.github.macgamefix.agent"
    static var plist: URL { Paths.home.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    static var enabled: Bool { FileManager.default.fileExists(atPath: plist.path) }

    /// The job: started at login in the user's graphical session, started
    /// again if it crashes, and left stopped when the user quits it.
    static func job(executable: String) -> NSDictionary {
        let log = Paths.home.appendingPathComponent("Library/Logs/MacGameFix-agent.log").path
        return [
            "Label": label,
            "ProgramArguments": [executable, "--agent"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "LimitLoadToSessionType": "Aqua",
            "ThrottleInterval": 60,
            "ProcessType": "Interactive",
            "StandardOutPath": log,
            "StandardErrorPath": log,
        ]
    }

    /// Whether the installed job is the one this app would write: an older
    /// one, or one pointing at a moved app, is written again.
    static func isCurrent(executable: String) -> Bool {
        NSDictionary(contentsOf: plist) == job(executable: executable)
    }

    static func enable(executable: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        try job(executable: executable).write(to: plist)
        launchctl(["bootstrap", "gui/\(getuid())", plist.path])
    }

    /// Starts the job if it is loaded and not running, as after Quit.
    static func start() {
        launchctl(["kickstart", "gui/\(getuid())/\(label)"])
    }

    static func disable() {
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: plist)
    }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
