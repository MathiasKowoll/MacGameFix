// MacGameFix -- fixes that go into a game's own folder, and Wine modules.
//
// Every game fix this app carries lives in a game's own folder: a proxy DLL
// beside the game, and for a few titles registry keys in that game's own prefix.
// NINJA GAIDEN 3's is the one that lives in the prefix instead: DLLs in the
// system32 of its bottle or Steam Play prefix, and overrides for that executable
// alone. None of them changes CrossOver, so they work with CrossOver as
// CodeWeavers ships it, with CrossOver Preview, and with a Steam Play tool such
// as NotProton. Cyberpunk 2077's is for a macOS game, with no Wine: it changes
// four bytes of the game's executable, from a recipe for each build of the
// game, and signs its app again ad hoc.
// The one exception is its own tab: the Wine modules (Engine.swift), which go
// into a CrossOver app or a NotProton runner.
//
// The app decides nothing about a fix. The installers under Resources are the
// same files fixes/ holds, and they answer every question about a game folder
// themselves: --status says what is there, a plain run installs, --restore
// undoes. This file is the window: it finds the folders, asks, and shows the
// answers. Core.swift runs the installers; Automation.swift keeps marked fixes
// applied in the background and takes newer fixes from the releases; MenuBar.swift
// is that background agent's menu bar item.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit
import CryptoKit
import UniformTypeIdentifiers

// MARK: - State

/// What this window changed since it opened, which Settings shows as its Log: one list for every
/// tab. Until 2026-11-28 it was the Games model's own, so only a fix or a Wine module installed
/// left a line; the NotProton plugins, the Recomp tab and Game Feel left none, and an empty Log
/// read as a log that had failed. It is kept in memory only, and goes with the window.
@MainActor
final class WindowLog: ObservableObject {
    static let shared = WindowLog()
    @Published var lines: [String] = []

    /// What the Log says while the window has changed nothing.
    nonisolated static let empty = "Nothing yet. What this window installs, removes or switches is listed here, until it is closed."

    /// The list with one more thing the window did: "▸ <what>", then what was said of it, indented,
    /// a blank line apart from the one before. The same thing with nothing said, done again at once
    /// (a slider being dragged saves at every step), is listed once.
    nonisolated static func appended(_ lines: [String], _ what: String, _ said: String = "") -> [String] {
        let head = "▸ " + what
        if said.isEmpty && lines.last == head { return lines }
        return lines + (lines.isEmpty ? [] : [""]) + [head]
            + said.split(separator: "\n", omittingEmptySubsequences: true).map { "  " + $0 }
    }

    func note(_ what: String, _ said: String = "") { lines = Self.appended(lines, what, said) }

    /// For the tests: the empty line, and three things done as the Log lists them.
    nonisolated static func report() -> String {
        var lines = appended([], "BioShock Infinite, recomp", "Build started.")
        lines = appended(lines, "Game Feel — options for every game saved")
        lines = appended(lines, "Game Feel — options for every game saved")
        lines = appended(lines, "NotProton plugins — install Shaders kept whole", "installed\n1 row")
        return ([empty, "--"] + lines).joined(separator: "\n")
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var hits: [Hit] = [] { didSet { endReviewIfDone() } }
    /// The folders the last scan searched, each one's status (a disk not connected, one macOS
    /// will not let this app read, one it cannot write) and the ones the user added, as one value
    /// (LibraryFolder.Searched): a look at a disk is never made in the window.
    @Published var searched = LibraryFolder.Searched()
    var libraries: [URL] { searched.libraries }
    /// The Games tab's line for searched folders that could not be searched, from the last scan;
    /// nil when every one could. A library macOS's Steam lists on a disk that is not connected, or
    /// one this app may not read, is the usual reason a game on an external disk is missing: said
    /// on a line of its own, apart from `status`, which scanEngine() writes in the same turn.
    var libraryNotice: String? { searched.notice }
    @Published var busy = false {
        didSet {
            WindowApp.busy = busy
            // A look that was asked for while something else ran (scan) starts once that ends.
            if !busy && scanWaits {
                scanWaits = false
                Task { @MainActor in self.scan() }
            } else if !busy && !rowsToRefresh.isEmpty {
                // Rows the agent changed while something else ran (refreshEvents): asked now.
                Task { @MainActor in self.refreshNamedRows() }
            }
        }
    }
    /// A look at the games was asked for while the window was busy: it runs when it is free.
    private var scanWaits = false
    /// The games an agent event named since the window last asked their rows (refreshEvents), kept
    /// apart from `events`: a row asked while the window is busy is not asked, and the event that
    /// named it is not new any more by the next notification.
    private var rowsToRefresh = Set<String>()
    /// The events were read once: those read first are not new to the rows a scan just asked.
    private var eventsRead = false
    @Published var status = ""
    /// How far the installer that is running says it is, from 0 to 1; nil for one that does not say.
    @Published var progress: Double?
    /// An install that took at least this long ends with a notification: the user has gone elsewhere.
    nonisolated static let longInstall: TimeInterval = 30

    @Published var games: [Game] = []
    @Published var catalogVersion = 0
    @Published var settings = AutoSettings.load()
    /// How many games' compiled shaders there are and how many are whole (ShaderCache.swift).
    @Published var shaderLine = ""
    /// The fan helper (Fans.swift): whether it is in place, what it last said, and what went
    /// wrong the last time it was installed or removed.
    @Published var fansState = Fans.state()
    @Published var fansLine = Fans.lastLine()
    /// The helper in place forces the fans only for a game that asks (before version 5), or it is
    /// there on a Mac with no fans, to be offered for removal.
    @Published var fansOldRule = false
    @Published var fansPresent = Fans.present
    @Published var fansError = ""
    /// The Bluetooth link helper (BTLink.swift): in place or not, the pads it is on for, what it
    /// last wrote, the paired pads as System Information lists them, and the last error.
    @Published var btState = BTLink.state()
    @Published var btOn = BTLink.switchedOn()
    @Published var btStatus = BTLink.status()
    @Published var btPads: [BTLink.Pad] = []
    @Published var btError = ""
    /// The NotProton plugins MacGameFix carries (NotProtonPlugins.swift): how each stands, nil
    /// when there is no NotProton, and what the last install or update did.
    @Published var plugins: [(id: String, label: String, state: NotProtonPlugins.State)]? = nil
    /// Each plugin's own version: the catalog's, the one in place, and what the catalog's changed.
    @Published var pluginVersions: [String: (carried: String, installed: String?, changes: String, works: String, present: Bool)] = [:]
    @Published var pluginsLine = ""
    /// The plugins activated, and those that have an Activate (RowsByGame.active, .activatable).
    @Published var activePlugins: Set<String> = []
    @Published var activatablePlugins: Set<String> = []
    /// How the installed NotProton stands to the first one MacGameFix's plugins are for (NotProtonVersion.swift).
    @Published var notProtonVersion: (text: String, warns: Bool)? = nil
    @Published var agentOn = LaunchAgent.enabled
    @Published var events: [AgentEvent] = []
    @Published var updateLine = ""
    /// When anything new was last looked for (AgentState.lastLook).
    @Published var lastLook: Date?
    /// A newer catalog the agent verified and was told to ask about first.
    @Published var waitingCatalog: Int?
    @Published var waitingModules: Int?
    @Published var waitingPlugins: Int?
    /// What each waiting catalog says it brings (Notes).
    @Published var waitingNotes = ""
    @Published var waitingModulesNotes = ""
    @Published var waitingPluginsNotes = ""
    /// A newer MacGameFix (AppUpdate.swift): the one found, the one downloaded and
    /// checked, whether it is being asked about or downloaded, and what was last said.
    @Published var appOffer: AppUpdate.Offer?
    @Published var appReady: AppUpdate.Ready?
    @Published var appLooking = false
    @Published var appWorking = false
    @Published var appError = ""
    /// Why this copy cannot put a newer one in its own place, or nil: asked once.
    let appCannot = AppUpdate.whyNot()
    private var updateTimer: Timer?
    /// What the agent knows of each marked game.
    @Published var keptLines: [KeptLine] = [] { didSet { endReviewIfDone() } }
    /// Only the games that need the user; the menu bar opens the window so.
    @Published var onlyReview = CommandLine.arguments.contains("--review")
    /// The tab in front: a row's Open Improvements or Open Settings brings another one forward.
    @Published var tab = AppTab.games
    /// The failed install or removal whose lines Show Details… shows, in What happened.
    @Published var whatHappened: WhatHappened?
    /// The fix being installed or removed, as its row shows it (RunningRow): its step, its progress,
    /// whether it waits for another install, and its Stop.
    @Published var running: Running?
    /// After an install that worked of a fix whose catalog has MGVF-BY-HAND-AFTER: what to do before
    /// playing, as the installer wrote it (BeforePlaySheet).
    @Published var beforePlay: BeforePlay?
    /// A fix's special instructions, asked for from the alert before its install: Games shows them.
    @Published var instructionsAsked: Game?
    /// The CrossOver apps and NotProton runners the Wine modules can go into.
    @Published var engineRows: [EngineRow] = []
    /// The CrossOver apps macOS refused to let this app change, by name, from the
    /// last look; the Improvements tab offers App Management for them.
    @Published var appManagementBlocked: [String] = []
    /// The CrossOver builds the Wine modules' catalog carries modules for.
    @Published var engineBuilds: [EngineBuild] = []
    /// The Game Feel tab's options, observations and presets.
    @Published var pad = PadStore.load()
    @Published var padGames: [InstalledGame] = []
    /// Every Steam game's folder, for the Report tab, and the fix the catalog has
    /// for each one that has one, by ProbeGame.id.
    @Published var probeGames: [ProbeGame] = []
    @Published var probeFixes: [String: String] = [:]
    /// The same for a fix being tested that Games does not list, its switch being off.
    @Published var probeHiddenFixes: [String: String] = [:]
    /// MacGameFix's rows switched on in each game's Steam launch options, by app id (LaunchRows).
    @Published var launchRows: [String: [String]] = [:]
    /// Each NotProton game of Games' Steam app id, by the hit's id.
    @Published var hitAppids: [String: String] = [:]

    /// The rows read again for these games: a game with none is set to none.
    func readLaunchRows(_ appids: [String]) async {
        let ids = Array(Set(appids))
        let rows = await Task.detached { LaunchRows.on(ids) }.value
        for a in ids { launchRows[a] = rows[a] ?? [] }
    }

    /// The logs each fix of Games writes beside its DLL (Game.logs), their last line, by the hit's id.
    @Published var fixLogs: [String: [FixReport.OwnLog]] = [:]

    /// What MacGameFix or its agent last did with a game's fix: the newest event that names it.
    func lastEvent(_ hit: Hit) -> AgentEvent? {
        events.filter { $0.game == hit.game.name }.max { $0.date < $1.date }
    }

    /// The names of MacGameFix's rows that are on for a game of Games, or nil when unknown.
    func rowsOn(_ hit: Hit) -> [String]? { hitAppids[hit.id].flatMap { launchRows[$0] } }
    let padPresets = PadPresets.load()
    /// Trying the haptics and the triggers on the pad, from the Game Feel sheets.
    let padTester = PadTester()
    /// pad.conf and pad.d written by this launch, so they carry its keys and presets.
    private var padWritten = false
    /// App Management looked at by this launch.
    private var appManagementChecked = false
    @Published var modulesVersion = 0
    /// The NotProton plugins' catalog in use (CatalogKind.plugins).
    @Published var pluginsVersion = 0
    var resources = URL(fileURLWithPath: ".")
    /// The Wine modules' catalog in use, apart from the fixes'.
    var modulesDir = URL(fileURLWithPath: ".")

    private let extraKey = Libraries.extraKey

    /// Posted when the user has seen what the agent did; the menu bar drops its dot.
    static let seenNotification = Notification.Name("io.github.macgamefix.seen")
    /// Posted when a setting the menu bar shows changes, and by the agent when it marks a game
    /// Keep (Agent.adoptFound), which an open window then reads from the file (reloadKept).
    nonisolated static let settingsNotification = Notification.Name("io.github.macgamefix.settings")

    /// The window's model, one for the app (ContentView).
    static let shared = Model()

    init() {
        loadCatalog()
        refreshEvents()
        settings.seen = Date()
        saveSettings()
        DistributedNotificationCenter.default().postNotificationName(Self.seenNotification, object: nil,
                                                                     deliverImmediately: true)
        // A moved app leaves the agent pointing at the old place, and an older
        // app wrote an older job. A menu bar item the user quit comes back
        // when the window opens.
        if agentOn, let me = Bundle.main.executablePath {
            if LaunchAgent.isCurrent(executable: me) {
                LaunchAgent.start()
            } else {
                try? LaunchAgent.enable(executable: me)
            }
        }
        // One choice for every update: a file with one for the fixes and another for
        // the modules is written again with the one that stands for both.
        if !updateChoicesAgree { setUpdateMode(updateMode) }
        // A newer MacGameFix, now and for as long as the window stays open; and what
        // the agent found meanwhile, which it writes into its state.
        lookForApp()
        // The agent marked a game Keep (Agent.adoptFound): taken from the file at once.
        // The agent said what it did with a game (after a pass with something to say): that game's row
        // is asked again, so a fix the agent put in shows as installed without a Scan.
        DistributedNotificationCenter.default().addObserver(forName: Self.settingsNotification, object: nil,
                                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reloadKept()
                self?.refreshEventsAndRows()
            }
        }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lookForApp()
                self?.refreshEventsAndRows()
            }
        }
        // Back to the window after playing: the rows installed from the window only, and those
        // waiting for the game's first start, are asked again (the user, 2026-12-09).
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshWaitingRows() }
        }
    }

    /// The catalog in use: the bundle's, or a newer verified download.
    func loadCatalog() {
        let (dir, manifest) = Catalog.active()
        resources = dir
        games = Catalog.games(in: dir)
        let modules = Catalog.active(.modules)
        modulesDir = modules.dir
        engineBuilds = Engine.builds(in: modules.dir)
        modulesVersion = modules.manifest?.version ?? 0
        pluginsVersion = Catalog.active(.plugins).manifest?.version ?? 0
        catalogVersion = manifest?.version ?? 0
    }

    func refreshEvents() {
        let state = AgentState.load()
        let before = Set(events.map(\.id))
        events = state.events.reversed()
        // The games the new events name: their rows are asked again (refreshNamedRows) once nothing
        // else runs, whoever read the events. Not those read when the window opened: its scan asks
        // every row.
        let named = events.filter { !before.contains($0.id) && !$0.game.isEmpty }.map(\.game)
        let first = !eventsRead
        eventsRead = true
        if !first && !named.isEmpty {
            rowsToRefresh.formUnion(named)
            refreshNamedRows()
        }
        keptLines = KeptLine.all(settings: settings, state: state) + KeptLine.byHand(settings: settings, state: state)
        // One line for everything, as the menu bar has it; a line of this window's own
        // check stays until the agent has something else to say.
        if updateLine.isEmpty { updateLine = state.updateSummary }
        lastLook = state.lastLook
        waitingCatalog = state.waiting
        waitingModules = state.waitingModules
        waitingPlugins = state.waitingPlugins
        waitingNotes = state.availableNotes
        waitingModulesNotes = state.availableModulesNotes
        waitingPluginsNotes = state.availablePluginsNotes
    }

    /// The events read again, and the rows of the games the new ones name asked again: what the agent
    /// did shows in the row at once.
    func refreshEventsAndRows() {
        refreshEvents()
        refreshNamedRows()
    }

    /// The rows of the games new agent events named (rowsToRefresh), asked again once nothing else
    /// runs: busy, they wait for it to end (busy's didSet).
    func refreshNamedRows() {
        guard !busy, !rowsToRefresh.isEmpty else { return }
        let named = rowsToRefresh
        rowsToRefresh.removeAll()
        refreshRows(hits.filter { !$0.crossOver && named.contains($0.game.name) }.map(\.id))
    }

    /// The rows the person changes by playing: a fix installed from the window only, whose installer
    /// may say something new after the game ran or updated, and a game waiting for its first start.
    func refreshWaitingRows() {
        refreshRows(hits.filter { !$0.crossOver && ($0.game.byHand != nil || $0.needsFirstStart) }.map(\.id))
    }

    /// Some rows asked again, by id, while nothing else runs: a game waiting for its first start
    /// looks for the prefix that start made, then its installer is asked. The selection and the last
    /// outcome stay as they were.
    func refreshRows(_ ids: [String]) {
        guard !busy, !ids.isEmpty else { return }
        Task {
            for id in ids {
                guard var hit = hits.first(where: { $0.id == id }) else { continue }
                // Something started meanwhile: the row waits for it to end (rowsToRefresh).
                if busy { rowsToRefresh.insert(hit.game.name); continue }
                if hit.game.needsPrefix && hit.prefixes.isEmpty {
                    let folder = hit.folder, game = hit.game, crossOver = hit.crossOver
                    let found = await Task.detached { game.places(among: Libraries.prefixes(for: folder), crossOver: crossOver) }.value
                    hit.prefixes = found
                    hit.chosen = Array(found.prefix(1))
                }
                let probed = await probe(hit)
                if busy { rowsToRefresh.insert(hit.game.name); continue }
                guard let j = hits.firstIndex(where: { $0.id == id }) else { continue }
                var h = probed
                h.selected = hits[j].selected && h.selectable
                h.outcome = hits[j].outcome
                h.outcomeLines = hits[j].outcomeLines
                h.outcomeStopped = hits[j].outcomeStopped
                hits[j] = h
            }
        }
    }

    func keptLine(_ hit: Hit) -> KeptLine? { keptLines.first { $0.key == hit.key } }
    /// The games the agent needs the person for: a kept game it could not keep, and a fix installed
    /// from the window only that needs installing again (the menu's "Needs you: <game>…"), until its
    /// row says it is in place again, which the agent sees at its next pass.
    var toReview: [KeptLine] { Self.toReview(keptLines, hits: hits) }
    func needsReview(_ hit: Hit) -> Bool { Self.needsReview(hit, keptLines) }
    nonisolated static func toReview(_ lines: [KeptLine], hits: [Hit]) -> [KeptLine] {
        lines.filter { line in
            line.needsUser && !(line.byHand && hits.contains { $0.key == line.key && !$0.crossOver && $0.state == .installed })
        }
    }
    nonisolated static func needsReview(_ hit: Hit, _ lines: [KeptLine]) -> Bool {
        guard let line = lines.first(where: { $0.key == hit.key }), line.needsUser else { return false }
        return !(line.byHand && hit.state == .installed)
    }
    /// Needs you stays on while one is left, and goes off by itself after the last
    /// (a fix installed by hand that is in place again, a kept game the agent put back): the list is
    /// never left empty with no toggle to turn it off. Until 2026-12-09 nothing turned it off but the
    /// toggle, which goes with the last game.
    nonisolated static func reviewStays(_ on: Bool, toReview: [KeptLine]) -> Bool { on && !toReview.isEmpty }
    private func endReviewIfDone() {
        if onlyReview && !Self.reviewStays(onlyReview, toReview: toReview) { onlyReview = false }
    }

    /// Stops keeping a game whose folder is gone. Its Keep is not turned off (declined): a game
    /// removed in Steam and installed again later is taken up again by the agent, as any game
    /// found is (Agent.adoptFound), except the four fixes NotProton's Game fix row does not load
    /// (Agent.adoptable), which are turned on by hand. Until 2.1.1 it was declined, which only
    /// installing the Game fixes entry again cleared, and that entry no longer clears it (the
    /// user, 2026-12-14).
    func forget(_ line: KeptLine) {
        reloadKept()
        settings.kept.removeAll { $0.key == line.key }
        settings.save()
        refreshEvents()
    }

    /// What the agent may have written since the window read its settings: the games it marked
    /// Keep (Agent.adoptFound) and the Game fixes entry it recorded. Read from the file before the
    /// window changes them and when the agent says it saved, so that the window's next save, which
    /// writes the whole file, does not take them out again. The window saves each change it makes
    /// to these at once, so the file has those too.
    func reloadKept() {
        guard let data = try? Data(contentsOf: Paths.settings),
              let disk = try? JSONDecoder().decode(AutoSettings.self, from: data) else { return }
        settings.kept = disk.kept
        settings.keepDeclined = disk.keepDeclined
        settings.gameFixes = disk.gameFixes
        settings.crossOverGames = disk.crossOverGames
        settings.activePlugins = disk.activePlugins
    }

    /// The window's settings saved, with what the agent may have written meanwhile taken from the
    /// file first (reloadKept): for every change that is not to those three.
    func saveSettings() {
        reloadKept()
        settings.save()
    }

    // MARK: Automatic

    func isKept(_ hit: Hit) -> Bool {
        settings.kept.contains { $0.key == hit.key }
    }

    /// Keep turned on or off for a game. Off, by the user, is remembered (AutoSettings.keepDeclined):
    /// the agent does not take the game up again by itself. `decline` false is the Game fixes entry
    /// taken out, which lets go of every game and says nothing against any one of them.
    func setKept(_ hit: Hit, _ on: Bool, decline: Bool = true) {
        // Keeping a fix that changes a macOS game's app lets the agent change
        // the app in the background, so it is asked about as installing is.
        if on, hit.game.inApp, !isKept(hit), !confirmGameApps([hit], keep: true) { objectWillChange.send(); return }
        reloadKept()
        settings.kept.removeAll { $0.key == hit.key }
        settings.keepDeclined.removeAll { $0 == hit.key }
        if on {
            // `since`: the agent's next pass looks at the game at once, not at its next change.
            settings.kept.append(KeptGame(name: hit.game.name, folder: hit.folder.path,
                                          prefixes: hit.game.needsPrefix ? hit.chosen.map(\.path.path) : [], since: Date()))
        } else if decline {
            settings.keepDeclined.append(hit.key)
        }
        settings.save()
        refreshEvents()
    }

    /// Adds a prefix to those a fix writes its registry keys into, or takes one
    /// out, and asks the installer again about those left. A game kept applied
    /// keeps the new set. What is already in a prefix taken out stays there
    /// until the fix is removed with that prefix chosen.
    func choosePrefix(_ hit: Hit, _ prefix: Prefix, _ on: Bool) {
        guard let i = hits.firstIndex(where: { $0.id == hit.id }) else { return }
        hits[i].chosen = hits[i].prefixes.filter { $0 == prefix ? on : hits[i].chosen.contains($0) }
        if !hits[i].selectable { hits[i].selected = false }
        reloadKept()
        if let k = settings.kept.firstIndex(where: { $0.key == hit.key }) {
            settings.kept[k].prefixes = hits[i].chosen.map(\.path.path)
            settings.save()
        }
        let id = hit.id
        Task {
            guard let j = hits.firstIndex(where: { $0.id == id }) else { return }
            let probed = await probe(hits[j])
            if let j = hits.firstIndex(where: { $0.id == id }) { hits[j].state = probed.state }
        }
    }

    func setBatteryIcon(_ icon: String) {
        settings.batteryIcon = icon
        saveSettings()
        DistributedNotificationCenter.default().postNotificationName(Self.settingsNotification, object: nil,
                                                                     deliverImmediately: true)
        objectWillChange.send()
    }

    /// The fan helper, installed (or brought up to date) or removed: macOS asks for the password.
    func setFans(_ on: Bool) {
        // The offer above the tabs goes once the helper is in place (refreshFans), not before: a
        // cancelled password prompt or a failed install leaves it there.
        busy = true
        Task {
            let error = await Task.detached { Fans.change(install: on) }.value
            fansError = error == "Cancelled." ? "" : (error ?? "")
            WindowLog.shared.note("Fans — helper " + (on ? "installed" : "removed"), error ?? "Done.")
            refreshFans()
            busy = false
        }
    }

    /// The Bluetooth link helper installed for these pads, or removed with none: macOS asks for
    /// the password. Refused while a game runs, as restarting Bluetooth drops its pad.
    func setBTLink(_ models: Set<BTLink.Model>) {
        guard !busy else { return }
        if Self.processes().contains(where: { $0.contains("wineserver") }) {
            plainAlert("A game is running", "Close it first: the change restarts Bluetooth, which drops the controller for a few seconds.")
            return
        }
        busy = true
        Task {
            let error = await Task.detached { BTLink.change(models) }.value
            btError = error == "Cancelled." ? "" : (error ?? "")
            WindowLog.shared.note("Bluetooth link — helper " + (models.isEmpty ? "removed" : "installed for " + models.map(\.rawValue).sorted().joined(separator: ", ")),
                                  error ?? "Done.")
            busy = false
            refreshBTLink()
        }
    }

    /// The helper's status alone, cheap enough to read every few seconds; the pads too once it changed.
    func refreshBTStatus() {
        let next = BTLink.status()
        guard next != btStatus else { return }
        btStatus = next
        refreshBTLink()
    }

    func refreshBTLink() {
        btState = BTLink.state()
        btOn = BTLink.switchedOn()
        btStatus = BTLink.status()
        Task {
            let pads = await Task.detached { BTLink.pads() }.value
            btPads = pads
        }
    }

    func refreshFans() {
        fansState = Fans.state()
        fansLine = Fans.lastLine()
        fansPresent = Fans.present
        fansOldRule = fansPresent && (Fans.version(of: Fans.installed) ?? 0) < Fans.everyGameVersion
        // A helper in place counts as enabled, this one installed or an earlier MacGameFix's: the offer
        // above the tabs does not come back, also after it is removed.
        if fansPresent && !settings.fansOfferOff { dismissFansOffer() }
    }

    /// Whether the one-time offer above the tabs shows: a Mac with fans, no helper, and the offer
    /// neither sent away nor taken (the user, 2026-12-14).
    var fansOffer: Bool {
        fansState == .absent && (Fans.fanCount ?? 0) > 0 && !settings.fansOfferOff
    }

    func dismissFansOffer() {
        settings.fansOfferOff = true
        saveSettings()
        objectWillChange.send()
    }

    func refreshPlugins() {
        Task {
            plugins = await Task.detached { NotProtonPlugins.states() }.value
            (activePlugins, activatablePlugins) = await Task.detached { (RowsByGame.active(), RowsByGame.activatable()) }.value
            pluginVersions = await Task.detached { NotProtonPlugins.versions() }.value
            writePadOnce()
            notProtonVersion = await Task.detached { NotProtonVersion.line() }.value
        }
    }

    /// Whether the notice above the tabs shows: NotProton is here, none of MacGameFix's plugins is
    /// in it, and the person has not sent the notice away.
    var pluginsNotice: Bool {
        guard let plugins, !settings.pluginsNoticeOff else { return false }
        return NotProtonPlugins.noneYet(plugins.map(\.state))
    }

    func dismissPluginsNotice() {
        settings.pluginsNoticeOff = true
        saveSettings()
        objectWillChange.send()
    }

    /// The plugins not installed yet put into NotProton, with Steam and NotProton closed, and
    /// the installed ones brought up to date as the agent's next pass would.
    func installPlugins(only id: String? = nil, remove: Bool = false) {
        busy = true
        // The Game fixes entry is the one place a NotProton game's fix is installed or removed
        // (the user, 2026-12-08): with it go the fixes of the games found here.
        let games = id == nil || id == GameFixesAhead.id
        Task {
            let (refused, shown, entry) = await Task.detached { () -> (refused: Bool, shown: [String], entry: [String]) in
                let (said, refused) = remove && id != nil ? NotProtonPlugins.remove(id!) : NotProtonPlugins.install(only: id)
                return (refused, PluginsOutcome.section(said, refused: refused, remove: remove), PluginsOutcome.entry(said))
            }.value
            // Under the list, a refusal, what failed, and a game whose launch options start with a
            // program, which the person has to act on; else one line that says the rest is in
            // Settings › Log, which has the sentences for the rows first, then every line said,
            // each game's too, for a report (PluginsOutcome).
            pluginsLine = shown.joined(separator: "\n")
            let name = id.map { id in plugins?.first { $0.id == id }?.label ?? id }
            WindowLog.shared.note("NotProton plugins — " + (name.map { (remove ? "remove " : "install ") + $0 } ?? "install all"),
                                  entry.joined(separator: "\n"))
            plugins = await Task.detached { NotProtonPlugins.states() }.value
            (activePlugins, activatablePlugins) = await Task.detached { (RowsByGame.active(), RowsByGame.activatable()) }.value
            pluginVersions = await Task.detached { NotProtonPlugins.versions() }.value
            writePadOnce()
            busy = false
            // Refused (Steam or NotProton open), nothing was changed, and no game's Keep is either:
            // a refused removal that let go of every game would have the agent take them all up
            // again while the entry stays installed.
            if games && !(remove && id == nil) && !refused {
                // What the agent reads to install and keep the fix of a game Steam installs later
                // (Agent.adoptFound): the entry as this install or removal left it.
                reloadKept()
                settings.gameFixes = !remove
                settings.save()
                gameFixes(install: !remove)
            }
        }
    }

    /// The NotProton games' fixes the Game fixes entry installs: every game played with NotProton,
    /// but those installed only from the window (Game.byHand), which keep their Install in Games.
    /// A fix in place beside the game is installed again, which moves it into the plugins: under
    /// NotProton nothing goes beside the game (the user, 2026-12-08).
    func notProtonFixes(install: Bool) -> [Hit] {
        hits.filter {
            !$0.crossOver && $0.game.byHand == nil
                && (install ? $0.blocker == nil && ([.absent, .outdated, .half, .broken].contains($0.state) || movesWay($0))
                            : ![.absent, .notNeeded, .noCarrier].contains($0.state))
        }
    }

    /// A game in a Steam library both Steams list, moved between Games and the CrossOver tab (the
    /// user, 2026-12-08: every game macOS's Steam can see is NotProton's; one whose fix goes beside
    /// the game can be played in CrossOver instead, as an option, game by game). Nothing is run and
    /// nothing asked. To CrossOver, the game leaves Game fixes and the agent (its Keep goes, and
    /// the agent adopts only NotProton games); its NotProton plugin stays until Install in the
    /// CrossOver tab puts the fix beside the game, and that same install takes the plugin out
    /// (game-fix-row.sh: the folder's way takes the row's out first). Taking the plugin out here,
    /// with nothing beside the game yet, would leave the game with no fix, and would have to wait
    /// for Steam and NotProton to close. The CrossOver tab is shown, so the game does not vanish.
    /// Back to NotProton, its Keep stays as it is: Game fixes and the agent move a fix beside the
    /// game into the plugins (notProtonFixes, Agent.adoptFound and the kept loop).
    func setPlaysInCrossOver(_ hit: Hit, _ on: Bool) {
        guard on ? hit.movable && !hit.crossOver : hit.crossOver && hit.shared else { return }
        reloadKept()
        settings.crossOverGames.removeAll { $0 == hit.key }
        if on {
            settings.crossOverGames.append(hit.key)
            settings.kept.removeAll { $0.key == hit.key }
            if settings.crossOver != true { settings.crossOver = true }
        }
        settings.save()
        WindowLog.shared.note("\(hit.game.name) — " + (on ? "played in CrossOver" : "played with NotProton"))
        refreshEvents()
        scan()
    }

    /// With the Game fixes entry: each NotProton game's fix installed and kept, so the agent puts
    /// it back after an update; or taken out and no longer kept. Taking it out lets go of every
    /// game without declining any.
    /// A game whose Keep the person turned off (AutoSettings.keepDeclined) is left out, its fix
    /// too, however the entry is installed: its own Install, Install All or an update of the
    /// plugins (the user, 2026-12-14). It comes back from its own Keep switch or Install Now.
    /// Until 2.1.1 the entry's own Install kept every game again.
    /// A fix that changes a macOS game's app (Cyberpunk 2077's) is asked about once (2.1.1: until then
    /// Keep asked, then the install asked again, and a Cancel there stopped every game): Keep asks as
    /// it turns on, and the install does not ask again. A game kept already is not asked either: its
    /// Keep alert said the agent changes the app without asking again, and the agent's kept loop
    /// would undo a Cancel at its next look (the review of PR 3, 2026-12-15). A Cancel leaves that
    /// game out of the install, with its Keep off, and the other games go on. Only a game that cannot
    /// be kept and is still to install is asked here.
    func gameFixes(install: Bool) {
        reloadKept()
        let declined: Set<String> = install ? Set(settings.keepDeclined) : []
        var targets = notProtonFixes(install: install).filter { !declined.contains($0.key) }
        // setKept takes each game it keeps off the declined list; a declined game that is not
        // found here, or cannot be kept, stays declined.
        var asked: Set<String> = []
        for hit in hits where !hit.crossOver && hit.game.byHand == nil && hit.keepable && isKept(hit) != install
            && !declined.contains(hit.key) {
            setKept(hit, install, decline: false)
            if install && hit.game.inApp { asked.insert(hit.key) }
        }
        if install {
            targets.removeAll { $0.game.inApp && asked.contains($0.key) && !isKept($0) }
            let unasked = targets.filter { $0.game.inApp && !asked.contains($0.key) && !isKept($0) }
            if !confirmGameApps(unasked) { targets.removeAll { t in unasked.contains { $0.key == t.key } } }
        }
        if !targets.isEmpty { apply(install: install, only: targets, appsAsked: install) }
    }

    /// Each game's compiled shaders kept whole, or left as macOS writes them. On, the games that are
    /// closed are done at once; the agent does the rest as each game closes.
    func setShaderCache(_ on: Bool) {
        settings.shaderCache = on
        saveSettings()
        WindowLog.shared.note("Shaders kept whole — " + (on ? "on" : "off"))
        objectWillChange.send()
        refreshShaders(keep: on)
    }

    func refreshShaders(keep: Bool = false) {
        Task {
            shaderLine = await Task.detached { () -> String in
                if keep { ShaderCache.keepAll() }
                return ShaderCache.coverage()
            }.value
        }
    }

    /// Games lists the fixes still being tested too, or stops listing them.
    /// A plugin activated or deactivated (RowsByGame.setActive): its rows go into its games, or
    /// come out, now with Steam closed, else after Steam quits.
    func setPluginActive(_ id: String, label: String, _ on: Bool) {
        busy = true
        Task {
            let steamOpen = NotProtonHost.open().contains("Steam")
            let said = await Task.detached { RowsByGame.setActive(id, on) }.value
            reloadKept()
            let title = "NotProton plugins — " + (on ? "activate " : "deactivate ") + label
            let words = steamOpen ? "Steam is open: its games change once it is closed."
                : said.isEmpty ? "Nothing to change." : RowsByGame.summary(said).joined(separator: "\n")
            WindowLog.shared.note(title, words)
            pluginsLine = words
            activePlugins = await Task.detached { RowsByGame.active() }.value
            busy = false
        }
    }

    func setTestingFixes(_ on: Bool) {
        settings.testingFixes = on
        saveSettings()
        loadCatalog()
        // Off: the fixes being tested leave the list at once, and with them their rows and
        // the notice above the tabs that names a game whose fix is behind. The look below
        // would do it too, but only when it ends, and not at all while another one ran.
        let listed = Set(games.map(\.name))
        hits.removeAll { !listed.contains($0.game.name) }
        objectWillChange.send()
        scan()
        if !probeGames.isEmpty { scanProbe() }
    }

    func setPadBattery(_ on: Bool) {
        settings.padBattery = on
        saveSettings()
        DistributedNotificationCenter.default().postNotificationName(Self.settingsNotification, object: nil,
                                                                     deliverImmediately: true)
        objectWillChange.send()
    }

    func setAgent(_ on: Bool) {
        if on, let me = Bundle.main.executablePath {
            do { try LaunchAgent.enable(executable: me) } catch { note("Could not start the agent: \(error.localizedDescription)") }
        } else {
            LaunchAgent.disable()
        }
        agentOn = LaunchAgent.enabled
    }

    /// How updates arrive: taken by themselves, offered first, or not looked for. One
    /// choice for everything the releases bring: MacGameFix itself, the game fixes and
    /// the Wine modules.
    enum UpdateMode: String, CaseIterable, Identifiable {
        case automatic, ask, off
        var id: String { rawValue }
        var label: String {
            switch self {
            case .automatic: return "Automatic"
            case .ask: return "Ask first"
            case .off: return "Off"
            }
        }
    }

    /// The one choice. automatic.json holds a switch for each of the three, which the
    /// agent reads, and this writes them together. A file from a MacGameFix that had a
    /// choice for the fixes and another for the modules may hold two answers: the more
    /// careful one is taken, so nothing starts arriving that somebody had turned off.
    var updateMode: UpdateMode {
        if settings.updatesOff { return .off }
        return settings.askFirst || settings.modulesAskFirst ? .ask : .automatic
    }

    func setUpdateMode(_ mode: UpdateMode) {
        settings.updates = mode != .off
        settings.modulesUpdates = mode != .off
        settings.appUpdates = mode != .off
        settings.askFirst = mode == .ask
        settings.modulesAskFirst = mode == .ask
        saveSettings()
        objectWillChange.send()
        if mode == .off { appOffer = nil; appReady = nil } else { lookForApp() }
    }

    /// Whether the three switches say what the one choice says: an older file's do not.
    private var updateChoicesAgree: Bool {
        let mode = updateMode
        return settings.updates == (mode != .off) && settings.modulesUpdates == (mode != .off)
            && settings.appUpdates == (mode != .off)
            && settings.askFirst == (mode == .ask) && settings.modulesAskFirst == (mode == .ask)
    }

    // MARK: The one update (Automation.swift's catalogs, AppUpdate.swift's app)

    /// What waits for the user, in words: "MacGameFix 1.6.4", "new fixes", "new Wine modules".
    var waitingParts: [String] {
        (appOffer.map { ["MacGameFix \($0.version)"] } ?? [])
            + (waitingCatalog != nil ? ["new fixes"] : []) + (waitingModules != nil ? ["new Wine modules"] : [])
            + (waitingPlugins != nil ? ["new NotProton plugins"] : [])
    }

    /// Whether something waits for the user above the tabs.
    var hasBanner: Bool { !waitingParts.isEmpty }

    /// What the update that waits brings, a short line for each thing: the new
    /// MacGameFix's, then the fixes' and the modules', in their publisher's words.
    var whatsNew: [String] {
        (appOffer == nil ? [] : Notes.highlights(appOffer?.notes))
            + (waitingCatalog == nil ? [] : Notes.highlights(waitingNotes))
            + (waitingModules == nil ? [] : Notes.highlights(waitingModulesNotes))
            + (waitingPlugins == nil ? [] : Notes.highlights(waitingPluginsNotes))
    }

    /// The catalogs in use, a line each: its version and the day it was made.
    var catalogLines: String {
        "Fixes: \(UpdateWords.catalog(catalogVersion))\nWine modules: \(UpdateWords.catalog(modulesVersion))"
            + "\nNotProton plugins: \(UpdateWords.catalog(pluginsVersion))"
    }

    /// What the notice's button does and what its line says (UpdateWords), for what
    /// waits now. Settings says the same line.
    var noticeStep: UpdateWords.Step {
        UpdateWords.step(catalogsWait: waitingCatalog != nil || waitingModules != nil || waitingPlugins != nil,
                         appReady: appReady != nil, appCannot: appCannot != nil)
    }
    var noticeLine: String { UpdateWords.notice(noticeStep, parts: waitingParts, ready: appReady?.version) }

    /// How often anything new is looked for, as Settings says it.
    var looksEvery: String { updateMode == .off ? "never" : settings.updateWords }

    /// The intervals Settings offers, and the one in the settings file when it is another.
    var updateIntervals: [Int] {
        let now = max(10, settings.updateMinutes)
        return (AutoSettings.intervals + (AutoSettings.intervals.contains(now) ? [] : [now])).sorted()
    }

    /// The agent reads the file at each pass, so the next one already goes by it.
    func setUpdateMinutes(_ minutes: Int) {
        settings.updateMinutes = minutes
        saveSettings()
        objectWillChange.send()
    }

    /// Everything at once, when the user asks: every newer catalog is taken, a newer
    /// MacGameFix is looked for, and one this copy can take is downloaded and checked.
    /// Asked for, it takes the catalogs whatever the choice says, as Check Now always did.
    func updateNow() {
        guard !busy else { return }
        busy = true
        status = "Looking for updates…"
        Task {
            var taken: [String] = [], failed: [String] = []
            for kind in CatalogKind.allCases {
                do {
                    let line = try await Updater.update(kind)
                    var state = AgentState.load()
                    state[keyPath: AgentState.offered(kind)] = 0
                    state[keyPath: AgentState.line(kind)] = line
                    state[keyPath: AgentState.checked(kind)] = Date()
                    state.save()
                    if line.hasPrefix("New") { taken.append(line) }
                } catch {
                    failed.append("The \(kind.noun) could not be updated: \(error.localizedDescription).")
                }
            }
            loadCatalog()
            refreshEvents()
            // A plugins catalog just taken: the section says what it brings, and the next pass puts it in.
            refreshPlugins()
            await askForApp(force: true)
            busy = false
            if let offer = appOffer {
                taken.append("MacGameFix \(offer.version) is available.")
                if appCannot == nil && appReady == nil { downloadApp() }
            }
            updateLine = (taken + failed).isEmpty ? "Everything is up to date." : (taken + failed).joined(separator: " ")
            status = updateLine
            scan()
            scanEngine()
        }
    }

    /// Asks whether there is a newer MacGameFix: when it is time, when one was
    /// already found (its address is not kept), and at once when the user asks.
    func lookForApp(force: Bool = false) {
        guard force || settings.appUpdates else { return }
        var state = AgentState.load()
        // The MacGameFix that was waiting is this one now: it is no longer news.
        if !state.availableApp.isEmpty, state.waitingApp == nil {
            state.note(app: nil, at: state.lastAppCheck)
            state.save()
        }
        guard force || state.waitingApp != nil
                || Date().timeIntervalSince(state.lastAppCheck) > settings.updateEvery else { return }
        Task {
            await askForApp(force: force)
            // On Automatic a new MacGameFix is downloaded and checked as it is found; it
            // takes this one's place only when the user chooses Relaunch.
            if updateMode == .automatic, appOffer != nil, appCannot == nil, appReady == nil { downloadApp() }
        }
    }

    private func askForApp(force: Bool) async {
        guard !appLooking else { return }
        appLooking = true
        do {
            let offer = try await AppUpdate.check()
            var state = AgentState.load()
            state.note(app: offer, at: Date())
            state.save()
            lastLook = state.lastLook
            if offer != appOffer { appReady = nil }
            appOffer = offer
        } catch {
            if force { appError = "MacGameFix could not ask for a newer version: \(error.localizedDescription)." }
        }
        appLooking = false
    }

    /// Downloads the newer MacGameFix and checks it. Nothing is replaced yet.
    func downloadApp() {
        guard let offer = appOffer, !appWorking else { return }
        appWorking = true
        appError = ""
        Task {
            do {
                appReady = try await AppUpdate.prepare(offer)
            } catch {
                appError = appProblem(error, offer.version)
            }
            appWorking = false
        }
    }

    /// Puts the checked app in this one's place and opens it.
    func installAppAndRelaunch() {
        guard let ready = appReady, !busy else { return }
        do {
            try AppUpdate.install(ready)
        } catch {
            appReady = nil
            appError = appProblem(error, ready.version)
            return
        }
        AppUpdate.relaunch()
    }

    private func appProblem(_ error: Error, _ version: String) -> String {
        if case AppUpdate.Failure.place(let why) = error { return why }
        return "MacGameFix \(version) was not installed: \(error.localizedDescription)."
    }

    var extraFolders: [URL] {
        get { (UserDefaults.standard.stringArray(forKey: extraKey) ?? []).map { URL(fileURLWithPath: $0) } }
        set { UserDefaults.standard.set(newValue.map(\.path), forKey: extraKey) }
    }

    var selected: [Hit] { hits.filter { $0.selected && $0.selectable } }

    /// The games here whose fix is installed and has a newer build in the catalog in
    /// use: the second notice above the tabs, with its Install.
    var behind: [Hit] {
        let listed = Set(games.map(\.name))
        // Not a fix installed from the window only: its row's Update offers it, with what it asks
        // first (Steam closed), which this Install would skip.
        return hits.filter { $0.state == .outdated && $0.blocker == nil && listed.contains($0.game.name)
            && $0.game.byHand == nil && (!$0.crossOver || crossOverOn) }
    }

    /// Whether the CrossOver tab shows: only once the person turned it on in Settings › CrossOver.
    var crossOverOn: Bool { Model.crossOverShown(settings) }

    /// Off by default, for everyone (the user, 2026-12-09). From 2026-12-08 until then it showed
    /// by itself where MacGameFix kept something for CrossOver (the controllers in a CrossOver app,
    /// a game in CrossOver with its fix): NotProton is where MacGameFix is used, and the tab is
    /// for whoever asks for it. Moving a game to CrossOver turns it on (setPlaysInCrossOver).
    nonisolated static func crossOverShown(_ settings: AutoSettings) -> Bool { settings.crossOver == true }

    /// No CrossOver Preview app among those found (engineRows, a CrossOver app's rows): MacGameFix
    /// works with CrossOver Preview alone (the user, 2026-12-08), and the CrossOver tab says so
    /// beside the games it moves there. Unknown until the CrossOver installs were looked at.
    var noCrossOverPreview: Bool {
        !engineRows.isEmpty && !engineRows.contains { $0.target.app != nil && $0.target.release.hasPrefix("Preview") }
    }

    /// The CrossOver tab shown or hidden. Hidden, the games the person moved to CrossOver go back
    /// to Games, so that a game Games can list is never in neither tab (setPlaysInCrossOver); a
    /// game only a bottle's Steam sees is CrossOver's whatever this says, and waits for the tab.
    func setCrossOver(_ on: Bool) {
        reloadKept()
        settings.crossOver = on
        let moved = !on && !settings.crossOverGames.isEmpty
        if moved { settings.crossOverGames = [] }
        settings.save()
        objectWillChange.send()
        if moved { scan() }
    }

    /// The window's Log (WindowLog), which a fix report takes a game's lines from.
    var log: [String] { WindowLog.shared.lines }

    /// One line of it, as the installers' output is taken: line by line.
    func note(_ s: String) { WindowLog.shared.lines.append(s) }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.message = "Choose a Steam library, its steamapps/common folder, or a game folder."
        guard panel.runModal() == .OK else { return }
        let chosen = panel.urls
        Task {
            // Kept as it is searched: a library's own folder or its steamapps is its steamapps/common.
            // Finding which is a look at the disk, so it is made off the main thread.
            let asSearched = await Task.detached { LibraryFolder.mapping(chosen).map(\.searched) }.value
            var list = extraFolders
            var keys = Set(list.map(LibraryFolder.key)).union(searched.added.keys)
            for u in asSearched where keys.insert(LibraryFolder.key(u)).inserted { list.append(u) }
            extraFolders = list
            scan()
        }
    }

    /// Whether a searched folder is one the user added, chosen as it is searched or, as a
    /// library was kept before 2026-12-09, as its library's own folder.
    func isExtra(_ lib: URL) -> Bool { searched.isAdded(lib) }

    /// What is said of a searched folder (LibraryFolder.said).
    func libraryState(_ lib: URL) -> LibraryFolder.Status? { searched.state(of: lib) }

    func removeExtra(_ lib: URL) {
        extraFolders = searched.removing(lib, from: extraFolders)
        scan()
    }

    /// How many of the games found are in this searched folder: in it, or the folder itself.
    func gameCount(in lib: URL) -> Int {
        let key = LibraryFolder.key(lib)
        return Set(hits.filter { LibraryFolder.key($0.folder) == key
                                 || LibraryFolder.key($0.folder.deletingLastPathComponent()) == key }
                       .map(\.folder.path)).count
    }

    func scan() {
        // Busy with another look or an install: this one waits for it, so a change made
        // meanwhile (the testing switch, a folder added) is not left out of the list.
        guard !busy else { scanWaits = true; return }
        busy = true
        // Every row is asked by this look.
        rowsToRefresh.removeAll()
        status = "Looking for games…"
        let extra = extraFolders
        let games = self.games
        Task {
            // NotProton's rows for every game, for this Mac, and the fans row; quick, and only
            // written when they differ.
            await Task.detached { _ = NotProtonRow.keepAll(); Fans.keepNotProtonRow() }.value
            plugins = await Task.detached { NotProtonPlugins.states() }.value
            (activePlugins, activatablePlugins) = await Task.detached { (RowsByGame.active(), RowsByGame.activatable()) }.value
            pluginVersions = await Task.detached { NotProtonPlugins.versions() }.value
            writePadOnce()
            notProtonVersion = await Task.detached { NotProtonVersion.line() }.value
            let chosen = Set(settings.crossOverGames)
            // The folders, their statuses (a disk not connected, not readable or read-only is said,
            // not taken for an empty library), the Remove buttons and the Games notice come from one
            // mapping of the added folders, in one pass, and are published together before any game
            // is asked (2026-12-14): made apart, they could disagree while the games were asked.
            let (looked, found) = await Task.detached { () -> (LibraryFolder.Searched, [Hit]) in
                let mapping = LibraryFolder.mapping(extra)
                let libs = Libraries.all(searching: mapping.map(\.searched))
                return (LibraryFolder.Searched(libraries: libs, mapping: mapping),
                        Libraries.find(games, in: libs, crossOver: chosen))
            }.value
            searched = looked
            hits = found
            // A game kept applied keeps the prefixes it was marked with, of those still there.
            for i in hits.indices where hits[i].game.needsPrefix {
                if let kept = settings.kept.first(where: { $0.key == hits[i].key }) {
                    let chosen = hits[i].prefixes.filter { kept.prefixes.contains($0.path.path) }
                    if !chosen.isEmpty { hits[i].chosen = chosen }
                }
            }
            // By its id, not its place: the list can change while an installer is asked (the
            // testing switch takes its games out at once), and a place kept across that wait
            // may no longer be there.
            for id in hits.map(\.id) {
                guard let i = hits.firstIndex(where: { $0.id == id }) else { continue }
                let probed = await probe(hits[i])
                if let j = hits.firstIndex(where: { $0.id == id }) { hits[j] = probed }
            }
            let watch = Self.byHandToWatch(settings.byHandInstalled, hits: hits)
            if !watch.isEmpty {
                settings.byHandInstalled += watch
                saveSettings()
                refreshEvents()
            }
            let folders = hits.filter { !$0.crossOver }.map { ($0.id, $0.folder) }
            hitAppids = await Task.detached { () -> [String: String] in
                var map: [String: String] = [:]
                for (id, folder) in folders { if let a = SteamApp.of(folder: folder)?.appid { map[id] = a } }
                return map
            }.value
            await readLaunchRows(Array(hitAppids.values))
            let withLogs = hits.filter { !($0.game.logs ?? []).isEmpty }.map { ($0.id, $0.game, $0.folder) }
            fixLogs = await Task.detached { () -> [String: [FixReport.OwnLog]] in
                var out: [String: [FixReport.OwnLog]] = [:]
                for (id, game, folder) in withLogs {
                    let logs = FixReport.ownLogs(game, folder: folder, lines: 1)
                    if !logs.isEmpty { out[id] = logs }
                }
                return out
            }.value
            busy = false
            status = found.isEmpty ? "No supported game found in these folders." : "\(found.count) game(s) found."
            // The CrossOver installs too, which a tab opened during this look could not ask for.
            if engineRows.isEmpty { scanEngine() }
        }
    }

    /// Asks the installer what it sees: its word, the game's build and its reason ("Why:"). The
    /// rest of what --status prints (paths) is not kept, and the installer's own judgement is the only one.
    func probe(_ hit: Hit) async -> Hit { await Self.probed(hit, catalog: resources) }

    /// The same, for the window and for --games-rows.
    nonisolated static func probed(_ hit: Hit, catalog resources: URL) async -> Hit {
        var hit = hit
        if hit.game.needsPrefix && hit.chosen.isEmpty {
            hit.state = .unknown
            return hit
        }
        if hit.game.needsPrefix, hit.game.hasRowWay, hit.chosen.count == 1 {
            // A prefix fix with a row's way too: its one place is asked whole, for the way it is
            // in and whether the row can be used there.
            let look = await Fixer.look(hit.game, folder: hit.folder, prefix: hit.chosen[0].path.path, catalog: resources)
            (hit.state, hit.build, hit.note, hit.stopped) = (look.state, look.build, look.note, !look.error.isEmpty)
            (hit.way, hit.rowCan, hit.rowWhy, hit.tool) = (look.way, look.rowCan, look.rowWhy, look.tool)
        } else if hit.game.needsPrefix {
            // Its reason too (the installer's "Why:"), which the row shows: FC 27's half install says
            // what is missing, and a runner it is not for says which one it needs.
            let look = await Fixer.look(hit.game, folder: hit.folder, prefixes: hit.chosen.map(\.path.path),
                                        catalog: resources)
            (hit.state, hit.build, hit.note, hit.stopped) = (look.state, look.build, look.note, !look.error.isEmpty)
        } else {
            let look = await Fixer.look(hit.game, folder: hit.folder, prefix: nil, catalog: resources)
            (hit.state, hit.build, hit.note, hit.stopped) = (look.state, look.build, look.note, !look.error.isEmpty)
            (hit.way, hit.rowCan, hit.rowWhy, hit.tool) = (look.way, look.rowCan, look.rowWhy, look.tool)
        }
        if !hit.selectable { hit.selected = false }
        return hit
    }

    /// How a fix with two ways goes in at the next install, by where the game is played (the
    /// user, 2026-12-08): NotProton's plugins alone for a NotProton game, so a fix still beside it
    /// moves there; beside the game for one played in CrossOver, where no NotProton runs, so a fix
    /// in the plugins moves out of them. There is no choice left: a "fixWay.<game>" an earlier
    /// MacGameFix kept in its defaults, "folder" for a game in a library both Steams list
    /// included, is not read.
    func way(_ hit: Hit) -> String {
        guard hit.game.hasRowWay else { return hit.way ?? "folder" }
        return hit.crossOver ? "folder" : "plugin"
    }

    /// FH6's HUD and counters for its next launch: for the one selected game, from the CrossOver tab's
    /// menu under the table, or for `row`, from its menus in Games. Either way a row that cannot be
    /// selected is left alone.
    func setFH6Diagnostics(_ on: Bool, for row: Hit? = nil) {
        let from = row.map { row in hits.filter { $0.id == row.id && $0.selectable } } ?? selected
        let targets = from.filter { GameRowWords.isFH6($0.game) }
        guard !busy, targets.count == 1, let hit = targets.first else { return }
        busy = true
        Task {
            let code = await Fixer.run(hit.game, folder: hit.folder, prefixes: hit.chosen.map(\.path.path),
                catalog: resources, [on ? "--diagnostics-on" : "--diagnostics-off"]) { line in
                    Task { @MainActor in self.note(line) }
                }
            status = code == 0 ? "FH6 diagnostics \(on ? "enabled" : "disabled") for the next launch."
                : "Could not change diagnostics — see the log."
            busy = false
        }
    }

    /// The game's NotProton prefix (steamapps/compatdata/<appid>/pfx), when it has one.
    func steamPlayPrefix(_ hit: Hit) -> URL? { hit.prefixes.first { $0.kind == .steamPlay }?.path }

    /// The program last run in this game's prefix, when it is still there.
    func lastPrefixProgram(_ hit: Hit) -> URL? {
        PrefixRunner.lastProgram(gameKey(hit.folder, hit.game.name))
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// Runs a Windows program (a mod installer or manager) in the game's NotProton prefix with
    /// the runner the game uses (PrefixRunner.swift): `program`, or one picked now, starting in
    /// the game's folder. A program that starts is remembered for the game.
    func runInPrefix(_ hit: Hit, program: URL? = nil) {
        guard !busy else { return }
        guard let pfx = steamPlayPrefix(hit) else {
            status = "\(hit.game.name) has no NotProton prefix. Programs run in a prefix only for the games NotProton runs."
            return
        }
        var chosen = program
        if chosen == nil {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = PrefixRunner.extensions.compactMap { UTType(filenameExtension: $0) }
            panel.directoryURL = lastPrefixProgram(hit)?.deletingLastPathComponent() ?? hit.folder
            panel.prompt = "Run"
            panel.message = "Choose a Windows program (exe, msi, bat or cmd) to run in \(hit.game.name)'s prefix, with the runner the game uses."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            chosen = url
        }
        guard let program = chosen else { return }
        let key = gameKey(hit.folder, hit.game.name)
        busy = true
        Task {
            let result = await Task.detached { PrefixRunner.run(program, in: pfx) }.value
            switch result {
            case .success(let line):
                PrefixRunner.remember(program, for: key)
                status = line
                note("\(hit.game.name): \(line)")
            case .failure(let failure):
                status = "\(hit.game.name): \(failure.message)"
                note(status)
            }
            busy = false
        }
    }

    /// Installs or removes the selected games' fixes, or those of `only`: the games the
    /// notice above the tabs names. `again`: a fix in place is installed again, from its row's
    /// Install Again… (installed from the window only) or Install Again in its context menu (one
    /// that goes in by itself) alone.
    /// `asked`: the caller asked about Steam already (installByHand's alert), so apply does not.
    /// `env`: more for each installer's environment (the folder a fix installed from the window only
    /// takes, MGVF-BY-HAND-FOLDER).
    func apply(install: Bool, only: [Hit]? = nil, quitSteamFirst: Bool = false, again: Bool = false,
               asked: Bool = false, appsAsked: Bool = false, env more: [String: String] = [:]) {
        guard !busy else { return }
        // A row waiting for a recipe is only removed: what MacGameFix kept for
        // the game's earlier builds goes.
        // An installed fix is one to install again when the person chose its other way, and any
        // when its row asked for it (`again`): Install Again… of one installed from the window only
        // (a new Live Editor after a game update, the shaders after a macOS update), Install Again
        // in the context menu of one that goes in by itself. Install Selected in the CrossOver tab
        // skips it: Ori's shaders compile for minutes.
        let targets = (only ?? selected).filter {
            install ? $0.blocker == nil && ($0.state != .installed || movesWay($0) || again)
                    : $0.state != .absent
        }
        guard !targets.isEmpty else {
            status = install ? "Nothing selected needs installing." : "Nothing selected is installed."
            return
        }
        // `appsAsked`: Install Now asked about a macOS game's app when it turned Keep on.
        if install, !appsAsked, !confirmGameApps(targets.filter(\.game.inApp)) { return }
        // NotProton's rows are switched on in Steam's launch options, which Steam writes over
        // while it is open: the person is offered to quit it first.
        var quitSteam = quitSteamFirst
        if install && !asked {
            switch confirmSteamClosed(targets.filter(usesRows)) {
            case .cancel: return
            case .quit: quitSteam = true
            case .asItIs: break
            }
        }
        busy = true
        Task {
            // `halted`: a Stop was asked, and the fixes after it are not run; `stopped`: one ended
            // stopped, with nothing changed, which the status line says.
            var done = 0, failed = 0, stopped = false, halted = false
            var targets = targets
            // Whether this run quit Steam: "Before you play" offers to open it again.
            var steamQuit = false
            if quitSteam {
                status = "Quitting Steam…"
                if await Self.quitSteam() {
                    steamQuit = true
                    note(install ? "Steam quit, so the rows can be switched on." : "Steam quit, so the launch options can be put back.")
                }
                else if install {
                    // A fix installed from the window only that needs Steam closed is refused by its
                    // installer with Steam open (steam-launch-options.pl: "Quit Steam first"): not run.
                    let refused = targets.filter { GameRowWords.closedSteamOnly($0) && GameRowWords.needsSteamClosed($0.state, note: $0.note) }
                    targets.removeAll { t in refused.contains { $0.id == t.id } }
                    note(GameRowWords.steamStayedOpen(refused: refused.map(\.game.name), others: !targets.isEmpty))
                    if targets.isEmpty {
                        busy = false
                        status = "Steam did not quit: nothing was installed."
                        return
                    }
                } else { note("Steam did not quit: the launch options stay as they are.") }
            }
            // Before you play waits for the whole run: its Open Steam Again, pressed while later fixes
            // still go in, would have their installers find Steam open (F1 25 in a run with others).
            var afterRun: BeforePlay?
            for hit in targets {
                // A Stop ends the run: the fixes after it are not installed either.
                if halted { break }
                done += 1
                let doing = "\(install ? "Installing" : "Removing") \(hit.game.name) (\(done) of \(targets.count))"
                status = doing + "…"
                note(""); note("▸ \(hit.game.name) — \(hit.folder.path)")
                if hit.game.needsPrefix { for p in hit.chosen { note("  into the \(p.label)") } }
                let started = Date()
                if install, hit.game.hasRowWay {
                    note(way(hit) == "plugin" ? "  loaded by NotProton's Game fix row: nothing goes into the game's folder" : "  beside the game, in its folder")
                }
                // Every line of this run, for the row's failure line and What happened.
                let said = Collected()
                // An older build of a fix installed from the window only, whose row says Update: the
                // installer brings MacGameFix's newer parts and keeps what the person chose (FC 27's
                // Live Editor folder is not asked for again).
                let update = install && hit.game.byHand != nil && hit.state == .outdated
                let env = Self.installEnv(hit.game, install: install, update: update, more: more)
                // Its row shows the step, the progress, a wait for another install, and Stop (RunningRow).
                let id = hit.id
                let control = RunControl(onWaiting: { waiting in
                    Task { @MainActor in
                        guard self.running?.id == id else { return }
                        self.running?.waiting = waiting
                        self.running?.lastMove = Date()
                    }
                })
                running = Running(id: id, game: hit.game, install: install, control: control)
                let code = await Fixer.run(hit.game, folder: hit.folder, prefixes: hit.chosen.map(\.path.path),
                                           catalog: resources, install ? [] : ["--restore"],
                                           way: install && hit.game.hasRowWay && (hit.rowCan || hit.crossOver) ? way(hit) : nil,
                                           env: env, control: control,
                                           onProgress: { fraction in
                    Task { @MainActor in
                        self.progress = fraction
                        self.status = doing + ": \(Int(fraction * 100)) %"
                        guard self.running?.id == id else { return }
                        self.running?.fraction = fraction
                        self.running?.lastMove = Date()
                    }
                }) { line in
                    said.add(line)
                    Task { @MainActor in
                        self.note("  " + line)
                        // "[n/m] …": the step the row shows, its progress from nothing again.
                        guard self.running?.id == id, let step = GameRowWords.step(line) else { return }
                        self.running?.step = step
                        self.running?.fraction = nil
                        self.running?.lastMove = Date()
                    }
                }
                await Task.yield()
                progress = nil
                // The window's own flag says the run was stopped, not the exit code.
                if control.stopped { halted = true }
                running = nil
                let long = install && Date().timeIntervalSince(started) >= Self.longInstall
                if let i = hits.firstIndex(where: { $0.id == hit.id }) {
                    var h = await probe(hits[i])
                    // The list may have changed while the installer was asked: found again by its id.
                    guard let j = hits.firstIndex(where: { $0.id == hit.id }) else { continue }
                    // The re-probe is the authority, not the exit code.
                    let took = h.state == .notNeeded || (install ? h.state == .installed
                        : h.state == .absent || (hit.state == .noRecipe && h.state == .noRecipe))
                    // What went wrong, in the installer's words, with its lines behind Show Details…; a
                    // success is already in the state beside it, and in the status line.
                    h.outcome = GameRowWords.failure(said.all, code: code, took: took, install: install, stopped: control.stopped)
                    h.outcomeLines = h.outcome == nil ? nil : said.all
                    h.outcomeStopped = control.stopped && h.outcome != nil
                    // The status line says Stopped only for one that did stop: one that got to its
                    // end all the same is installed.
                    if h.outcomeStopped { stopped = true }
                    if h.outcome != nil && !h.outcomeStopped { failed += 1 }
                    h.selected = false
                    hits[j] = h
                    // The CrossOver tab's Remove Selected lets go of a kept game once its fix is out
                    // (2.1.1): until then the agent's kept loop put back what was removed. Nothing is
                    // declined, so the game is as it was if it goes back to Games.
                    if !install && took && hit.crossOver && isKept(h) { setKept(h, false, decline: false) }
                    // A fix installed from the window only that went in is watched by the agent from
                    // now on, read-only (Agent.byHandPass), and one taken out no longer.
                    if !hit.crossOver && hit.game.byHand != nil {
                        if install && h.state == .installed { recordByHand(h, installed: true) }
                        else if !install && took { recordByHand(h, installed: false) }
                    }
                    // What to do before playing, after an install that worked (MGVF-BY-HAND-AFTER): FC 27's
                    // first Play, F9 and squads, and the warning, which only the log had. It takes
                    // seconds, so no notification ever said it.
                    if install, took, h.outcome == nil, let title = hit.game.byHandAfter {
                        let after = GameRowWords.afterInstalled(said.all)
                        if !after.isEmpty {
                            afterRun = BeforePlay(game: hit.game.name, title: title, lines: after, steamQuit: steamQuit)
                        }
                    }
                    // Minutes went by: said where the user is now, the window may be closed or behind.
                    // It is given a second: the window may be closed and waiting on this to quit, and
                    // a question about notifications nobody answers must not hold it.
                    // Not after a Stop: the person was there to ask for it.
                    if long && !h.outcomeStopped {
                        let name = hit.game.name, failure = h.outcome
                        Task.detached {
                            await Notifier.say(name, failure ?? "The fix is installed: the game is ready to play.")
                        }
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                }
            }
            busy = false
            status = stopped ? GameRowWords.stoppedLine
                : failed == 0 ? "Done: \(done) game(s)." : "Done, \(failed) of \(done) need attention."
            if let afterRun { beforePlay = afterRun }
        }
    }

    /// What an installer run from the window gets in its environment besides Fixer.run's: `more`
    /// (the folder the person chose), MGVF_UPDATE=1 for an Update of a fix installed from the window
    /// only, and, for one that takes a folder of the person's (MGVF-BY-HAND-FOLDER) and was given
    /// none, "keep": the folder in use stays, and its installer never opens a folder chooser of its
    /// own from the window (FC 27's osascript, which could open behind it).
    nonisolated static func installEnv(_ game: Game, install: Bool, update: Bool, more: [String: String]) -> [String: String] {
        var env = more
        if update { env["MGVF_UPDATE"] = "1" }
        if install, let folder = game.byHandFolder, env[folder.variable] == nil { env[folder.variable] = "keep" }
        return env
    }

    /// A fix installed from the window only, recorded for the agent after an install that worked
    /// (AutoSettings.byHandInstalled) with its folder and prefix, or taken out after a removal.
    func recordByHand(_ hit: Hit, installed: Bool) {
        settings.byHandInstalled.removeAll { $0.key == hit.key }
        if installed { settings.byHandInstalled.append(Self.byHandRecord(hit)) }
        saveSettings()
        refreshEvents()
    }
    nonisolated static func byHandRecord(_ hit: Hit) -> KeptGame {
        KeptGame(name: hit.game.name, folder: hit.folder.path,
                 prefixes: hit.game.needsPrefix ? hit.chosen.map(\.path.path) : [])
    }

    /// The fixes installed from the window only that a look finds in place and that are not recorded
    /// for the agent: those installed before the agent watched such fixes (before 2026-12-09), so that
    /// Ori's shaders compiled then are watched too. Recorded at each Scan (Model.scan).
    nonisolated static func byHandToWatch(_ recorded: [KeptGame], hits: [Hit]) -> [KeptGame] {
        let known = Set(recorded.map(\.key))
        return hits.filter { !$0.crossOver && $0.game.byHand != nil && $0.state == .installed && !known.contains($0.key) }
            .map(byHandRecord)
    }

    /// Stop under a row whose fix is being installed: the installer gets a TERM and the row says
    /// "Stopping…" until it ends; only where its catalog says the step can stop (GameRowWords.canStop).
    func stopInstall() {
        guard let r = running, r.install, !r.waiting, !r.stopping, GameRowWords.canStop(r.game, step: r.step) else { return }
        running?.stopping = true
        r.control.stop()
    }

    /// What moves a fix that is in place the other way (movesWay), as the window says it
    /// (GameRowWords.whatMoves).
    func whatMoves(_ hit: Hit) -> String? {
        GameRowWords.whatMoves(hit, entry: gameFixesInstalled, agentOn: agentOn, kept: isKept(hit), declined: isDeclined(hit))
    }

    /// The Game fixes entry as the window sees it: the agent records it (gameFixes) at its first pass
    /// on a Mac from before the setting, and Improvements shows only Remove while it is in place.
    var gameFixesInstalled: Bool {
        let entry = plugins?.first { $0.id == GameFixesAhead.id }?.state
        return settings.gameFixes == true || entry == .inPlace || entry == .behind
    }

    /// What happens next to a NotProton game's fix that goes in by itself (GameRowWords.next). It
    /// reads Keep from the settings, so it changes as soon as Keep is switched on or off.
    func nextLine(_ hit: Hit) -> GameRowWords.Line? {
        GameRowWords.next(hit, entry: gameFixesInstalled, agentOn: agentOn, kept: isKept(hit),
                          declined: settings.keepDeclined.contains(hit.key))
    }

    /// Whether a NotProton game's Keep switch reads on (GameRowWords.keepOn): kept, or one the agent
    /// takes up at its next pass.
    func keepOn(_ hit: Hit) -> Bool {
        GameRowWords.keepOn(hit, entry: gameFixesInstalled, agentOn: agentOn, kept: isKept(hit), declined: isDeclined(hit))
    }

    /// The Keep switch of a NotProton game, turned on or off (the user, 2026-12-14). On keeps the
    /// game (setKept), which a switch that reads on for the agent already is, unless it is not
    /// stored yet. Off takes a fix in place out, through Remove Fix… and its one alert
    /// (removeByItself), which turns Keep off once the person says Remove; with nothing it can
    /// take out, Keep just goes off and stays off (declined). On Cancel, or when the removal is
    /// refused (a game running), the switch reads on again.
    func setKeepSwitch(_ hit: Hit, _ on: Bool) {
        if on {
            if !isKept(hit) { setKept(hit, true) }
        } else if GameRowWords.removableByItself(hit) {
            removeByItself(hit)
        } else {
            setKept(hit, false)
        }
        objectWillChange.send()
    }

    /// The button of a row installed from the window only: that game alone. What the installer would
    /// refuse at once is said first, before anything is asked (the user, 2026-12-09: nobody should
    /// click and think something is broken): the game running, any game running for a fix that
    /// changes the launch options, too little free space (MGVF-BY-HAND-SPACE). Then the catalog's
    /// alert (MGVF-BY-HAND-ASK), which says what it takes and, where Steam quits first, says that
    /// too; then the person's folder, with the window's own panel (MGVF-BY-HAND-FOLDER). Update asks
    /// nothing: MacGameFix's newer parts go in and the folder in use stays.
    /// A fix that goes in by itself takes the same way from its own button (GameRowWords.button)
    /// and, installed, from Install Again in the context menu (`again`): its catalog has no alert or
    /// folder, so only the running game, the free space and Steam are looked at, as apply does.
    /// `now`: Install Now (Model.installNow), whose Keep it turned on already.
    func installByHand(_ hit: Hit, again: Bool = false, now: Bool = false) {
        guard !busy, GameRowWords.button(hit) != nil || (again && GameRowWords.installAgain(hit))
                || (now && GameRowWords.installNow(hit, declined: true)) else { return }
        let game = hit.game
        if isRunning(game) {
            plainAlert(GameRowWords.closeFirst(game), GameRowWords.closeFirstText)
            return
        }
        let steam = usesRows(hit) ? steamAsk([hit], install: true) : .none
        if steam == .gameRunning { gameRunningAlert(install: true); return }
        if let need = game.byHandSpace,
           let text = GameRowWords.space(need, available: Self.freeSpace(under: need.under)) {
            plainAlert("Not enough free space", text)
            return
        }
        let update = hit.state == .outdated
        let quits = steam == .quitOrCancel
        // A repair of one that takes a folder, whose copy is still there: it can keep that copy, as
        // the installer's own chooser let Cancel do until 2026-12-09.
        let keeps = GameRowWords.keepsFolder(game, state: hit.state, note: hit.note)
        var keep = false
        // A catalog without the alert's line: Steam is asked about by apply, as before.
        var asked = false
        if !update, let ask = GameRowWords.ask(game, quitsSteam: quits, keeps: keeps) {
            let alert = NSAlert()
            alert.messageText = ask.title
            alert.informativeText = ask.text
            for title in ask.buttons { alert.addButton(withTitle: title) }
            let answer = alert.runModal()
            let index = answer.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            let chosen = ask.buttons.indices.contains(index) ? ask.buttons[index] : "Cancel"
            if chosen == GameRowWords.keepInUse { keep = true }
            else if chosen == "Special Instructions" { instructionsAsked = game; return }
            else if chosen == "Cancel" { return }
            asked = true
        }
        var env: [String: String] = [:]
        if let folder = game.byHandFolder {
            if update || keep { env[folder.variable] = "keep" }
            else {
                guard let chosen = chooseFolder(folder, for: game) else { return }
                env[folder.variable] = chosen.path
            }
        }
        apply(install: true, only: [hit], quitSteamFirst: asked && quits, again: true, asked: asked, appsAsked: now, env: env)
    }

    /// The folder a fix installed from the window only takes, from the window's own panel, opened
    /// where the person last chose one; checked as its installer checks it, and asked again when it
    /// is not the one. Nil when the person cancels: nothing runs and the row stays as it was.
    private func chooseFolder(_ folder: ByHandFolder, for game: Game) -> URL? {
        var start = settings.chosenFolders[game.name].map { URL(fileURLWithPath: $0, isDirectory: true) }
        while true {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = "Use This Folder"
            panel.message = folder.prompt
            if let start, FileManager.default.fileExists(atPath: start.path) { panel.directoryURL = start }
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            start = url
            settings.chosenFolders[game.name] = url.path
            saveSettings()
            if let found = folder.find(in: url) { return found }
            let alert = NSAlert()
            alert.messageText = "Not the right folder"
            alert.informativeText = GameRowWords.notTheFolder(folder)
            alert.addButton(withTitle: "Choose Again…")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        }
    }

    /// An alert with one button, OK.
    private func plainAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// The free space of the volume a folder under the home is on, in bytes, as df counts it (what
    /// cannot be purged): the installer measures so too. The folder may not be there yet.
    nonisolated static func freeSpace(under path: String) -> Int64 {
        var url = Paths.home.appendingPathComponent(path)
        while !FileManager.default.fileExists(atPath: url.path) && url.path != "/" { url.deleteLastPathComponent() }
        let free = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity
        return free.map(Int64.init) ?? Int64.max
    }

    /// Remove Fix… in the row's context menu of a fix installed from the window only: what stays
    /// behind is said first (MGVF-BY-HAND-REMOVE), and Steam is quit first where the fix changed the
    /// game's launch options, which Steam writes over while it is open.
    func removeByHand(_ hit: Hit) {
        guard !busy, GameRowWords.removable(hit) else { return }
        let ask = usesRows(hit) ? steamAsk([hit], install: false) : .none
        if ask == .gameRunning { gameRunningAlert(install: false); return }
        let alert = NSAlert()
        alert.messageText = "Remove the fix?"
        alert.informativeText = GameRowWords.removeText(hit.game)
            + (ask == .quitOrCancel ? " Steam quits first: it rewrites the game's launch options." : "")
        for title in ask == .quitOrCancel ? GameRowWords.steamButtons(ask, install: false) : ["Remove", "Cancel"] {
            alert.addButton(withTitle: title)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        apply(install: false, only: [hit], quitSteamFirst: ask == .quitOrCancel)
    }

    /// Remove Fix… for a fix that goes in by itself (GameRowWords.removableByItself): as removeByHand,
    /// with a running game asked about first whatever the fix, since its installer refuses then, and
    /// Steam quit first where the fix is in NotProton's rows. Its Keep goes off (declined) before the
    /// fix comes out, so the agent's next pass does not put it back.
    func removeByItself(_ hit: Hit) {
        guard !busy, GameRowWords.removableByItself(hit) else { return }
        // A macOS game's own app, open, is refused by its installer as a Wine game is.
        if isRunning(hit.game) {
            plainAlert(GameRowWords.closeFirst(hit.game), GameRowWords.closeFirstText)
            return
        }
        let names = Self.processes()
        let game = names.contains { $0.hasSuffix("/wineserver") || $0.contains("wineserver") }
        let ask = GameRowWords.steamAsk(hand: [(state: hit.state, note: hit.note)], others: 0, install: false,
                                        steamOpen: usesRows(hit) && Self.steamOpen(names), gameRunning: game)
        if ask == .gameRunning { gameRunningAlert(install: false); return }
        let alert = NSAlert()
        alert.messageText = "Remove the fix?"
        alert.informativeText = GameRowWords.removeByItselfText(hit)
            + (ask == .quitOrCancel ? " Steam quits first: it rewrites the game's launch options." : "")
        for title in ask == .quitOrCancel ? GameRowWords.steamButtons(ask, install: false) : ["Remove", "Cancel"] {
            alert.addButton(withTitle: title)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        setKept(hit, false)
        apply(install: false, only: [hit], quitSteamFirst: ask == .quitOrCancel)
    }

    /// Install Now for a fix that goes in by itself and is out (GameRowWords.installNow): Keep on,
    /// then the same way as Install Again.
    /// Keep goes on first: a Cancel at Steam's question leaves the fix to the agent's next pass,
    /// which is what Keep on asks for.
    func installNow(_ hit: Hit) {
        guard !busy, GameRowWords.installNow(hit, declined: isDeclined(hit)) else { return }
        setKept(hit, true)
        guard isKept(hit) else { return }
        installByHand(hit, again: true, now: true)
    }

    /// Whether the person turned this game's Keep off (AutoSettings.keepDeclined).
    func isDeclined(_ hit: Hit) -> Bool { settings.keepDeclined.contains(hit.key) }

    /// Whether Install would move this installed fix to the other way the person chose.
    func movesWay(_ hit: Hit) -> Bool { GameRowWords.movesWay(hit) }

    /// Whether installing this fix puts rows into NotProton: one loaded by the "Game fix"
    /// row, or a prefix fix with rows going into a prefix NotProton keeps.
    func usesRows(_ hit: Hit) -> Bool {
        if hit.game.hasRowWay { return way(hit) == "plugin" }
        return hit.game.hasRows && hit.chosen.contains { $0.kind == .steamPlay }
    }

    nonisolated private static func processes() -> [String] {
        NotProtonPlugins.command("/bin/ps", ["-axo", "comm="], [:]).1.split(separator: "\n").map(String.init)
    }
    nonisolated private static func steamOpen(_ names: [String]) -> Bool {
        names.contains { $0.hasSuffix("/steam_osx") || $0.contains("/Steam.app/Contents/MacOS/steam") }
    }

    private enum SteamAnswer { case quit, asItIs, cancel }

    /// What to ask about Steam for these fixes (GameRowWords.steamAsk), from the processes running.
    private func steamAsk(_ hits: [Hit], install: Bool) -> GameRowWords.SteamAsk {
        guard !hits.isEmpty else { return .none }
        let names = Self.processes()
        let game = names.contains { $0.hasSuffix("/wineserver") || $0.contains("wineserver") }
        let hand = hits.filter(GameRowWords.closedSteamOnly).map { (state: $0.state, note: $0.note) }
        return GameRowWords.steamAsk(hand: hand, others: hits.count - hand.count, install: install,
                                     steamOpen: Self.steamOpen(names), gameRunning: game)
    }

    /// A fix installed from the window only cannot go in or out while a game runs: its installer
    /// refuses, and Steam cannot be quit under the game.
    private func gameRunningAlert(install: Bool) {
        let alert = NSAlert()
        alert.messageText = "A game is running"
        alert.informativeText = GameRowWords.gameRunningText(install: install)
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// With Steam open and a fix that puts rows into NotProton to install: quit Steam first,
    /// install with the rows left off, or not at all. Steam is not quit under a running game.
    /// A fix installed from the window only is never offered "Install with Steam Open": its installer
    /// refuses then. A first install of one quits Steam or does nothing, and one in place again goes
    /// in with Steam open (GameRowWords.needsSteamClosed).
    private func confirmSteamClosed(_ hits: [Hit]) -> SteamAnswer {
        let ask = steamAsk(hits, install: true)
        switch ask {
        case .none: return .asItIs
        case .gameRunning: gameRunningAlert(install: true); return .cancel
        default: break
        }
        let alert = NSAlert()
        alert.messageText = "Steam is open"
        let what = hits.count == 1 ? "\(hits[0].game.name)'s fix" : "These fixes"
        let are = hits.count == 1 ? "is" : "are"
        if ask == .quitOrCancel {
            alert.informativeText = (hits.count == 1 ? what + " changes" : "These fixes change")
                + " the game's launch options. Steam quits first: it rewrites them while it is open."
            for title in GameRowWords.steamButtons(ask, install: true) { alert.addButton(withTitle: title) }
            return alert.runModal() == .alertFirstButtonReturn ? .quit : .cancel
        }
        let game = ask == .runningInstall
        alert.informativeText = what + " \(are) switched on in the game's launch options, which Steam "
            + "writes over while it is open. "
            + (game ? "A game is running, so Steam is left open: the files go in now and the fix stays off until you "
                    + "install again with Steam closed, or switch its row on in the game's Compatibility page."
                    : "Quit Steam and the fix is switched on now. With Steam left open the files go in and the fix stays "
                    + "off until you switch its row on in the game's Compatibility page.")
        for title in GameRowWords.steamButtons(ask, install: true) { alert.addButton(withTitle: title) }
        let answer = alert.runModal()
        if game { return answer == .alertFirstButtonReturn ? .asItIs : .cancel }
        switch answer {
        case .alertFirstButtonReturn: return .quit
        case .alertSecondButtonReturn: return .asItIs
        default: return .cancel
        }
    }

    /// Asks Steam to quit, as its own Quit does, and waits until its process is gone: true
    /// when it is, within 45 seconds.
    private static func quitSteam() async -> Bool {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam") { app.terminate() }
        for _ in 0..<90 {
            if !steamOpen(await Task.detached { processes() }.value) { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    /// A fix that changes a macOS game's own app is asked about first, as a
    /// CrossOver app is in Improvements: it signs the app again. Keep asks too,
    /// since the agent then does it in the background.
    private func confirmGameApps(_ hits: [Hit], keep: Bool = false) -> Bool {
        guard !hits.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = hits.count == 1 ? "Change \(hits[0].game.name)'s app?" : "Change \(hits.count) games' apps?"
        alert.informativeText = (hits.count == 1
            ? "MacGameFix writes the recipe's bytes into its executable and signs it again ad hoc, so the developer's "
                + "signature no longer covers the executable."
            : "MacGameFix writes the recipe's bytes into the executables of "
                + ListFormatter.localizedString(byJoining: hits.map(\.game.name))
                + " and signs each again ad hoc, so the developers' signatures no longer cover them.")
            + " macOS may ask you to allow MacGameFix under App Management. Remove puts the original back from the "
            + "copy MacGameFix keeps."
            + (keep ? " With Keep on, the agent does this in the background whenever the fix is missing, after a game "
                + "update too, without asking again." : "")
        alert.addButton(withTitle: keep ? "Keep" : "Install")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

// MARK: - Wine modules

/// One improvement in one CrossOver, with what its installer says.
struct EngineRow: Identifiable {
    let target: EngineTarget
    let part: EnginePart
    var state: EngineState = .unknown
    /// The improvement no longer goes into this CrossOver, and an update only takes out what an
    /// earlier install put there (Engine.statusDetail).
    var leaving = false
    /// Files of the improvement an earlier install put here are still in it, and nothing puts them
    /// in any more: only Take Out (--restore) takes them out (Engine.statusDetail).
    var left = false
    /// What the last install or removal left, when it needs the user.
    var outcome: String?

    var id: String { "\(part.rawValue)|\(target.id)" }
}

extension Model {
    /// Whether the agent keeps this improvement in this CrossOver.
    func engineKept(_ row: EngineRow) -> Bool { settings.kept(row.part, row.target.key) }

    /// Whether the agent keeps the improvement there from now on. Its switch in
    /// Improvements sets this and also installs or removes it (setEngineOn).
    func setEngineKept(_ row: EngineRow, _ on: Bool) {
        settings.setKept(row.part, row.target.key, on)
        saveSettings()
        objectWillChange.send()
    }

    /// The rows of one improvement, in the order the CrossOvers were found.
    func engineRows(_ part: EnginePart) -> [EngineRow] { engineRows.filter { $0.part == part } }

    /// Only a CrossOver there are modules for, of its exact build and Wine, can be turned on.
    func engineSelectable(_ row: EngineRow) -> Bool { row.state != .noModules && row.state != .unknown }
    /// Whether this CrossOver's modules are only kept (engine/support.json), not maintained.
    func engineOnlyKept(_ target: EngineTarget) -> Bool { engineBuilds.first { $0.build == target.build }?.kept(for: target) ?? false }
    /// Why MacGameFix keeps nothing up any more in this CrossOver app, or nil (Engine.notKeptUp).
    func engineNotKeptUp(_ target: EngineTarget) -> String? { Engine.notKeptUp(target, builds: engineBuilds, among: engineTargets) }
    /// Every CrossOver listed, once.
    var engineTargets: [EngineTarget] { engineRows.filter { $0.part == .controls }.map(\.target) }

    /// Take Out asks first, saying what the player loses: CrossOver's own files go back, and with them
    /// what MacGameFix's files did in games played with that CrossOver.
    func engineConfirmTakeOut(_ target: EngineTarget) {
        let parts = Set(engineRows.filter { $0.target.id == target.id && $0.left }.map(\.part))
        guard !parts.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Take MacGameFix's files out of \(target.name)?"
        var said = "CrossOver's own files go back in."
        if parts.contains(.controls) {
            said += " In games you play with \(target.name), your DualSense loses haptics, adaptive triggers, "
                + "Bluetooth as a cable and XInput vibration."
        }
        if parts.contains(.rosetta) {
            said += " Copy protection under Rosetta, which an earlier MacGameFix also put there, goes too: "
                + "a game that needed it may no longer start with \(target.name)."
        }
        if target.app != nil {
            said += " macOS may ask you to allow MacGameFix under App Management, and the app is signed again ad hoc."
        }
        alert.informativeText = said
        alert.addButton(withTitle: "Take Out")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        engineTakeOut(target)
    }

    /// Take Out, on a CrossOver MacGameFix no longer puts anything into: CrossOver's own files back
    /// in place of everything of ours an earlier install left there, each improvement's, and none of
    /// them kept there any more. Only on the user's click: nothing is taken out of a CrossOver app
    /// unasked (the user, 2026-12-08).
    func engineTakeOut(_ target: EngineTarget) {
        let rows = engineRows.filter { $0.target.id == target.id && $0.left }
        guard !rows.isEmpty else { return }
        for row in rows { settings.forget(row.part, row.target.key) }
        saveSettings()
        objectWillChange.send()
        engineBatch(rows, install: false)
    }
    /// A state as a report words it: a CrossOver that is no longer maintained says so.
    func engineStateLine(_ row: EngineRow) -> String {
        engineOnlyKept(row.target) ? "\(row.state.label), \(Engine.keptNote.lowercased())" : row.state.label
    }

    /// An improvement's switch is the action: on installs it into that CrossOver and
    /// keeps it there, off puts CrossOver's own files back and leaves it alone. A
    /// CrossOver app is asked about first, since it changes the app.
    func setEngineOn(_ row: EngineRow, _ on: Bool) {
        if on, row.target.app != nil, !confirmApp([row]) { objectWillChange.send(); return }
        setEngineKept(row, on)
        engineBatch([row], install: on)
    }

    /// The improvements a game's fix needs that are in no CrossOver: the Games tab says so beside it.
    /// Unknown until the CrossOvers have been looked at.
    func missingImprovements(_ game: Game) -> [EnginePart] {
        guard !engineRows.isEmpty else { return [] }
        return game.neededParts.filter { part in
            EnginePart.offered.contains(part) && !engineRows(part).contains { [.installed, .outdated].contains($0.state) }
        }
    }

    /// All, or None, for one improvement: every CrossOver it is available for, after one question.
    func setAllEngine(_ part: EnginePart, _ on: Bool) {
        let rows = engineRows(part).filter { engineSelectable($0) && engineKept($0) != on }
        guard !rows.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = on ? "Install \(part.title) into \(rows.count) CrossOver install(s)?"
            : "Remove \(part.title) from \(rows.count) CrossOver install(s)?"
        alert.informativeText = rows.map(\.target.name).joined(separator: "\n")
        alert.addButton(withTitle: on ? "Install" : "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if on, rows.contains(where: { $0.target.app != nil }), !confirmApp(rows.filter { $0.target.app != nil }) { return }
        for row in rows { setEngineKept(row, on) }
        engineBatch(rows, install: on)
    }

    private func confirmApp(_ rows: [EngineRow]) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Change CrossOver itself?"
        alert.informativeText = "MacGameFix puts " + ListFormatter.localizedString(byJoining: Array(Set(rows.map(\.part.title))).sorted())
            + " into " + Array(Set(rows.map(\.target.name))).sorted().joined(separator: ", ")
            + ". macOS asks you to allow MacGameFix under App Management, and the app is signed again ad hoc, "
            + "so CodeWeavers' signature no longer covers it. Turning it off puts CrossOver's own files back."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Whether macOS lets MacGameFix change this CrossOver's files: App
    /// Management, for a CrossOver app; a runner is not an app and needs none.
    /// The asking is a write, an empty file made and removed beside the modules,
    /// which also puts MacGameFix in System Settings' list when it is refused.
    nonisolated static func mayChange(_ target: EngineTarget) -> Bool {
        guard target.app != nil else { return true }
        let probe = target.root.appendingPathComponent("lib/wine/.macgamefix-access")
        guard FileManager.default.createFile(atPath: probe.path, contents: Data()) else { return false }
        try? FileManager.default.removeItem(at: probe)
        return true
    }

    /// The rows macOS lets this app change. A refused write makes macOS show its
    /// own notification, so nothing more is asked here: a CrossOver app it refused
    /// is kept in appManagementBlocked, for the Improvements tab's notice.
    func allowedToChange(_ rows: [EngineRow]) -> [EngineRow] {
        // A CrossOver has a row for each improvement: it is asked once, and named once.
        var may: [String: Bool] = [:]
        for row in rows where may[row.target.root.path] == nil { may[row.target.root.path] = Model.mayChange(row.target) }
        let blocked = rows.filter { may[$0.target.root.path] == false }
        appManagementBlocked = Model.blockedNames(before: appManagementBlocked, checked: rows.map(\.target.name),
                                                  refused: blocked.map(\.target.name))
        return rows.filter { row in !blocked.contains { $0.id == row.id } }
    }

    /// The notice's CrossOvers after a check: those refused before and not looked at now, then
    /// those refused now, each once and in that order.
    nonisolated static func blockedNames(before: [String], checked: [String], refused: [String]) -> [String] {
        var names: [String] = []
        for name in before.filter({ !checked.contains($0) }) + refused where !names.contains(name) { names.append(name) }
        return names
    }

    /// Check Again: each CrossOver app an improvement is kept in, or that was refused.
    func checkAppManagement() {
        _ = allowedToChange(engineRows.filter {
            $0.target.app != nil && (engineKept($0) || appManagementBlocked.contains($0.target.name))
        })
    }

    func openAppManagement() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Installs into, or removes from, each of these CrossOver installs in turn.
    func engineBatch(_ rows: [EngineRow], install: Bool) {
        guard !busy, !rows.isEmpty else { return }
        let allowed = allowedToChange(rows)
        let refused = Array(Set(rows.filter { row in !allowed.contains { $0.id == row.id } }.map(\.target.name))).sorted()
        let needs = refused.isEmpty ? "" : " " + ListFormatter.localizedString(byJoining: refused)
            + " " + (refused.count == 1 ? "needs" : "need") + " App Management: see Improvements."
        guard !allowed.isEmpty else { status = needs.trimmingCharacters(in: .whitespaces); return }
        let rows = allowed
        busy = true
        Task {
            var failed = 0
            for (n, row) in rows.enumerated() {
                status = "\(install ? "Installing \(row.part.title) into" : "Removing \(row.part.title) from") \(row.target.name)"
                    + (rows.count > 1 ? " (\(n + 1) of \(rows.count))…" : "…")
                note(""); note("▸ \(row.part.title) — \(row.target.name) — \(row.target.root.path)")
                let code = await Engine.run(row.target, part: row.part, catalog: modulesDir, install ? [] : ["--restore"]) { line in
                    Task { @MainActor in self.note("  " + line) }
                }
                await Task.yield()
                // As with the games, the state asked afterwards is the authority.
                let (state, leaving, left) = await Engine.statusDetail(row.target, part: row.part, catalog: modulesDir)
                // An update of a NotProton runner the modules no longer go into takes out what an
                // earlier install put there: nothing of the improvement is left for it, and that
                // is the update done, not a failure. The runner then leaves the list.
                let retired = install && code == 0 && state == .noModules && row.target.app == nil
                if retired { settings.forget(row.part, row.target.key); saveSettings() }
                // Taken out of a CrossOver MacGameFix has no modules for: nothing of ours is left there.
                let took = install ? state == .installed || retired : state == .absent || (state == .noModules && !left)
                if let i = engineRows.firstIndex(where: { $0.id == row.id }) {
                    engineRows[i].state = state
                    engineRows[i].leaving = leaving
                    engineRows[i].left = left
                    engineRows[i].outcome = code == 0 && took ? nil : "Failed — see the log in Settings"
                }
                if code != 0 || !took { failed += 1 }
            }
            busy = false
            status = (failed == 0 ? "Done." : "\(failed) of \(rows.count) need attention — see the log in Settings.") + needs
        }
    }

    // MARK: The controllers

    /// The Game Feel tab is there while something reads its options: a CrossOver with the Wine
    /// modules that do, those that carry winebus.so (an older build of them reads them too, so a
    /// new build of the modules does not hide the tab), or NotProton with the DualSense
    /// controllers plugin, whose library reads the same files. Until 2.0.1 only the first
    /// counted, and whoever plays on NotProton alone never saw the tab.
    var padAvailable: Bool {
        engineRows(.controls).contains { row in
            [.installed, .outdated].contains(row.state) && (engineBuilds.first { $0.build == row.target.build }?.files.keys
                .contains { $0.hasSuffix("unix/winebus.so") } ?? false)
        } || Self.padPlugin(plugins)
    }

    /// Whether NotProton has the DualSense controllers plugin: in place, or installed and waiting
    /// for the next pass to bring it up to date.
    nonisolated static func padPlugin(_ plugins: [(id: String, label: String, state: NotProtonPlugins.State)]?) -> Bool {
        plugins?.contains { $0.id == RowsByGame.controls && [.inPlace, .behind].contains($0.state) } ?? false
    }

    /// The first time something that reads them is in, the options start as they were
    /// measured; after that they are written once a launch, so the files carry this version's
    /// keys and suggested settings. Asked after each look at CrossOver and at the plugins,
    /// whichever comes first.
    private func writePadOnce() {
        guard padAvailable, !padWritten else { return }
        padWritten = true
        let fresh = !PadStore.exists
        setPad { if fresh { $0 = PadStore() } }
    }

    /// The Steam games on this Mac, and what the modules logged since the last look.
    func scanPad() {
        let extra = extraFolders
        Task {
            let games = await Task.detached { () -> [InstalledGame] in
                // Which game each exe is, for the modules in a CrossOver bottle.
                PadExes.keep()
                return SteamGames.installed(extra: extra)
            }.value
            padGames = games
            var store = PadStore.exists ? PadStore.load() : pad
            if store.absorbLog(names: { Dictionary(games.map { ($0.appid, $0.name) }, uniquingKeysWith: { a, _ in a }) }) {
                store.save()
            }
            pad = store
            // What the store says of each game decides its XInput by default.
            if padAvailable, await store.learnStore(games) {
                var fresh = PadStore.load()
                for (appid, game) in store.games where game.dualSense != nil || game.storeUnknown {
                    var entry = fresh.games[appid] ?? PadGame(name: game.name)
                    entry.dualSense = game.dualSense
                    entry.storeUnknown = game.storeUnknown
                    fresh.games[appid] = entry
                }
                fresh.save()
                fresh.writeConfig(presets: padPresets)
                pad = fresh
            }
        }
    }

    /// A change to the options: kept, and written for the modules at once. It
    /// starts from pad.json as it is, since the agent adds what it reads of the log.
    func setPad(log: String? = nil, _ change: (inout PadStore) -> Void) {
        if let log { WindowLog.shared.note(log) }
        var store = PadStore.exists ? PadStore.load() : pad
        change(&store)
        store.save()
        store.writeConfig(presets: padPresets)
        pad = store
    }

    /// The modules' diagnostics for one game, for a report.
    func setPadDiagnose(_ game: InstalledGame, _ on: Bool) {
        setPad(log: "\(game.name) — Game Feel diagnostics " + (on ? "on" : "off")) { store in
            var entry = store.games[game.appid] ?? PadGame(name: game.name)
            entry.name = game.name
            entry.diagnose = on
            store.games[game.appid] = entry.isEmpty ? nil : entry
        }
    }

    /// One game's report, saved where the user chooses, and a new issue opened
    /// with the template it belongs to, for the user to attach it.
    func padReport(_ game: InstalledGame) {
        guard savePadReport(game, as: "MacGameFix report") else { return }
        if let link = Issue.new(template: "controller.yml",
                                ["title": "[Controller] \(game.name)",
                                 "game": "\(game.name) (\(SteamGames.label(game.appid)))"]) {
            NSWorkspace.shared.open(link)
        }
    }

    /// The same report, and the settings form opened with the game's settings in
    /// it, for settings that felt right to become a game's suggested ones.
    func padShare(_ game: InstalledGame) {
        guard savePadReport(game, as: "MacGameFix settings") else { return }
        let store = PadStore.exists ? PadStore.load() : pad
        if let link = store.shareIssue(appid: game.appid, name: game.name, presets: padPresets) {
            NSWorkspace.shared.open(link)
        }
    }

    /// The same report, and the form for a game that vibrates opened with the pad, the
    /// connection and the identity the modules saw last and the library the game's folder
    /// shows, for the list of games played for vibration.
    func padVibrates(_ game: InstalledGame) {
        guard savePadReport(game, as: "MacGameFix vibration report") else { return }
        let store = PadStore.exists ? PadStore.load() : pad
        let presets = padPresets, extra = extraFolders
        let log = (try? String(contentsOf: PadStore.log, encoding: .utf8)) ?? ""
        Task {
            let library = await Task.detached {
                ProbeGames.all(extra: extra).first { $0.appid == game.appid }.flatMap { Probe.look($0).padLibrary }
            }.value
            if let link = store.vibratesIssue(appid: game.appid, name: game.name, presets: presets,
                                              library: library, log: log) {
                NSWorkspace.shared.open(link)
            }
        }
    }

    /// Saves a game's report where the user chooses and shows it in the Finder;
    /// false if the user cancels or it could not be written.
    private func savePadReport(_ game: InstalledGame, as kind: String) -> Bool {
        let store = PadStore.exists ? PadStore.load() : pad
        let text = store.report(appid: game.appid, name: game.name, presets: padPresets,
                                engines: engineRows.map { ("\($0.target.name) — \($0.part.short)", $0.target.build, engineStateLine($0)) })
        return saveReport(text, as: kind, for: game.name)
    }

    private func saveReport(_ text: String, as kind: String, for name: String) -> Bool {
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: " ")
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(kind) - \(safe) - \(day).md"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
            note("The report could not be saved: \(error.localizedDescription)")
            return false
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    // MARK: The Report tab

    /// Every Steam game's folder, looked for again, with the fix the catalog has for it.
    func scanProbe() {
        let extra = extraFolders
        Task {
            let (games, fixes, hidden) = await Task.detached { () -> ([ProbeGame], [String: String], [String: String]) in
                let games = ProbeGames.all(extra: extra)
                let catalog = Catalog.fixes(in: Catalog.active().dir)
                var fixes: [String: String] = [:], hidden: [String: String] = [:]
                for game in games {
                    guard let fix = Catalog.fix(at: game.folder, in: catalog) else { continue }
                    if fix.hidden { hidden[game.id] = fix.name } else { fixes[game.id] = fix.name }
                }
                return (games, fixes, hidden)
            }.value
            probeGames = games
            probeFixes = fixes
            probeHiddenFixes = hidden
            await readLaunchRows(games.map(\.appid))
        }
    }

    /// A game's report, saved where the user chooses, and the issue form for a game
    /// that does not work opened with the game and what goes wrong in it.
    func probeReport(_ game: ProbeGame, symptom: ProbeSymptom, findings: ProbeFindings) {
        let engines = engineRows.map { ("\($0.target.name) — \($0.part.short)", $0.target.build, engineStateLine($0)) }
        let log = (try? String(contentsOf: PadStore.log, encoding: .utf8)) ?? ""
        let padLines = log.split(separator: "\n").map(String.init).filter { $0.contains(" game=\(game.appid) ") }
        let text = Probe.report(game, symptom: symptom.rawValue, findings: findings, fix: probeFixes[game.id],
                                hiddenFix: probeHiddenFixes[game.id],
                                engines: engines, padLines: padLines, rows: launchRows[game.appid],
                                fixState: Probe.fixState(hits.first { gameKey($0.folder, $0.game.name) == gameKey(game.folder, $0.game.name) }))
        guard saveReport(text, as: "MacGameFix game report", for: game.name) else { return }
        if let link = Issue.new(template: "game-report.yml",
                                ["title": "[Game] \(game.name)",
                                 "game": "\(game.name) (\(SteamGames.label(game.appid)))",
                                 "what": symptom.rawValue + ". "]) {
            NSWorkspace.shared.open(link)
        }
    }

    // MARK: A fix's report, from Games

    /// The row It Works… or Works Without the Fix… under the CrossOver tab's table acts on: one
    /// game selected, its fix installed, or not installed, as the row last read it.
    func fixReportHit(_ kind: FixReport.Kind) -> Hit? {
        FixReport.target(selected, kind: kind)
    }

    /// It Works… or Works Without the Fix… from a row's menus in Games, for that row, with no
    /// selecting first (2.1.1): the same rule as the buttons (GameRowWords.canReport), on the row as
    /// the window last read it.
    func fixReport(_ kind: FixReport.Kind, for row: Hit) {
        guard let hit = hits.first(where: { $0.id == row.id }), GameRowWords.canReport(hit, kind) else { return }
        makeFixReport(kind, hit)
    }

    /// The game's fix report, saved where the user chooses, and the form for a fix
    /// that works, or for a game that works without it, opened with what the report
    /// read filled in. Its installer is asked again first: a game update that took
    /// the fix away, or the agent putting it back, does not show in the row until
    /// the next scan, and the report and the form would then say the other state.
    func fixReport(_ kind: FixReport.Kind) {
        guard let hit = fixReportHit(kind) else { return }
        makeFixReport(kind, hit)
    }

    private func makeFixReport(_ kind: FixReport.Kind, _ hit: Hit) {
        guard !busy else { return }
        busy = true
        status = "Making \(hit.game.name)'s fix report…"
        let session = FixReport.session(log, game: hit.game.name, folder: hit.folder)
        let engines = engineRows.map { ("\($0.target.name) — \($0.part.short)", $0.target.build, engineStateLine($0)) }
        let catalog = resources
        Task {
            let made = await FixReport.make(hit, kind: kind, catalog: catalog, session: session, engines: engines)
            busy = false
            status = ""
            if let why = FixReport.refusal(hit.game.name, state: made.state, kind: kind) {
                if let i = hits.firstIndex(where: { $0.id == hit.id }) {
                    hits[i].state = made.state
                    if !hits[i].selectable { hits[i].selected = false }
                }
                status = why
                return
            }
            guard saveReport(made.text, as: kind.file, for: hit.game.name) else { return }
            if let link = made.issue { NSWorkspace.shared.open(link) }
        }
    }

    /// A game's own options; a game left with none and nothing seen is forgotten.
    func setPadGame(_ game: InstalledGame, _ change: (inout PadOptions) -> Void) {
        setPad(log: "\(game.name) — Game Feel options saved") { store in
            var entry = store.games[game.appid] ?? PadGame(name: game.name)
            entry.name = game.name
            change(&entry.options)
            store.games[game.appid] = entry.isEmpty ? nil : entry
        }
    }

    func exportPad() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacGameFix controllers.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try pad.export(presets: padPresets).write(to: url, options: .atomic)
            status = "Exported the controller settings of \(pad.games.count) game(s)."
        } catch {
            status = "Could not export: \(error.localizedDescription)"
        }
    }

    /// On, and behind: newer modules came, or something put CrossOver's own files back.
    func engineBehind(_ row: EngineRow) -> Bool {
        // Only an improvement still offered: Update All must not put Rosetta's CPU back in.
        EnginePart.offered.contains(row.part) && engineKept(row) && [.outdated, .absent, .half].contains(row.state)
    }

    /// Finds the CrossOver apps and runners and asks the installer about each.
    func scanEngine() {
        guard !busy else { return }
        busy = true
        status = "Looking at CrossOver and the NotProton runners…"
        Task {
            let found = await Task.detached { Engine.targets() }.value
            var rows = EnginePart.allCases.flatMap { part in found.map { EngineRow(target: $0, part: part) } }
            for i in rows.indices {
                (rows[i].state, rows[i].leaving, rows[i].left) = await Engine.statusDetail(rows[i].target, part: rows[i].part, catalog: modulesDir)
            }
            engineRows = rows
            busy = false
            status = found.isEmpty ? "No CrossOver or NotProton runner found." : "\(found.count) CrossOver install(s) found."
            // What the Game Mode switch of an earlier version left is taken away here too, for
            // anyone who keeps the agent off (GameMode.swift).
            await Task.detached { GameMode.remove() }.value
            // Once a launch: whether macOS lets this app change the CrossOver apps the
            // modules are kept in. A refusal shows macOS's own notification, and the
            // Improvements tab its notice; no alert of ours (one beside macOS's was
            // one too many, 2026-10-20).
            if !appManagementChecked {
                appManagementChecked = true
                let apps = rows.filter { $0.target.app != nil && engineKept($0) }
                    .reduce(into: [EngineRow]()) { kept, row in if !kept.contains(where: { $0.target.id == row.target.id }) { kept.append(row) } }
                if !apps.isEmpty { _ = allowedToChange(apps) }
            }
            writePadOnce()
        }
    }

}

// MARK: - Interface

/// The size of the window's content, for the sheets that hang from it.
private struct WindowSizeEnvironment: EnvironmentKey {
    static let defaultValue = CGSize.zero
}

extension EnvironmentValues {
    var windowSize: CGSize {
        get { self[WindowSizeEnvironment.self] }
        set { self[WindowSizeEnvironment.self] = newValue }
    }
}

extension View {
    /// A Game Feel sheet: as large as its options want, and never larger than the
    /// window, whose edges cut off a sheet that does not fit. The form scrolls.
    func padSheetSize(in window: CGSize) -> some View {
        frame(width: window.width > 0 ? min(820, max(520, window.width - 40)) : 820,
              height: window.height > 0 ? min(860, max(400, window.height - 40)) : 860)
    }
}

/// The app's text sizes, a step above macOS's own (the user, 2026-12-08: the text was small
/// everywhere). Every view takes its size from here, so it is changed in one place. The body
/// size is set on each window's root (ContentView), and every text without a size of its own
/// takes it from there.
extension Font {
    static let appBody = Font.system(size: 14)
    /// Was .callout (12 pt).
    static let appCallout = Font.system(size: 13)
    /// Was .caption (10 pt): notes under a row, the footers.
    static let appNote = Font.system(size: 12)
    /// Was .caption2 (10 pt).
    static let appSmall = Font.system(size: 11)
    /// Was .headline (13 pt, bold).
    static let appHeadline = Font.system(size: 14, weight: .semibold)
    /// Was .title3 (15 pt).
    static let appTitle3 = Font.system(size: 17)
    /// Was .title2 (17 pt).
    static let appTitle2 = Font.system(size: 20)
}

/// The window's tabs, for a button that brings one forward (Model.tab).
enum AppTab: Hashable { case games, improvements, crossOver, recomp, gameFeel, report, settings }

struct ContentView: View {
    /// One model for every window of the app: a window opened again from the Dock while a fix is
    /// installed with none open (WindowApp) shows that install, not a new scan.
    @StateObject private var model = Model.shared
    @State private var windowSize = CGSize.zero

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.hasBanner { UpdateBanner(model: model) }
            if !model.behind.isEmpty { FixesBanner(model: model) }
            if model.pluginsNotice { PluginsBanner(model: model) }
            if model.fansOffer { FansBanner(model: model) }
            TabView(selection: $model.tab) {
                GamesView(model: model).padding(.top, 6)
                    .tabItem { Text("Games") }.tag(AppTab.games)
                EngineView(model: model).padding(.top, 6)
                    .tabItem { Text("Improvements") }.tag(AppTab.improvements)
                // CrossOver only where Settings asks for it (the user, 2026-12-08).
                if model.crossOverOn {
                    CrossOverView(model: model).padding(.top, 6)
                        .tabItem { Text("CrossOver") }.tag(AppTab.crossOver)
                }
                NativeBuildsView(model: model).padding(.top, 6)
                    .tabItem { Text("Recomp") }.tag(AppTab.recomp)
                if model.padAvailable {
                    ControllersView(model: model).padding(.top, 6)
                        .tabItem { Text("Game Feel") }.tag(AppTab.gameFeel)
                }
                ReportView(model: model).padding(.top, 6)
                    .tabItem { Text("Report") }.tag(AppTab.report)
                SettingsView(model: model).padding(.top, 6)
                    .tabItem { Text("Settings") }.tag(AppTab.settings)
            }
            HStack {
                if model.busy {
                    if let progress = model.progress {
                        ProgressView(value: progress).frame(width: 160)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                Text(model.status).font(.appCallout)
            }
        }
        .padding(16)
        // Six tabs of 107 pt each (the width "Improvements" sets), centred clear of the window's buttons:
        // at 620 pt they went behind the toolbar's overflow menu (seen 2026-10-20).
        // A seventh tab, CrossOver, needs 107 pt more.
        .font(.appBody)
        .frame(minWidth: model.crossOverOn ? 830 : 720, minHeight: 460)
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { windowSize = $0 }
        .environment(\.windowSize, windowSize)
        // The plugins too, for the notice above the tabs: they were looked at only when Improvements opened.
        .onAppear { WindowApp.closedWhileBusy = false; model.scan(); model.refreshPlugins() }
        .sheet(item: $model.whatHappened) { WhatHappenedSheet(what: $0, catalog: model.catalogVersion) }
        .sheet(item: $model.beforePlay) { BeforePlaySheet(what: $0) }
    }
}

/// What Settings › Updates and the notice above the tabs say, in one place: the
/// window and --updates-report, which the tests read, have the same words.
enum UpdateWords {
    /// A catalog in use: its version, which is the moment it was made, and that day.
    static func catalog(_ version: Int) -> String {
        guard version > 0 else { return "no catalog" }
        let day = Date(timeIntervalSince1970: TimeInterval(version)).formatted(date: .abbreviated, time: .omitted)
        return "catalog \(version), of \(day)"
    }

    /// What the notice's one button does. Relaunch belongs to a new MacGameFix alone:
    /// it shows once that app is downloaded and checked and no catalog waits, and it
    /// always shows then. New fixes and Wine modules never ask for one: they are in use
    /// as soon as they are taken. With a catalog waiting beside the app, Update comes
    /// first and takes it, and Relaunch follows. A new MacGameFix this copy cannot put
    /// in its own place, with nothing else waiting, has no button but What's New.
    enum Step: String { case relaunch = "Relaunch", update = "Update", nothing = "none" }

    static func step(catalogsWait: Bool, appReady: Bool, appCannot: Bool) -> Step {
        if appReady && !catalogsWait { return .relaunch }
        return catalogsWait || !appCannot ? .update : .nothing
    }

    /// The notice's line: `parts` is what waits, `ready` the downloaded app's version.
    static func notice(_ step: Step, parts: [String], ready: String?) -> String {
        if step == .relaunch, let ready { return "MacGameFix \(ready) is ready. Relaunch to finish updating." }
        return "An update is available: \(parts.joined(separator: ", "))."
    }

    /// When anything new was last looked for, as Settings says it.
    static func looked(_ date: Date?) -> String {
        date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet"
    }

    /// A choice or a value with its first letter raised: "Every hour".
    static func raised(_ words: String) -> String { words.prefix(1).uppercased() + words.dropFirst() }

    /// The games on this Mac whose fix is installed and has a newer build in the catalog
    /// in use: the window's second notice, and the agent's notification.
    static func behind(_ names: [String]) -> String {
        "A newer fix is ready for: \(names.joined(separator: ", "))."
    }

    /// The window's notice of newer fixes, on hover: a kept game needs nothing from the person (the
    /// agent's kept loop installs the newer build), but only while the agent runs (2.1.1), and a fix
    /// that goes in with Steam's launch options or NotProton's plugins waits for Steam and NotProton
    /// to close too (the kept loop's waitTold).
    static let behindHelp = "A game whose Keep is on gets it by itself while Run from the menu bar is on, "
        + "with the game closed, and for some fixes Steam and NotProton too."

    /// The games on this Mac that a catalog brought a first fix for: the agent's notification.
    static func added(_ names: [String]) -> String {
        "MacGameFix now has a fix for: \(names.joined(separator: ", ")), on this Mac."
    }
}

/// What a row of Games says beside its state, and what the bar above the table says: the window and
/// --games-rows, which the tests read, have the same words. A NotProton game's fix goes in by itself
/// (Game fixes, then the agent); one installed from the window only (Game.byHand) has a button of
/// its own. The user, 2026-12-09: nobody should click and think something is broken.
enum GameRowWords {
    /// Where a line's button takes the person: the tab that has what the line asks for.
    enum Go: String { case improvements = "Open Improvements", settings = "Open Settings" }

    /// A line under a row's state, or the bar's: orange when it is the person's turn, grey when
    /// MacGameFix does it or it waits.
    struct Line: Equatable {
        let text: String
        var orange = false
        var go: Go? = nil
    }

    /// The line under a NotProton game's symptom that names MacGameFix's rows on for it in its Steam
    /// launch options (Model.rowsOn), or nil for none. That none is on is said only for a fix that
    /// goes in with rows (Game.hasRows or the plugin way), where it is something to know. For any
    /// other fix it is what is expected, and in 2.1.0 it read as a fault. The window and
    /// --games-rows both ask here, so the tests read the window's own condition.
    static func rowsLine(_ hit: Hit, on: [String]) -> String? {
        if !on.isEmpty { return "On: " + on.joined(separator: ", ") }
        return hit.game.hasRows || hit.game.hasRowWay ? "No row of MacGameFix's is on for it in NotProton" : nil
    }

    /// The Testing capsule beside a game's name, on hover (2.1.1, the user's decision of 2026-12-14):
    /// a testing fix goes in as any other fix of its kind does (Catalog.games lists it, Agent.adoptFound
    /// and the kept loop go by that list), so the sentence is the row's (the review of PR 3): a game
    /// played in CrossOver has Install Selected and Keep, a fix installed from the window only its
    /// button, one the agent does not take up by itself (Agent.adoptable: no plugin way) Keep alone,
    /// and only one it takes up goes in by itself, as its Keep switch says when. Until then the
    /// sentence promised all of them an install by themselves. Nil hit: a game not on this Mac.
    static func testingHelp(_ hit: Hit?) -> String {
        let how: String
        if let hit, hit.crossOver {
            how = "Install Selected installs it, and Keep keeps it in."
        } else if let hit, hit.game.byHand != nil {
            how = "You install it with its row's button."
        } else if let hit, !Agent.adoptable(hit) {
            how = "Only its Keep installs it: turn it on."
        } else if hit != nil {
            how = "MacGameFix installs it and keeps it in by itself, as its Keep says."
        } else {
            how = "Nothing goes in until the game is on this Mac."
        }
        return "Being tested: nobody has validated this fix yet. " + how + " Say how it went with It Works… or Report."
    }

    /// Whether Install would move this installed fix to the other way (Model.way): a NotProton game's
    /// into the plugins, a CrossOver game's beside the game. Into the plugins only where they can
    /// load the fix: elsewhere it stays where it is.
    static func movesWay(_ hit: Hit) -> Bool {
        guard hit.game.hasRowWay, let installed = hit.way else { return false }
        let way = hit.crossOver ? "folder" : "plugin"
        return installed != way && (way != "plugin" || hit.rowCan)
    }

    /// What moves a fix that is in place the other way (movesWay), named as what really does it
    /// (2.1.1): the CrossOver tab's Install Selected; the row's own button for a fix installed from
    /// the window only; for a NotProton game the agent, which runs only with Run from the menu bar
    /// on: its kept loop for a kept game, with or without the entry, and Agent.adoptFound for one
    /// not kept while the entry is installed. A game whose Keep the person turned off is left alone
    /// by both, and by Game fixes (Model.gameFixes): turning Keep on moves it. With the entry out,
    /// installing Game fixes moves one not kept (Model.notProtonFixes). Nil where nothing moves it
    /// (NotProton's plugins cannot load the fix here).
    static func whatMoves(_ hit: Hit, entry: Bool, agentOn: Bool, kept: Bool, declined: Bool) -> String? {
        guard movesWay(hit) else { return nil }
        if hit.crossOver { return "Install Selected moves it" }
        if hit.game.byHand != nil { return (button(hit) ?? "Install") + " moves it" }
        let agent = agentOn ? "" : " once Run from the menu bar is on"
        if !kept && declined { return "turning Keep on moves it" + agent }
        if kept || entry { return agentOn ? "MacGameFix moves it by itself" : "MacGameFix moves it" + agent }
        return "installing Game fixes, in Improvements, moves it"
    }

    /// The state as a row says it: a NotProton game that plays without its fix says so, one waiting
    /// for its first start is not installed (its installer cannot be asked yet), and an older
    /// build of a fix that goes in by itself is not one to install ("Older build: install to update"
    /// is the CrossOver tab's, which has Install).
    /// A fix installed from the window only reads what the person has to do (the user, 2026-12-09):
    /// for "broken", its catalog's word (MGVF-BY-HAND-BROKEN: Ori's "Compile again", FC 27's "Needs a
    /// new Live Editor"); an older build of it is "Update ready", which its Update button brings; and
    /// what stops it is orange, since the person ends each such case. FixState.label stays the same
    /// everywhere else.
    static func label(_ hit: Hit) -> (text: String, color: Color) {
        if hit.notNeededHere { return ("Not needed here", .secondary) }
        // Not asked yet: its installer has no prefix to look into before the game's first start.
        if hit.needsFirstStart { return (FixState.absent.label, FixState.absent.color) }
        if !hit.crossOver && hit.game.byHand != nil {
            switch hit.state {
            case .broken: return (hit.game.byHandBroken ?? FixState.broken.label, .orange)
            case .outdated: return ("Update ready", .blue)
            case .blocked: return (FixState.blocked.label, .orange)
            default: break
            }
        }
        if !hit.crossOver && hit.game.byHand == nil && hit.state == .outdated { return ("Newer fix ready", .blue) }
        return (hit.state.label, hit.state.color)
    }

    /// The installer's reason under the state ("Why:" in its --status), for a fix half in place, one
    /// to do again and an older build: what is missing, what changed. Not where a blocker shows, which
    /// says the reason itself (a row waiting for a recipe, one that cannot be installed), so it is
    /// never said twice. Orange where the person has something to do.
    /// A fix installed from the window only whose catalog says what to do when it must be done
    /// again (MGVF-BY-HAND-BROKEN-LINE) says that instead: FC 27's "The game updated. Live Editor
    /// works only with the version it was made for…", where its installer says only that the game
    /// updated. The installer's reason stays in the line's help.
    static func why(_ hit: Hit) -> Line? {
        guard hit.blocker == nil, [.half, .broken, .outdated].contains(hit.state) else { return nil }
        if !hit.crossOver, hit.game.byHand != nil, hit.state == .broken, let line = hit.game.byHandBrokenLine {
            return Line(text: line, orange: true)
        }
        guard let n = hit.note?.trimmingCharacters(in: .whitespaces), !n.isEmpty else { return nil }
        return Line(text: sentence(n), orange: hit.state != .outdated)
    }

    /// The page beside the button of a fix installed from the window only that must be done again
    /// (MGVF-BY-HAND-PAGE): FC 27's Live Editor's Page, where its author puts the version for a game
    /// update. Nil for any other state, and where a blocker says what is missing first.
    static func page(_ hit: Hit) -> (title: String, url: URL)? {
        guard !hit.crossOver, hit.game.byHand != nil, hit.blocker == nil, hit.state == .broken,
              let p = hit.game.byHandPage, p.count == 2, let url = URL(string: p[1]), url.scheme == "https" else { return nil }
        return (p[0], url)
    }

    /// What the agent says, once, when a fix installed from the window only needs installing again
    /// (Agent.byHandPass): its installer's reason, as the end of the sentence. The notification's
    /// title is the game.
    static func needsAgain(_ why: String?) -> String {
        guard var w = why?.trimmingCharacters(in: .whitespaces), !w.isEmpty else { return "Its fix needs installing again." }
        while w.hasSuffix(".") { w.removeLast() }
        // A capital that only starts the sentence goes ("The compiled shaders are gone…"), not one
        // of a name ("MacGameFix has…", "macOS changed…").
        let first = w.prefix { $0 != " " }
        if !first.dropFirst().contains(where: \.isUppercase) { w = w.prefix(1).lowercased() + w.dropFirst() }
        return "Its fix needs installing again: " + w + "."
    }

    /// An installer's words as a row shows them: a capital first, but not in a name that has its own
    /// capitals ("macOS changed…" stays so).
    static func sentence(_ s: String) -> String {
        let first = s.prefix { $0 != " " }
        if first.dropFirst().contains(where: \.isUppercase) { return s }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// What went wrong in an install or a removal, from that run's lines, as the row says it in
    /// orange; nil when it went well. The user, 2026-12-09: no "see the log".
    /// - Exited with an error: the installer's first "error:" line, without "error: ", and the
    ///   indented lines that go on from it (what to do is often there), three at most.
    /// - With no "error:" line (Steam's launch options refuse with a line of their own): the last
    ///   line that is not indented.
    /// - Exited well and the fix is not as asked: said so.
    /// - Stopped by the person (`stopped`, the window's own flag, not the exit code): "Stopped.
    ///   Nothing was changed.", in grey; nil if it got to the end all the same.
    static let stoppedLine = "Stopped. Nothing was changed."
    static func failure(_ lines: [String], code: Int32, took: Bool, install: Bool, stopped: Bool = false) -> String? {
        if stopped { return took ? nil : stoppedLine }
        if code == 0 {
            return took ? nil : install ? "It ran, but the fix is not in place." : "It ran, but the fix is still in place."
        }
        func indented(_ l: String) -> Bool { l.first == " " || l.first == "\t" }
        if let i = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("error:") }) {
            var parts = [String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst("error:".count))
                .trimmingCharacters(in: .whitespaces)]
            for l in lines.dropFirst(i + 1).prefix(3) {
                let t = l.trimmingCharacters(in: .whitespaces)
                guard indented(l), !t.isEmpty, !t.hasPrefix("error:") else { break }
                parts.append(t)
            }
            let text = parts.filter { !$0.isEmpty }.joined(separator: " ")
            if !text.isEmpty { return sentence(text) }
        }
        if let last = lines.last(where: { !indented($0) && !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            return sentence(last.trimmingCharacters(in: .whitespaces))
        }
        return "It stopped without saying why."
    }

    /// What happens next to a NotProton game's fix that goes in by itself, from what the window
    /// knows: whether the Game fixes entry is installed (`entry`), whether the agent runs (Settings'
    /// Run from the menu bar), and the game's Keep, on or turned off by the person (`declined`).
    /// Nil where there is nothing to say: a fix in place and kept, a row whose blocker says why, a
    /// game played in CrossOver, and one installed from the window only, which has its button.
    static func next(_ hit: Hit, entry: Bool, agentOn: Bool, kept: Bool, declined: Bool) -> Line? {
        guard !hit.crossOver, hit.game.byHand == nil else { return nil }
        if hit.notNeededHere { return Line(text: "Plays without a fix here.") }
        // What stops it is said by the blocker; "Start the game once…" in orange.
        guard hit.blocker == nil else { return nil }
        let missing: [FixState] = [.absent, .outdated, .half, .broken]
        guard hit.state == .installed || missing.contains(hit.state) else { return nil }
        // Whether the agent takes the game up by itself at its next pass (Agent.adoptFound): neither
        // kept nor turned off, and a fix NotProton's Game fix row loads. A fix in place is kept as it
        // is, unless it sits beside the game where the row cannot load it; one still to install goes
        // in by the row alone, so not where the row cannot load it.
        let adoptable = !declined && Agent.adoptable(hit)
        if hit.state == .installed {
            if kept || (entry && agentOn && adoptable && (hit.way != "folder" || hit.rowCan)) { return nil }
            return Line(text: "After a game update it is not put back.")
        }
        // Its own button puts it right now (button): what the lines below send the person to is what
        // keeps it right afterwards, so they are said as the other way, in grey.
        let own = hit.state != .absent && button(hit) != nil
        // Game fixes installs it at once, whether the agent runs or not (Model.gameFixes). Not a
        // kept game, which the agent keeps without the entry, nor one whose Keep the person turned
        // off: Game fixes leaves that one out (the user, 2026-12-14).
        if !entry && !kept && !declined {
            if own { return Line(text: "Or install Game fixes, in Improvements, to have it put right by itself.", go: .improvements) }
            // The bar above the table says what to do, once, with its button (the user, 2026-12-14).
            switch hit.state {
            case .absent: return Line(text: "Goes in once Game fixes is installed.")
            case .outdated: return Line(text: "The newer fix goes in once Game fixes is installed.")
            default: return Line(text: "Put right once Game fixes is installed.")
            }
        }
        // Keep first: turning the agent on does nothing for a game it does not take up.
        if !kept {
            // The agent says why and leaves it (adoptFound), as the blocker says it for an absent fix.
            if adoptable && !hit.rowCan {
                return Line(text: "NotProton's plugins cannot load this fix here" + (hit.rowWhy.map { ": " + $0 } ?? "") + ".",
                            orange: true)
            }
            if !adoptable {
                // Its own button puts it right now (button): Keep is what follows it after that.
                if hit.state != .absent { return Line(text: "Or turn Keep on to have it put right by itself.") }
                // Grey: the person turned it off, or took the fix out with Remove Fix…, which is a
                // choice and not something left to do (the user, 2026-12-13).
                if declined { return Line(text: "Turn Keep on to have it installed.") }
                // A fix NotProton's Game fix row does not load (Cyberpunk 2077's app, F1 25's prefix,
                // Need for Speed Unbound's folder, Red Dead Redemption 2's prefix): Game fixes keeps
                // it when the entry goes in, but the agent does not take up one found later.
                return Line(text: "Only Keep installs this one: turn it on.")
            }
        }
        if !agentOn && own && !kept {
            return Line(text: "Or turn on Run from the menu bar, in Settings, to have it put right by itself.", go: .settings)
        }
        if !agentOn {
            // The bar above the table says what to do, once, with its button (the user, 2026-12-14).
            switch hit.state {
            case .absent: return Line(text: "Goes in once Run from the menu bar is on.")
            case .outdated: return Line(text: "The newer fix goes in once Run from the menu bar is on.")
            default: return Line(text: "Put right once Run from the menu bar is on.")
            }
        }
        // The same sentence for a kept game (the agent's kept loop) and one the agent takes up
        // (Agent.adoptFound): both wait for the game to close, and for Steam and NotProton's app to
        // quit unless the game's switches are in its launch options already.
        switch hit.state {
        case .absent: return Line(text: "Goes in by itself with the game closed, at times after Steam quits.")
        case .outdated: return Line(text: "The newer fix goes in by itself with the game closed, at times after Steam quits.")
        default: return Line(text: "Put right by itself with the game closed, at times after Steam quits.")
        }
    }

    /// Whether a NotProton game's Keep switch reads on (the user, 2026-12-14: Keep is a switch that
    /// is on for every game MacGameFix takes up). On for a kept game. Otherwise on where the agent
    /// takes the game up at its next pass, with Agent.adoptFound's own conditions: the Game fixes
    /// entry installed, the agent on, the person has not turned its Keep off, a fix NotProton's
    /// Game fix row loads (Agent.adoptable), a row Keep can be turned on for (Hit.keepable), the
    /// prefix there for a fix that needs it, and either a fix kept with nothing run (in place and
    /// not beside the game, not needed, waiting for a recipe: Automation.swift, `take = true`) or
    /// one the row can load here (Agent.willInstall). Off for anything else: the game is blocked,
    /// the agent or the entry is missing, or the person turned it off. The CrossOver tab reads the
    /// kept list alone.
    static func keepOn(_ hit: Hit, entry: Bool, agentOn: Bool, kept: Bool, declined: Bool) -> Bool {
        if kept { return true }
        guard !declined, entry, agentOn, hit.keepable, Agent.adoptable(hit) else { return false }
        if hit.game.needsPrefix && !hit.prefixes.contains(where: { $0.kind == .steamPlay }) { return false }
        switch hit.state {
        case .notNeeded, .noRecipe: return true
        case .installed: return hit.way != "folder" || hit.rowCan
        case .absent, .outdated, .half, .broken: return hit.rowCan
        default: return false
        }
    }

    /// Whether a game's newest event, its Last: line, is the failure its Status cell says already
    /// ("In the background: …", KeptLine "Failed"): then it is said once, in the Status cell.
    static func sameFailure(_ event: AgentEvent, _ line: KeptLine?) -> Bool {
        guard event.failed, let line, line.word == "Failed", let detail = line.detail else { return false }
        return detail == event.message
    }

    /// The Keep switch's tooltip in Games: what turning it on or off does for this game, true for
    /// its state (the review of 2026-12-14). `on` is keepOn; `canTurnOn` is false for a row Keep
    /// cannot be turned on for (Hit.keepable); `declined`: the person turned it off. A switch that
    /// reads off without the person (the entry or the agent missing, a fix only Keep installs) says
    /// what it waits for, not that the game is left out.
    static func keepHelp(_ hit: Hit, on: Bool, canTurnOn: Bool, entry: Bool, agentOn: Bool, declined: Bool) -> String {
        if !on && !canTurnOn { return "Keep cannot be turned on for this game: its Status says why." }
        let removes = removableByItself(hit)
        let turnOff = removes ? " Turning it off takes the fix out, after asking." : " Turning it off leaves the game out."
        // In place where NotProton's plugins cannot load it: after a game update the agent's kept
        // loop refuses it (noRow), so Keep does not bring it back.
        let inPlace: [FixState] = [.installed, .outdated, .half, .broken]
        if hit.game.hasRowWay && !hit.rowCan && inPlace.contains(hit.state) {
            return "A game update can take this fix out, and MacGameFix cannot put it back here."
                + (on ? turnOff : " Turning it on does not change that.")
        }
        if on {
            if !agentOn {
                return (removes ? "MacGameFix keeps this fix in after game updates once Run from the menu bar is on."
                                : "MacGameFix puts this fix in and keeps it in once Run from the menu bar is on.") + turnOff
            }
            return (removes ? "MacGameFix keeps this fix in after game updates."
                            : "MacGameFix puts this fix in by itself when it can, and keeps it in.") + turnOff
        }
        if removes {
            return "The fix stays, but a game update can take it out. Turning it on keeps it in"
                + (agentOn ? "." : " once Run from the menu bar is on.")
        }
        let putsIn = agentOn ? "Turning it on puts its fix in when it can, and keeps it in."
                             : "Turning it on puts its fix in once Run from the menu bar is on."
        if declined { return "MacGameFix leaves this game out. " + putsIn }
        if !Agent.adoptable(hit) { return "Only Keep installs this fix. " + putsIn }
        // Off only because the entry or the agent is missing: the agent would take it up then.
        if !entry {
            return "Installing Game fixes puts this fix in. Turning Keep on puts it in without Game fixes"
                + (agentOn ? ", and keeps it in." : " once Run from the menu bar is on.")
        }
        if !agentOn { return "MacGameFix takes this game up once Run from the menu bar is on. Turning it on now does the same." }
        return putsIn
    }

    /// The sentence beside Scan and Add Folder… in Games: how the fixes go in, aware of the Game
    /// fixes entry and of the agent; `byHand` when the list has a fix installed from the window only.
    static func bar(entry: Bool, agentOn: Bool, byHand: Bool) -> Line {
        if !entry {
            return Line(text: "Install Game fixes, in Improvements, and most fixes go in by themselves.",
                        orange: true, go: .improvements)
        }
        if !agentOn {
            return Line(text: "Turn on Run from the menu bar, in Settings, and most fixes go in by themselves.",
                        orange: true, go: .settings)
        }
        return Line(text: "Most fixes go in by themselves." + (byHand ? " The few that need you have their own button." : ""))
    }

    /// The button of a row installed from the window only, in its Status cell: none where a blocker
    /// says what is missing first, nor for a game played in CrossOver, whose tab keeps Install Selected.
    /// An older build of it has Update: MacGameFix's newer parts go in, and nothing is asked again
    /// (Model.apply passes MGVF_UPDATE=1).
    /// Its verbs are its catalog's (MGVF-BY-HAND-BUTTONS): Ori's "Compile Shaders…" and "Compile
    /// Again…", FC 27's "Choose Live Editor…", "Install Again…" and, to do again, "Choose New Live
    /// Editor…"; without the line, Install… and Install Again….
    /// A fix that goes in by itself has one too once it is in place but not right: Install Again for
    /// a half or broken one, Update for an older build. Its Keep or the agent would put it right
    /// later, or never with Keep off; here it goes in now (the user, 2026-12-09: Red Dead Redemption
    /// 2 read "Half installed" with nothing to click). One not installed still goes in by itself.
    static func button(_ hit: Hit) -> String? {
        guard !hit.crossOver, hit.blocker == nil, hit.state != .unknown, !hit.notNeededHere else { return nil }
        guard hit.game.byHand != nil else {
            guard GameRowWords.againCan(hit) else { return nil }
            switch hit.state {
            case .outdated: return "Update"
            case .half, .broken: return "Install Again"
            default: return nil
            }
        }
        let verbs = hit.game.byHandButtons ?? []
        switch hit.state {
        case .absent: return verbs.first ?? "Install…"
        case .outdated: return "Update"
        case .broken where verbs.count > 2: return verbs[2]
        default: return verbs.count > 1 ? verbs[1] : "Install Again…"
        }
    }

    /// Install Again in the row's context menu: a fix that goes in by itself and is in place, put in
    /// again now (a NotProton row's file put back, the launch options written again). A fix installed
    /// from the window only has its own button for that; one not right has Install Again or Update.
    static func installAgain(_ hit: Hit) -> Bool {
        !hit.crossOver && hit.game.byHand == nil && hit.blocker == nil && !hit.notNeededHere && hit.state == .installed
            && againCan(hit)
    }

    /// Whether putting a fix that goes in by itself in again can work here: not one in NotProton's
    /// plugins that they cannot load here (the installer refuses it: "the fix cannot be loaded by
    /// NotProton here"); one beside the game there goes in again beside it (Model.apply keeps the way
    /// in place where the row cannot load it).
    static func againCan(_ hit: Hit) -> Bool {
        !hit.game.hasRowWay || hit.rowCan || hit.way == "folder"
    }

    /// The grey line under a fix installed from the window only that is not installed yet, and that
    /// nothing stops (MGVF-BY-HAND-LINE): what it does for the person and what it takes.
    static func byHandLine(_ hit: Hit) -> String? {
        guard !hit.crossOver, hit.state == .absent, hit.blocker == nil else { return nil }
        return hit.game.byHandLine
    }

    /// A step of an installer, from its line "[n/m] <what>": the window shows the words up to the
    /// first ":" (the rest is for a terminal).
    struct Step: Equatable {
        let n: Int, m: Int
        let text: String
    }
    static func step(_ line: String) -> Step? {
        let s = line.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("["), let close = s.firstIndex(of: "]") else { return nil }
        let nm = s[s.index(after: s.startIndex)..<close].split(separator: "/")
        guard nm.count == 2, let n = Int(nm[0]), let m = Int(nm[1]), n >= 1, m >= n else { return nil }
        let rest = s[s.index(after: close)...].trimmingCharacters(in: .whitespaces)
        let text = String(rest.prefix { $0 != ":" }).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return Step(n: n, m: m, text: text)
    }

    /// What a row says while its fix is installed: "Step 3 of 4: compiling the shaders — 42 %";
    /// before the first step, or from an installer that writes none (the CrossOver tab's), "Installing…",
    /// or "Removing…" for a removal.
    static func stepText(_ step: Step?, fraction: Double?, install: Bool = true) -> String {
        guard let step else { return install ? "Installing…" : "Removing…" }
        return "Step \(step.n) of \(step.m): \(step.text)" + (fraction.map { " — \(Int($0 * 100)) %" } ?? "")
    }

    /// The lines under a row whose fix is being installed: after 30 seconds, that the window can be
    /// closed (the app goes on, and says when it is done); after a minute with no step and no
    /// progress, that it still works (Ori's compiler can pause for minutes).
    static func runningLines(sinceStart: TimeInterval, sinceMove: TimeInterval) -> [String] {
        var lines: [String] = []
        if sinceMove >= 60 { lines.append("Still working: a step can go quiet for a few minutes.") }
        if sinceStart >= Model.longInstall {
            lines.append("You can close the window: MacGameFix keeps going and says when it is done. Click its Dock icon to see it again.")
        }
        return lines
    }

    /// Stop under a row whose fix is being installed: offered for a fix whose catalog names the last
    /// step a Stop ends with nothing changed (MGVF-BY-HAND-STOP), and enabled up to that step.
    static let cannotStop = "It cannot stop now: this step puts the fix in place."
    static func canStop(_ game: Game, step: Step?) -> Bool {
        guard let last = game.byHandStop else { return false }
        return (step?.n ?? 0) <= last
    }

    /// The alert before a fix installed from the window only (MGVF-BY-HAND-ASK): its title, its text
    /// and its buttons. Where Steam quits first (a first install of a fix that changes the game's
    /// launch options, with Steam open), the text says so and the first button starts "Quit Steam
    /// and ". A fix with special instructions has a button for them. Nil for a catalog without the line.
    /// With `keeps` (keepsFolder), a repair: the copy MacGameFix has of the person's folder can stay,
    /// with Keep the One in Use first, and the text says so instead of what a first install takes.
    static func ask(_ game: Game, quitsSteam: Bool, keeps: Bool = false) -> (title: String, text: String, buttons: [String])? {
        guard let a = game.byHandAsk, a.count == 3 else { return nil }
        let steam = quitsSteam ? " Steam quits first: it rewrites the game's launch options." : ""
        let more = (game.instructions != nil ? ["Special Instructions"] : []) + ["Cancel"]
        if keeps {
            return (a[0], keepText + steam, [keepInUse, a[2]] + more)
        }
        let first = quitsSteam ? "Quit Steam and " + a[2] : a[2]
        return (a[0], a[1] + steam, [first] + more)
    }
    static let keepInUse = "Keep the One in Use"
    static let keepText = "MacGameFix has a copy of the folder you chose before. Keep it, or choose a new one."

    /// Whether installing again a fix that takes a folder of the person's (MGVF-BY-HAND-FOLDER) can
    /// keep the copy in use: a repair (installed, or half: NotProton's update took its rows, Steam
    /// wrote over its launch options) whose --status does not say MacGameFix has no copy of it
    /// (FC 27's "MacGameFix has no copy of your Live Editor"). One to do again (broken) needs a new one.
    static func keepsFolder(_ game: Game, state: FixState, note: String?) -> Bool {
        guard game.byHandFolder != nil, state == .installed || state == .half else { return false }
        return !(note ?? "").contains("MacGameFix has no copy of")
    }

    /// The alert for a fix that needs more free space than there is (MGVF-BY-HAND-SPACE), before
    /// anything is asked: `available` in bytes. Nil when there is enough. The installer measures it
    /// as df does, in units of 1024 bytes.
    static func space(_ need: ByHandSpace, available: Int64) -> String? {
        let needed = Int64(need.gb * 1_000_000) * 1024
        guard available < needed else { return nil }
        let gb = Double(available) / 1_000_000_000
        let want = need.gb == need.gb.rounded() ? String(Int(need.gb)) : String(format: "%.1f", need.gb)
        return "Needs about \(want) GB free; this Mac has \(String(format: "%.1f", gb)) GB."
    }

    /// The alert for a folder that is not the one asked for (MGVF-BY-HAND-FOLDER): its text, the
    /// catalog's own sentence (FC 27's "That folder has no Live Editor in it. …"), else the files.
    static func notTheFolder(_ folder: ByHandFolder) -> String {
        folder.wrong ?? "That folder does not hold " + ListFormatter.localizedString(byJoining: folder.files) + "."
    }

    /// The alert when the game runs: a fix installed from the window only does not go in under it.
    static func closeFirst(_ game: Game) -> String { "Close \(game.name) first" }
    static let closeFirstText = "Its fix cannot go in while the game runs."

    /// What the sheet after an install that worked shows (MGVF-BY-HAND-AFTER): the lines the
    /// installer wrote after its "installed" line, each a paragraph.
    static func afterInstalled(_ lines: [String]) -> [String] {
        guard let i = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "installed" }) else { return [] }
        return lines[(i + 1)...].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Quitting while a fix is installed: the alert's title, text and buttons. A fix that can stop
    /// at this step is stopped first ("Stopped. Nothing was changed."); any other the app quits
    /// once it is done.
    /// A removal (`install` false) is never stopped. With no step yet, or none from its installer,
    /// the text says only when it quits.
    static func quitAsk(game: String, step: Step?, fraction: Double?, stoppable: Bool, install: Bool = true) -> (title: String, text: String, buttons: [String]) {
        let title = "The fix for \(game) is still being " + (install ? "installed" : "removed")
        let now = step == nil ? "" : stepText(step, fraction: fraction) + ". "
        if stoppable && install {
            return (title, now + "Stop it and quit: nothing is changed.", ["Stop and Quit", "Keep Going"])
        }
        return (title, now + "MacGameFix quits once it is done.", ["Quit When Done", "Keep Going"])
    }

    /// The Keep column's help for a fix installed from the window only, beside its hand symbol.
    static func byHandHelp(_ game: Game) -> String? { game.byHand.map { "You install this one yourself: " + $0 } }

    /// Remove Fix… in a row's context menu: a fix installed from the window only, with something of
    /// it in place. Its alert's text says what stays behind (MGVF-BY-HAND-REMOVE).
    static func removable(_ hit: Hit) -> Bool {
        !hit.crossOver && hit.game.byHand != nil && [.installed, .outdated, .half, .broken].contains(hit.state)
    }
    static func removeText(_ game: Game) -> String { game.byHandRemove ?? "MacGameFix takes its fix out of the game." }

    /// Remove Fix… in a row's context menu for a fix that goes in by itself, with something of it in
    /// place (the user, 2026-12-13: Games had no way to take PBZ's fix out). Its Keep goes off, so
    /// neither the agent nor Game fixes puts it back; Install Now in the same menu, or Keep, does.
    static func removableByItself(_ hit: Hit) -> Bool {
        !hit.crossOver && hit.game.byHand == nil && hit.blocker == nil && !hit.notNeededHere
            && [.installed, .outdated, .half, .broken].contains(hit.state)
    }
    /// Where Install Now is said too (2.1.1): the row's ⋯ menu and its right-click menu (GameRowMenu).
    /// A fix in place where NotProton's plugins cannot load it (a FEX tool) has no way back: once out,
    /// Hit.blocker greys Keep and Install Now is not offered (againCan), as its Keep tooltip says.
    static func removeByItselfText(_ hit: Hit) -> String {
        if hit.game.hasRowWay && !hit.rowCan {
            return "MacGameFix takes its fix out, and cannot put it back here while NotProton's plugins cannot load it."
        }
        return "MacGameFix takes its fix out, and leaves the game without it until you "
            + "turn its Keep on or choose Install Now in the row's ⋯ menu or its right-click menu."
    }

    /// Install Now in the row's context menu: a fix that goes in by itself, not in place, and whose
    /// Keep the person turned off (Remove Fix… does), put in now rather than left out. Its Keep goes
    /// on, so it stays in. One never turned off goes in by Game fixes and the agent, as before.
    static func installNow(_ hit: Hit, declined: Bool) -> Bool {
        declined && !hit.crossOver && hit.game.byHand == nil && hit.blocker == nil && !hit.notNeededHere
            && hit.state == .absent && againCan(hit)
    }

    /// An item of a row's menus in Games: its ⋯ menu, in the Status cell, and its context menu. Both
    /// are drawn from one list (GameRowMenu), which --games-rows prints (2.1.1, from eliamarinen's
    /// PR 354). Until 2.1.1 the reports and FH6's diagnostics were under the table, for the one
    /// selected game.
    enum RowItem: Equatable {
        case removeByHand, installAgain, installNow, removeByItself, runInPrefix
        case report(FixReport.Kind, enabled: Bool)
        case fh6Diagnostics(enabled: Bool)

        var title: String {
            switch self {
            case .removeByHand, .removeByItself: return "Remove Fix…"
            case .installAgain: return "Install Again"
            case .installNow: return "Install Now"
            case .runInPrefix: return "Run a Program in This Game's Prefix…"
            case .report(let kind, _): return kind.button
            case .fh6Diagnostics: return "FH6 Diagnostics"
            }
        }

        var enabled: Bool {
            switch self {
            case .report(_, let on), .fh6Diagnostics(let on): return on
            default: return true
            }
        }

        /// The fix's own actions, the prefix's, then the reports: a divider between two groups.
        var group: Int {
            switch self {
            case .removeByHand, .installAgain, .installNow, .removeByItself: return 0
            case .runInPrefix: return 1
            case .report, .fh6Diagnostics: return 2
            }
        }
    }

    /// A row's menu items, in their order. The fix's own items follow the rules above; the prefix's
    /// show for a game with a Steam Play prefix (`prefix`). It Works… and Works Without the Fix…
    /// are always there, greyed where the row cannot report (canReport). FH6 Diagnostics shows for
    /// Forza Horizon 6 alone, greyed where its row cannot be selected, as under the table in 2.1.0.
    static func rowItems(_ hit: Hit, declined: Bool, prefix: Bool) -> [RowItem] {
        var items: [RowItem] = []
        if removable(hit) { items.append(.removeByHand) }
        if installAgain(hit) { items.append(.installAgain) }
        if installNow(hit, declined: declined) { items.append(.installNow) }
        if removableByItself(hit) { items.append(.removeByItself) }
        if prefix { items.append(.runInPrefix) }
        items.append(.report(.works, enabled: canReport(hit, .works)))
        items.append(.report(.without, enabled: canReport(hit, .without)))
        if isFH6(hit.game) { items.append(.fh6Diagnostics(enabled: hit.selectable)) }
        return items
    }

    /// Whether a row can report: 2.1.0's rule for the buttons under the table (FixReport.target),
    /// with the row in place of the selection, so a row that cannot be selected cannot report.
    static func canReport(_ hit: Hit, _ kind: FixReport.Kind) -> Bool {
        FixReport.target([hit].filter(\.selectable), kind: kind) != nil
    }

    static func isFH6(_ game: Game) -> Bool { game.exe.lowercased() == "forzahorizon6.exe" }

    /// The tooltip of the sentence above the table in Games: what that one sentence leaves out.
    static let headerHelp = "Most fixes put nothing into the game's folder. A few fixes also go into the game's prefix, "
        + "one into a macOS game's app, and a fix that has no plugin yet goes beside the game. The Goes into column "
        + "says where each one goes. Quit a game before changing its fix."
    /// The tooltips of Scan and Add Folder…, in Games and the CrossOver tab; Settings' Add Folder… has the second.
    static let scanHelp = "Looks through the game folders again and asks each fix's installer how it is."
    static let addFolderHelp = "Adds a folder where MacGameFix looks for games: a Steam library, its steamapps/common "
        + "folder, or a game folder that MacGameFix does not find by itself."

    /// The tooltips of a row's It Works… and Works Without the Fix….
    static func reportHelp(_ kind: FixReport.Kind) -> String {
        kind == .works
            ? "For a game whose fix is installed: saves its fix report and opens a new issue on GitHub that says "
                + "the fix works, for the list of verified games, with the game, the versions and the fix's own log "
                + "filled in, and where it runs when its folder shows it."
            : "For a game whose fix is not installed: saves its fix report and opens a new issue on GitHub that "
                + "says the game works without the fix, with the game and the versions filled in. Remove the fix "
                + "and play the moment it was for first."
    }

    /// Whether a game's name has what the search field in Games holds: any case, any accents. An
    /// empty search holds every game.
    static func named(_ name: String, _ search: String) -> Bool {
        let words = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty || name.localizedStandardContains(words)
    }

    /// Which filters list a row of Games (`crossOver`: the CrossOver tab's). A NotProton game that
    /// plays without its fix is under All fixes alone (the user, 2026-12-09). Fixed counts a fix of
    /// an older build, a half one and one that needs repair: each is on disk.
    static func shows(_ hit: Hit, crossOver: Bool, filter: GamesView.GamesFilter) -> Bool {
        guard hit.crossOver == crossOver else { return false }
        if hit.notNeededHere { return filter == .allFixes }
        switch filter {
        case .all, .allFixes: return true
        // A game played in CrossOver whose fix is still in NotProton's plugins, and one whose fix
        // works only with NotProton, are not fixed, whatever is on disk (Hit.notBesideYet, leftover).
        case .fixed: return !hit.notBesideYet && !hit.onlyNotProton
            && [.installed, .outdated, .half, .broken, .notNeeded].contains(hit.state)
        case .notFixed: return hit.notBesideYet || hit.onlyNotProton
            || [.absent, .noCarrier, .noRecipe, .blocked].contains(hit.state)
        }
    }

    /// What an install or a removal asks about Steam, for fixes that change the game's launch
    /// options (Model.usesRows), which Steam writes over while it is open.
    /// - none: nothing to ask.
    /// - gameRunning: a fix installed from the window only, with a game running: only "A game is
    ///   running…", since its installer refuses then (FC 27: "something is running in" its prefix).
    /// - quitOrCancel: quit Steam first, or nothing; for a fix installed from the window only, whose
    ///   installer refuses with Steam open (steam-launch-options.pl: "Quit Steam first"), and a
    ///   removal, which takes the launch options out.
    /// - three: quit Steam first, go ahead with the fix switched off, or nothing (the fixes that go
    ///   in by themselves).
    /// - runningInstall: those with a game running: Steam is left open.
    enum SteamAsk: String { case none, gameRunning, quitOrCancel, three, runningInstall }

    /// A fix installed from the window only whose installer needs Steam closed: one that is not in
    /// yet, or half in place for its launch options (or for a reason the window does not know). A
    /// fix in place again, with its launch options already there, goes in with Steam open (the user,
    /// 2026-12-09: preflight refuses only when the launch options change).
    /// A fix whose installer refuses an install with Steam open where it has launch options to
    /// write (steam-launch-options.pl: "Quit Steam first"): one installed from the window only, and
    /// one that writes them itself rather than by NotProton's Game fix row, whose rows stay off with
    /// Steam open instead (Red Dead Redemption 2's: its row's switch and the Launcher's window).
    static func closedSteamOnly(_ hit: Hit) -> Bool {
        hit.game.byHand != nil || (hit.game.hasRows && !hit.game.hasRowWay)
    }

    static func needsSteamClosed(_ state: FixState, note: String?) -> Bool {
        state == .absent || (state == .half && (note.map { $0.contains("launch options") } ?? true))
    }

    /// `hand`: the fixes installed from the window only, by state and reason; `others`: how many
    /// fixes that go in by themselves.
    static func steamAsk(hand: [(state: FixState, note: String?)], others: Int, install: Bool,
                         steamOpen: Bool, gameRunning: Bool) -> SteamAsk {
        guard !hand.isEmpty || others > 0 else { return .none }
        if !hand.isEmpty && gameRunning { return .gameRunning }
        guard steamOpen else { return .none }
        if !install || hand.contains(where: { needsSteamClosed($0.state, note: $0.note) }) { return .quitOrCancel }
        guard others > 0 else { return .none }
        return gameRunning ? .runningInstall : .three
    }

    /// The log's line when Steam did not quit before an install: the fixes installed from the window
    /// only that need it closed (`refused`) are not run; the others (`others`) go in with their rows off.
    static func steamStayedOpen(refused: [String], others: Bool) -> String {
        if refused.isEmpty { return "Steam did not quit: the files go in and the rows stay off until an install with Steam closed." }
        guard others else { return "Steam did not quit: nothing was installed." }
        let which = refused.count == 1 ? "\(refused[0])'s fix was" : "the fixes of " + ListFormatter.localizedString(byJoining: refused) + " were"
        return "Steam did not quit: \(which) not installed; the others go in with their rows off until an install with Steam closed."
    }

    /// The text of "A game is running", for an install or for Remove Fix….
    static func gameRunningText(install: Bool) -> String {
        install ? "Quit it, then Steam, and install again." : "Quit it, then Steam, and remove the fix again."
    }

    /// The alert's buttons for each question, first to last; none for no alert.
    static func steamButtons(_ ask: SteamAsk, install: Bool) -> [String] {
        switch ask {
        case .none: return []
        case .gameRunning: return ["OK"]
        case .quitOrCancel: return [install ? "Quit Steam and Install" : "Quit Steam and Remove", "Cancel"]
        case .three: return ["Quit Steam and Install", "Install with Steam Open", "Cancel"]
        case .runningInstall: return ["Install", "Cancel"]
        }
    }

    /// How a blocker reads under the state: orange where the person ends it (the game's first start,
    /// something an earlier MacGameFix left), grey where it is not a fault, red otherwise.
    enum Tone: String { case grey, orange, red }
    static func blockerTone(_ hit: Hit) -> Tone {
        // A fix installed from the window only that cannot go in yet: each reason is the person's to
        // end (start the game once, choose another runner in NotProton).
        if hit.leftover || hit.needsFirstStart || (hit.game.byHand != nil && !hit.crossOver && hit.state == .blocked) { return .orange }
        return [.noRecipe, .notNeeded].contains(hit.state) || hit.onlyNotProton ? .grey : .red
    }
}

/// What waits for the user, above every tab, as one update with one button: a newer
/// MacGameFix, and the catalogs the agent was told to ask about first. On Automatic
/// the catalogs are in place by the time anybody looks, and only a new MacGameFix
/// shows here, downloaded already and waiting for Relaunch.
struct UpdateBanner: View {
    @ObservedObject var model: Model

    var body: some View {
        let step = model.noticeStep
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                if model.appWorking, let offer = model.appOffer {
                    ProgressView().controlSize(.small)
                    Text("Downloading MacGameFix \(offer.version)…")
                } else {
                    Text(verbatim: model.noticeLine)
                }
                Spacer()
                if let page = model.appOffer?.page {
                    Button("What's New") { NSWorkspace.shared.open(page) }
                }
                switch step {
                case .relaunch:
                    Button("Relaunch") { model.installAppAndRelaunch() }
                        .buttonStyle(.borderedProminent).disabled(model.busy)
                        .help("Puts the new MacGameFix in this one's place and opens it.")
                case .update:
                    Button("Update") { model.updateNow() }
                        .buttonStyle(.borderedProminent).disabled(model.busy || model.appWorking)
                        .help("Takes everything that is new: the game fixes, the Wine modules, the NotProton plugins and MacGameFix itself, "
                              + "which is checked to be signed as this one is and starts when you choose Relaunch.")
                case .nothing:
                    EmptyView()
                }
            }
            ForEach(model.whatsNew.prefix(6), id: \.self) { line in
                Text(verbatim: "• " + line).font(.appNote).foregroundStyle(.secondary).lineLimit(1)
            }
            if model.appOffer != nil, let why = model.appCannot {
                Text("\(why) Take the new MacGameFix from its page: What's New.")
                    .font(.appNote).foregroundStyle(.secondary)
            }
            if !model.appError.isEmpty {
                Text(model.appError).font(.appNote).foregroundStyle(.orange)
            }
        }
        .font(.appCallout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The games on this Mac whose fix is installed and has a newer build in the catalog in
/// use, above every tab, with one button that installs it in each. A catalog that was
/// taken changes nothing in a game's folder by itself: a game marked Keep gets the newer
/// build from the agent within its next look, and any other waits for this.
struct FixesBanner: View {
    @ObservedObject var model: Model

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(.tint)
            Text(verbatim: UpdateWords.behind(model.behind.map(\.game.name))).lineLimit(2)
                .help(UpdateWords.behindHelp)
            Spacer()
            Button("Install") { model.apply(install: true, only: model.behind) }
                .disabled(model.busy)
                .help("Installs the newer build of the fix in each of these games now. " + UpdateWords.behindHelp)
        }
        .font(.appCallout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// NotProton is on this Mac and none of MacGameFix's plugins is in it: said above the tabs, where
/// it is seen from any of them. The section was the last but one of Improvements, and nothing
/// outside it said the plugins have to be installed (the user, 2026-12-08). Not Now sends it away
/// for good; the section keeps its button.
struct PluginsBanner: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(.tint)
                Text("NotProton's plugins are not installed: the game fixes and the DualSense controls for NotProton's games.")
                    .lineLimit(2)
                Spacer()
                Button("Not Now") { model.dismissPluginsNotice() }
                    .help("Hides this notice. The plugins stay in Improvements, NotProton plugins.")
                Button(NotProtonPlugins.Step.install.rawValue) { model.installPlugins() }
                    .disabled(model.busy)
                    .help("Puts every plugin into NotProton. Quit Steam and NotProton first.")
            }
            // What the install said when it could not go ahead (Steam open, or a NotProton too old)
            // or what failed; else one line that says the rest is in Settings › Log. Past three
            // lines, two and where the rest is (PluginsOutcome.notice), so no line is cut off.
            if !model.pluginsLine.isEmpty {
                Text(PluginsOutcome.notice(model.pluginsLine.components(separatedBy: "\n")).joined(separator: "\n"))
                    .font(.appNote).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.appCallout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The fans at full speed for every game, offered once above the tabs on a Mac with fans and no
/// helper (the user, 2026-12-14): installing it needs the password, so "every game" begins only
/// when the person says so. Not Now sends it away for good, and so does Enable… once the helper is
/// in place (a cancelled password prompt leaves it); Improvements › Fans keeps the switch.
struct FansBanner: View {
    @ObservedObject var model: Model

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "fan.fill").foregroundStyle(.tint)
            Text("Fans at full speed for every game").lineLimit(2)
            Spacer()
            Button("Not Now") { model.dismissFansOffer() }
                .help("Hides this notice. The switch stays in Improvements, Fans.")
            // To Improvements › Fans, where the install says how it went.
            Button("Enable…") { model.tab = .improvements; model.setFans(true) }
                .disabled(model.busy)
                .help("Installs a small helper that turns the fans to their maximum while any game NotProton runs is open, "
                      + "so macOS does not slow the chip while it heats. macOS asks for your password.")
        }
        .font(.appCallout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The games and their fixes, which go into each game's own folder.
struct GamesView: View {
    @ObservedObject var model: Model
    /// Whose games: NotProton's (Games), or CrossOver's (the CrossOver tab, which Settings shows).
    var scope: Scope = .notProton
    enum Scope { case notProton, crossOver }
    /// Every supported game on this Mac first, whatever was chosen last time.
    @State private var filter = GamesFilter.all
    /// The game whose special instructions are open.
    @State private var instructionsFor: Game?
    /// Part of a game's name, from the search field beside the filter (Games only, 2.1.1).
    @State private var search = ""

    /// Fixed: the game has its fix in place. All fixes adds the fixes for games not on this Mac.
    enum GamesFilter: String, CaseIterable, Identifiable {
        case all = "All", fixed = "Fixed", notFixed = "Not fixed", allFixes = "All fixes"
        var id: String { rawValue }
    }

    /// A row: a game found on this Mac, or, under All fixes, one the catalog has a fix for that is not here.
    struct GameRow: Identifiable {
        let game: Game
        let hit: Hit?
        var id: String { hit?.id ?? "fix|" + game.name }
    }

    /// The rows the filter shows (GameRowWords.shows), with Needs you, those the
    /// agent needs the user for, and with a search, those whose name has it. The count, the rows and
    /// the selection follow this one rule, so nothing acts on a game the search hides.
    private func shows(_ hit: Hit) -> Bool {
        if model.onlyReview && !model.needsReview(hit) { return false }
        if !GameRowWords.named(hit.game.name, search) { return false }
        return GameRowWords.shows(hit, crossOver: scope == .crossOver, filter: filter)
    }

    /// This tab's games found.
    private var tabHits: [Hit] { model.hits.filter { $0.crossOver == (scope == .crossOver) } }

    /// The filter Show All Games sets: All, or All fixes where every game of this tab plays without
    /// its fix, which All does not list.
    private var allFilter: GamesFilter {
        tabHits.contains { GameRowWords.shows($0, crossOver: scope == .crossOver, filter: .all) } ? .all : .allFixes
    }

    /// Whether a filter, Needs you or a search hides a game of this tab: then an
    /// empty list offers Show All Games, which always brings one back.
    private var narrowed: Bool {
        !tabHits.isEmpty && (filter != allFilter || model.onlyReview || searching)
    }

    private var searching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Why the list is empty, in a line (2.1.1: a search, Needs you, or the filter).
    private var emptyLine: String {
        if model.busy { return "Looking…" }
        if scope == .crossOver && !model.hits.contains(where: \.crossOver) {
            return "No game here is played in CrossOver." + (model.hits.contains(where: \.movable)
                ? " A game that both Steam for macOS and the Steam in CrossOver have can be moved here with Play in CrossOver Instead, in Games."
                : "")
        }
        if model.hits.isEmpty { return "No supported game found yet." }
        if searching {
            let words = search.trimmingCharacters(in: .whitespacesAndNewlines)
            if filter != .all { return "No game matches \"\(words)\" under this filter." }
            return "No game matches \"\(words)\"" + (model.onlyReview ? " among the games that need you." : ".")
        }
        if model.onlyReview {
            return filter == .all ? "No game needs you." : "No game that needs you is under \(filter.rawValue)."
        }
        switch filter {
        case .fixed: return "No game is fixed yet."
        case .notFixed: return "No game here is missing its fix."
        default: return "No game here."
        }
    }

    private var shownHits: [Hit] { model.hits.filter(shows) }

    /// How many games, or fixes under All fixes, the list shows.
    @ViewBuilder private var count: some View {
        if filter == .allFixes {
            Text("\(model.games.filter { GameRowWords.named($0.name, search) }.count) fix(es), \(Set(model.hits.filter(shows).map(\.game.name)).count) of their games here")
                .font(.appNote).foregroundStyle(.secondary)
        } else if !shownHits.isEmpty {
            Text("\(shownHits.count) game(s)").font(.appNote).foregroundStyle(.secondary)
        }
    }

    /// A fix installed from the window only (Game.byHand).
    private func byHand(_ hit: Hit) -> Bool { hit.game.byHand != nil }

    /// The selected games of this tab. The selection is the hits' own, and a game selected in the
    /// other tab is not acted on here.
    private var scoped: [Hit] { model.selected.filter { $0.crossOver == (scope == .crossOver) } }

    private var rows: [GameRow] {
        var rows = shownHits.map { GameRow(game: $0.game, hit: $0) }
        if filter == .allFixes && !model.onlyReview {
            // A game listed in the other tab is on this Mac too: not added as one that is not.
            let found = Set(model.hits.map(\.game.name))
            rows += model.games.filter { !found.contains($0.name) && (scope == .notProton || $0.besideTheGame)
                && GameRowWords.named($0.name, search) }
                .map { GameRow(game: $0, hit: nil) }
            rows.sort { $0.game.name.localizedCaseInsensitiveCompare($1.game.name) == .orderedAscending }
        }
        return rows
    }

    /// The table's selection is the hits' own, so the CrossOver tab's Install and Remove Selected,
    /// It Works…, Works Without the Fix…, Prefix and Diagnostics act on it. Games has no buttons that
    /// act on it since 2.1.1: each row's menus act on that row. Any row that is not blocked can be
    /// selected (the user, 2026-12-09): whether a fix goes in from here is asked by apply(), not by
    /// the selection. Until then a NotProton game whose fix goes in by itself could not be selected,
    /// and the buttons under the table never worked for it.
    /// Games keeps one selected row at most, one of those just added: a right click on a row of
    /// several selected ones hands the context menu all of them, and it opens only for one, so its
    /// menu and the row's ⋯ menu would not be the same (2.1.1).
    private var selection: Binding<Set<Hit.ID>> {
        Binding(get: { Set(model.hits.filter(\.selected).map(\.id)) },
                set: { ids in
                    var keep = ids
                    if scope == .notProton && ids.count > 1 {
                        let before = Set(model.hits.filter(\.selected).map(\.id))
                        let added = ids.subtracting(before)
                        let pick = model.hits.first(where: { added.contains($0.id) && $0.selectable })
                            ?? model.hits.first(where: { ids.contains($0.id) && $0.selectable })
                        keep = pick.map { [$0.id] } ?? []
                    }
                    for i in model.hits.indices {
                        model.hits[i].selected = keep.contains(model.hits[i].id) && model.hits[i].selectable
                    }
                })
    }

    /// The sentence beside Scan and Add Folder… in Games, with the button its line asks for.
    @ViewBuilder private var barLine: some View {
        let line = GameRowWords.bar(entry: model.gameFixesInstalled, agentOn: model.agentOn,
                                    byHand: shownHits.contains(where: byHand))
        Text(line.text).font(.appNote).foregroundStyle(line.orange ? Color.orange : Color.secondary)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        if let go = line.go { GoButton(go: go, model: model) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(scope == .crossOver ? "CrossOver" : "NotProton").font(.appTitle2.bold())
                if scope == .crossOver {
                    Text("The games you play in CrossOver. Their fixes go beside the game, in its own folder; a fix that needs more than that works only with NotProton. Quit a game before changing its fix.")
                        .font(.appCallout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    // One sentence, and the rest in its tooltip (2.1.1, from eliamarinen's PR 354).
                    Text("NotProton loads most fixes from its plugins, so a file check or an update in Steam leaves them alone.")
                        .font(.appCallout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(GameRowWords.headerHelp)
                }
                // CrossOver is CrossOver Preview alone from 2026-12-08 (the user): said where the games
                // played in it are, not only in Improvements.
                if scope == .crossOver && model.noCrossOverPreview {
                    Text("MacGameFix works with CrossOver Preview only. Install CrossOver Preview to keep using MacGameFix with CrossOver.")
                        .font(.appCallout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Button("Scan") { model.scan() }.disabled(model.busy)
                    .help(GameRowWords.scanHelp)
                Button("Add Folder…") { model.addFolder() }.disabled(model.busy)
                    .help(GameRowWords.addFolderHelp)
                Spacer()
                // A NotProton game's fix goes in with Game fixes and the agent (the user, 2026-12-08);
                // one installed from the window only has its own button in its row (2026-12-09).
                // Select All, Install Selected and Remove Selected are the CrossOver tab's alone.
                if scope == .notProton {
                    barLine
                } else {
                    Button("Select All") { selection.wrappedValue = Set(shownHits.filter(\.selectable).map(\.id)) }
                        .disabled(model.busy || !shownHits.contains(where: \.selectable))
                    Button("Install Selected") { model.apply(install: true, only: scoped) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.busy || scoped.isEmpty)
                    Button("Remove Selected") { model.apply(install: false, only: scoped) }
                        .disabled(model.busy || scoped.isEmpty)
                        .help("Takes the fix out of each selected game, and stops keeping it.")
                }
            }

            if let notice = model.libraryNotice {
                Text(notice).font(.appCallout).foregroundStyle(.orange)
            }

            HStack {
                Picker("Show", selection: $filter) {
                    ForEach(GamesFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                // A game by its name, inside the filter (2.1.1, from eliamarinen's PR 354): in Games only,
                // so the CrossOver tab, whose Select All and Remove Selected act on its rows, is as it was.
                if scope == .notProton {
                    TextField("Search games", text: $search, prompt: Text("Search games"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(minWidth: 100, maxWidth: 150)
                        .accessibilityLabel("Search games")
                        .help("Shows the games whose name has these letters, under the filter chosen.")
                    if searching {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .accessibilityLabel("Clear the search")
                            .help("Clear the search")
                    }
                }
                if !model.toReview.isEmpty || model.onlyReview {
                    Toggle("Needs you (\(model.toReview.count))", isOn: $model.onlyReview)
                        .font(.appCallout)
                        .help("Shows only the games that need you: a kept fix that failed, or a fix installed by hand that needs installing again.")
                }
                Spacer()
                // In Games the count is under the table: with the search this line would need about
                // 797 pt under All fixes (AppKit's controls of these titles, measured 2026-12-14), and
                // the window's least width leaves 688.
                if scope == .crossOver { count }
            }
            if rows.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text(emptyLine).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    // Every game back, when a filter, the review toggle or a search left none (2.1.1).
                    if !model.busy && narrowed {
                        Button("Show All Games") {
                            filter = allFilter
                            search = ""
                            model.onlyReview = false
                        }
                        .help("Shows every game found in this tab, with no search and not only the games that need you.")
                    }
                    Text("Supported: " + model.games.filter { scope == .notProton || $0.besideTheGame }
                            .map(\.name).joined(separator: ", "))
                        .font(.appNote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                Table(rows, selection: selection) {
                    TableColumn("Game") { row in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(row.game.name).fontWeight(.semibold)
                                if row.game.testing != nil || row.game.supportStatus == "WIP" {
                                    Text(row.game.supportStatus == "WIP" ? "WIP" : "Testing")
                                        .font(.appSmall.bold())
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(.orange.opacity(0.2), in: Capsule())
                                        .foregroundStyle(.orange)
                                        // The capsule's own tooltip over the cell's (WIP keeps the cell's).
                                        .help(row.game.supportStatus == "WIP"
                                              ? (row.hit.map { $0.folder.path + "\n\n" } ?? "") + row.game.why + row.game.aboutTesting
                                              : GameRowWords.testingHelp(row.hit))
                                }
                            }
                            Text(row.game.symptom).font(.appNote).foregroundStyle(.secondary).lineLimit(2)
                            // Its fix being installed: the step, the progress and Stop, here, where there is
                            // room (the Status column is about 170 pt).
                            if let hit = row.hit, let running = model.running, running.id == hit.id {
                                RunningRow(running: running, model: model)
                            }
                            // What the game runs with in NotProton: MacGameFix's rows on for it. That none
                            // is on is said only of a game whose fix goes in with rows (GameRowWords.rowsLine),
                            // where it is something to know; elsewhere it is what is expected (2.1.1).
                            if let hit = row.hit, !hit.crossOver, let on = model.rowsOn(hit),
                               let line = GameRowWords.rowsLine(hit, on: on) {
                                Text(line)
                                    .font(.appNote).foregroundStyle(on.isEmpty ? Color.secondary : Color.accentColor).lineLimit(2)
                                    .help("MacGameFix's rows switched on for the game in its Steam launch options, "
                                          + "which NotProton's options for the game write.")
                            }
                            // Its last log (the user, 2026-12-08): what MacGameFix or its agent last
                            // did with the fix, and the log the fix writes as the game runs.
                            if let hit = row.hit, !hit.crossOver {
                                // A failure the Status cell says in orange already, with Report on GitHub…,
                                // is said there alone (2.1.1).
                                if let e = model.lastEvent(hit), !GameRowWords.sameFailure(e, model.keptLine(hit)) {
                                    Text("Last: " + e.date.formatted(date: .abbreviated, time: .shortened) + ", " + e.message)
                                        .font(.appNote).foregroundStyle(e.failed ? Color.orange : Color.secondary).lineLimit(2)
                                        .help(e.message)
                                }
                                ForEach(model.fixLogs[hit.id] ?? [], id: \.path) { log in
                                    HStack(spacing: 6) {
                                        Text(log.name + (log.modified.map { ", " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
                                             + (log.lines.last.map { ": " + $0 } ?? ""))
                                            .font(.appNote).foregroundStyle(.secondary).lineLimit(1)
                                            .help(log.error.map { "It cannot be read: " + $0 } ?? log.path)
                                        if let url = log.url, log.error == nil {
                                            Button("Open Log") { NSWorkspace.shared.open(url) }
                                                .buttonStyle(.link).font(.appNote)
                                        }
                                    }
                                }
                            }
                            // Where the game is played, moved game by game where both Steams list its
                            // library and its fix goes beside the game (the user, 2026-12-08).
                            if let hit = row.hit, scope == .notProton, hit.movable {
                                Button("Play in CrossOver Instead") { model.setPlaysInCrossOver(hit, true) }
                                    .buttonStyle(.link).font(.appNote).disabled(model.busy)
                                    .help("For playing it with the Steam in CrossOver, which has this game too. The game "
                                          + "moves to the CrossOver tab, and Game fixes no longer installs or keeps its fix. "
                                          + "Install Selected there puts the fix beside the game and takes its NotProton plugin out. "
                                          + "MacGameFix works with CrossOver Preview only.")
                            }
                            if let hit = row.hit, scope == .crossOver, hit.crossOver, hit.shared {
                                Button("Play with NotProton Instead") { model.setPlaysInCrossOver(hit, false) }
                                    .buttonStyle(.link).font(.appNote).disabled(model.busy)
                                    .help("The game moves back to Games, where its fix goes into NotProton's plugins and out "
                                          + "of the game's folder, since both would load under NotProton. Games says what moves it.")
                            }
                            if row.game.instructions != nil {
                                Button("Special Instructions…") { instructionsFor = row.game }
                                    .buttonStyle(.link).font(.appNote)
                                    .help("What this fix needs from you besides installing it, such as launch options.")
                            }
                        }
                        .padding(.vertical, 3)
                        .help((row.hit.map { $0.folder.path + "\n\n" } ?? "") + row.game.why + row.game.aboutTesting)
                    }
                    .width(min: 150, ideal: 160)
                    TableColumn("Requires") { row in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.game.requirementNote ?? "—").font(.appNote).foregroundStyle(.secondary).lineLimit(3)
                                .help(row.game.requirementNote ?? "")
                            ForEach(scope == .crossOver ? model.missingImprovements(row.game) : []) { part in
                                HStack(spacing: 4) {
                                    Label("\(part.title) is not installed", systemImage: "exclamationmark.triangle.fill")
                                        .labelStyle(.titleAndIcon).font(.appNote).foregroundStyle(.orange).lineLimit(2)
                                    Button("Install…") { model.setAllEngine(part, true) }
                                        .controlSize(.mini).disabled(model.busy)
                                }
                                .help("This game's fix needs the \(part.title) improvement in the CrossOver that runs it. "
                                      + "Install puts it into every CrossOver it is available for, as All does in Improvements.")
                            }
                        }
                    }
                    .width(min: 100, ideal: 110)
                    // Wider than Requires and Goes into (2.1.1): its orange lines were cut after three
                    // lines at 120 pt. The table puts 17 pt beside each of its five columns (85 pt),
                    // and the window is 720 pt wide at least, 688 pt inside its padding: the ideal
                    // widths add up to 599 pt (684 pt with the spacing), the minimums to 559 pt (644 pt).
                    // In 2.1.0 the ideal widths were 644 pt (729 pt), and Goes into was cut at 720 pt.
                    TableColumn("Status") { row in
                        // Games' rows have their ⋯ menu here, in a cell both tabs have: a column of its
                        // own would be empty in the CrossOver tab, and an `if` between columns needs
                        // macOS 14.4.
                        if let hit = row.hit { GameStatusCell(hit: hit, model: model, menu: scope == .notProton) }
                        else { Text("Not on this Mac").foregroundStyle(.secondary) }
                    }
                    .width(min: 140, ideal: 150)
                    TableColumn("Keep") { row in
                        // A fix installed from the window only is never kept: a hand, not a greyed box
                        // (the column is 44 pt, too narrow for words).
                        if let hit = row.hit, let help = GameRowWords.byHandHelp(hit.game) {
                            Image(systemName: "hand.raised").foregroundStyle(.secondary)
                                .accessibilityLabel("By hand")
                                .help(help)
                        } else if let hit = row.hit, scope == .crossOver {
                            Toggle("Keep the fix for \(hit.game.name)",
                                   isOn: Binding(get: { model.isKept(hit) }, set: { model.setKept(hit, $0) }))
                                .labelsHidden()
                                .toggleStyle(.checkbox)
                                .disabled((!hit.keepable && !model.isKept(hit)) || model.busy)
                                .help("Keep it applied: put it back after a game update. Remove Selected turns it off.")
                        } else if let hit = row.hit {
                            // A switch that reads on for every game MacGameFix takes up (the user,
                            // 2026-12-14): off means "leave this game out", and turning it off takes
                            // a fix in place out, after asking (Model.setKeepSwitch).
                            let on = model.keepOn(hit)
                            Toggle("Keep the fix for \(hit.game.name)",
                                   isOn: Binding(get: { model.keepOn(hit) }, set: { model.setKeepSwitch(hit, $0) }))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .disabled((!hit.keepable && !on) || model.busy)
                                .help(GameRowWords.keepHelp(hit, on: on, canTurnOn: hit.keepable, entry: model.gameFixesInstalled,
                                                            agentOn: model.agentOn, declined: model.isDeclined(hit)))
                                .accessibilityLabel("Keep the fix for \(hit.game.name)")
                        }
                    }
                    .width(44)
                    TableColumn("Goes into") { row in
                        if let hit = row.hit { GamePrefixCell(hit: hit, model: model) }
                        else { Text("—").font(.appNote).foregroundStyle(.secondary) }
                    }
                    .width(min: 125, ideal: 135)
                }
                .frame(minHeight: 260)
                .contextMenu(forSelectionType: String.self) { ids in
                    if ids.count == 1, let hit = model.hits.first(where: { ids.contains($0.id) }) {
                        // In Games, the row's ⋯ menu (GameRowMenu). The CrossOver tab's has the prefix's
                        // items alone, as before.
                        if scope == .notProton {
                            GameRowMenu(hit: hit, model: model)
                        } else if model.steamPlayPrefix(hit) != nil {
                            PrefixRunItems(hit: hit, model: model)
                        }
                    }
                }
            }

            // Games' count, where the CrossOver tab has its bar.
            if scope == .notProton && !rows.isEmpty {
                HStack { Spacer(); count }
            }

            // Under the table in the CrossOver tab alone, not in the toolbar above: with these two its
            // seven buttons come to about 790 pt (AppKit's push buttons of those titles, measured
            // 2026-10-23), and the window's least width leaves 688. Games reports from each row's
            // menus since 2.1.1 (from eliamarinen's PR 354).
            if scope == .crossOver {
                HStack {
                    Text("Played a game? Select it to report that its fix works, or that it works without it.")
                        .font(.appNote).foregroundStyle(.secondary)
                    Spacer()
                    if model.selected.count == 1, model.selected.first?.game.exe.lowercased() == "forzahorizon6.exe" {
                        Menu("Diagnostics") {
                            Button("Enable HUD and Counters") { model.setFH6Diagnostics(true) }
                            Button("Disable HUD and Counters") { model.setFH6Diagnostics(false) }
                        }
                        .disabled(model.busy)
                        .help("For the next FH6 launch. Quit Steam first so its settings can be saved safely.")
                    }
                    if model.selected.count == 1, let hit = model.selected.first, model.steamPlayPrefix(hit) != nil {
                        PrefixRunMenu(hit: hit, model: model, title: "Prefix")
                    }
                    Button("It Works…") { model.fixReport(.works) }
                        .disabled(model.busy || model.fixReportHit(.works) == nil)
                        .help("For one selected game whose fix is installed: saves its fix report and opens a new issue "
                              + "on GitHub that says the fix works, for the list of verified games, with the game, the "
                              + "versions and the fix's own log filled in, and where it runs when its folder shows it.")
                    Button("Works Without the Fix…") { model.fixReport(.without) }
                        .disabled(model.busy || model.fixReportHit(.without) == nil)
                        .help("For one selected game whose fix is not installed: saves its fix report and opens a new "
                              + "issue on GitHub that says the game works without the fix, with the game and the versions "
                              + "filled in. Remove the fix and play the moment it was for first.")
                }
            }
        }
        .sheet(item: $instructionsFor) { InstructionsSheet(game: $0) }
        // Special Instructions in the alert before an install by hand (Model.installByHand).
        .onChange(of: model.instructionsAsked) { _, game in
            guard let game, scope == .notProton else { return }
            model.instructionsAsked = nil
            instructionsFor = game
        }
        // A row the search hides is let go too.
        .onChange(of: search) { _, _ in
            for i in model.hits.indices where model.hits[i].selected && !shows(model.hits[i]) {
                model.hits[i].selected = false
            }
        }
        // A row selected in the other tab is let go, so that nothing here acts on a game not shown.
        .onAppear {
            for i in model.hits.indices where model.hits[i].selected && model.hits[i].crossOver != (scope == .crossOver) {
                model.hits[i].selected = false
            }
        }
    }
}

/// The button a line of Games asks for: the tab that has what it needs, brought forward.
struct GoButton: View {
    let go: GameRowWords.Go
    @ObservedObject var model: Model

    var body: some View {
        Button(go.rawValue) { model.tab = go == .improvements ? .improvements : .settings }
            .buttonStyle(.link).font(.appNote)
            .help(go == .improvements ? "Game fixes is in Improvements › NotProton plugins."
                                      : "Run from the menu bar is in Settings.")
    }
}

/// Run a program in a game's NotProton prefix: one picked now, or the last one again.
struct PrefixRunItems: View {
    let hit: Hit
    @ObservedObject var model: Model

    var body: some View {
        Button("Run a Program in This Game's Prefix…") { model.runInPrefix(hit) }
            .disabled(model.busy)
            .help("Runs a Windows program, such as a mod installer or a mod manager, inside this game's NotProton "
                  + "prefix with the runner the game uses. Quit the game first.")
        if let last = model.lastPrefixProgram(hit) {
            Button("Run \(last.lastPathComponent) Again") { model.runInPrefix(hit, program: last) }
                .disabled(model.busy)
                .help(last.path)
        }
    }
}

/// The same, as a menu under the CrossOver tab's table for the one selected game (Games has its rows' menus).
struct PrefixRunMenu: View {
    let hit: Hit
    @ObservedObject var model: Model
    let title: String

    var body: some View {
        Menu(title) { PrefixRunItems(hit: hit, model: model) }
            .fixedSize()
            .disabled(model.busy)
            .help("Run a Windows program, such as a mod installer or a mod manager, in \(hit.game.name)'s NotProton prefix.")
    }
}

/// A row's actions in Games, for its ⋯ menu and its context menu alike (2.1.1, from eliamarinen's
/// PR 354): the items of GameRowWords.rowItems, in their order, a divider between their groups.
struct GameRowMenu: View {
    let hit: Hit
    @ObservedObject var model: Model

    var body: some View {
        let items = GameRowWords.rowItems(hit, declined: model.isDeclined(hit), prefix: model.steamPlayPrefix(hit) != nil)
        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
            if i > 0 && items[i - 1].group != item.group { Divider() }
            switch item {
            // A fix installed from the window only is taken out here; the CrossOver tab keeps Remove
            // Selected. Whatever the game's prefix.
            case .removeByHand:
                Button(item.title) { model.removeByHand(hit) }.disabled(model.busy)
            // A fix that goes in by itself, in place: put in again now, whatever its Keep.
            case .installAgain:
                Button(item.title) { model.installByHand(hit, again: true) }.disabled(model.busy)
            // One that is out: in now, and kept.
            case .installNow:
                Button(item.title) { model.installNow(hit) }.disabled(model.busy)
            // And taken out, with its Keep off so nothing puts it back.
            case .removeByItself:
                Button(item.title) { model.removeByItself(hit) }.disabled(model.busy)
            case .runInPrefix:
                PrefixRunItems(hit: hit, model: model)
            case .report(let kind, let on):
                Button(item.title) { model.fixReport(kind, for: hit) }
                    .disabled(model.busy || !on)
                    .help(GameRowWords.reportHelp(kind))
            case .fh6Diagnostics(let on):
                Menu(item.title) {
                    Button("Enable HUD and Counters") { model.setFH6Diagnostics(true, for: hit) }
                    Button("Disable HUD and Counters") { model.setFH6Diagnostics(false, for: hit) }
                }
                .disabled(model.busy || !on)
                .help("For the next FH6 launch. Quit Steam first so its settings can be saved safely.")
            }
        }
    }
}

/// The ⋯ button that opens a row's menu in Games, beside its state.
struct GameRowMenuButton: View {
    let hit: Hit
    @ObservedObject var model: Model

    var body: some View {
        Menu {
            GameRowMenu(hit: hit, model: model)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions for \(hit.game.name)")
        .help("More actions for \(hit.game.name). A right click on the row opens the same menu.")
    }
}

/// A fix the window is installing or removing, as its row shows it (RunningRow): the installer's
/// step ("[n/m] …") and progress (MGVF-PROGRESS), when either last moved, whether it waits for another
/// install (InstallLock), and its Stop (RunControl).
struct Running {
    let id: Hit.ID
    let game: Game
    /// An install, not a removal: only an install offers Stop, and the row and the quit alert say which.
    let install: Bool
    let control: RunControl
    let started = Date()
    var lastMove = Date()
    var step: GameRowWords.Step?
    var fraction: Double?
    var waiting = false
    var stopping = false
}

/// What the sheet after an install that worked shows (MGVF-BY-HAND-AFTER): the lines its installer
/// wrote after "installed", and whether this install quit Steam, which the person opens again there.
struct BeforePlay: Identifiable {
    let id = UUID()
    let game: String
    let title: String
    let lines: [String]
    let steamQuit: Bool
}

/// Under the game's name while its fix is installed (the Status column is too narrow): the step and
/// its progress, Stop where the catalog offers it, and, as time goes by, that it still works and
/// that the window can be closed. Stop is not tied to busy: it is the one thing to do meanwhile.
struct RunningRow: View {
    let running: Running
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if running.fraction == nil || running.waiting || running.stopping {
                    ProgressView().controlSize(.small)
                }
                Text(running.waiting ? "Waiting for another install to finish…"
                     : running.stopping ? "Stopping…"
                     : GameRowWords.stepText(running.step, fraction: running.fraction, install: running.install))
                    .font(.appNote).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                // A removal has no Stop: only an install's steps say where nothing is changed yet.
                if running.install && running.game.byHandStop != nil {
                    let can = GameRowWords.canStop(running.game, step: running.step)
                    Button("Stop") { model.stopInstall() }
                        .controlSize(.small)
                        .disabled(running.waiting || running.stopping || !can)
                        .help(can ? "Stops it. Nothing the game reads is changed." : GameRowWords.cannotStop)
                }
            }
            if let fraction = running.fraction, !running.waiting, !running.stopping {
                ProgressView(value: fraction).frame(maxWidth: 220)
            }
            // Read every five seconds: no timer of the model's.
            TimelineView(.periodic(from: .now, by: 5)) { context in
                let lines = running.waiting || running.stopping ? []
                    : GameRowWords.runningLines(sinceStart: context.date.timeIntervalSince(running.started),
                                                sinceMove: context.date.timeIntervalSince(running.lastMove))
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines, id: \.self) { line in
                        Text(line).font(.appNote).foregroundStyle(.secondary)
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.top, 2)
    }
}

/// The sheet after an install that worked of a fix that asks something of the person before playing
/// (MGVF-BY-HAND-AFTER, FC 27's "Before you play"): the installer's lines after "installed", each a
/// paragraph, one that starts "WARNING: " in orange; Open Steam Again where the install quit Steam;
/// and Done. Until 2026-12-09 these lines were in the log alone.
struct BeforePlaySheet: View {
    let what: BeforePlay
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(what.game): \(what.title.prefix(1).lowercased() + what.title.dropFirst())")
                .font(.appTitle3.bold())
                .padding([.horizontal, .top], 20).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(what.lines.enumerated()), id: \.offset) { _, line in
                        let warning = line.hasPrefix("WARNING: ")
                        Text(warning ? String(line.dropFirst("WARNING: ".count)) : line)
                            .foregroundStyle(warning ? Color.orange : Color.primary)
                            .fontWeight(warning ? .semibold : .regular)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 12)
            }
            Divider()
            HStack {
                if what.steamQuit {
                    Button("Open Steam Again") {
                        if let steam = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") {
                            NSWorkspace.shared.openApplication(at: steam, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                    .help("MacGameFix quit Steam to change the game's launch options.")
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 520, idealWidth: 620, minHeight: 320, idealHeight: 440)
    }
}

/// What Show Details… under a failed install or removal shows: that run's lines, as the installer
/// wrote them, with the line the row says.
struct WhatHappened: Identifiable {
    let id = UUID()
    let game: String
    let line: String
    let lines: [String]

    init(_ hit: Hit) {
        game = hit.game.name
        line = hit.outcome ?? ""
        lines = hit.outcomeLines ?? []
    }
}

/// The sheet "What happened": the row's failure line, every line of that install or removal, and
/// Copy, Report on GitHub… (a filled-in issue nothing sends until the person submits it) and Done.
struct WhatHappenedSheet: View {
    let what: WhatHappened
    let catalog: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(what.game): what happened").font(.appTitle3.bold())
                Text(what.line).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            .padding([.horizontal, .top], 20).padding(.bottom, 12)
            ScrollView {
                Text(what.lines.isEmpty ? "The installer wrote nothing." : what.lines.joined(separator: "\n"))
                    .font(.system(.callout, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .background(Color(nsColor: .textBackgroundColor))
            Divider()
            HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(what.lines.joined(separator: "\n"), forType: .string)
                }
                Button("Report on GitHub…") {
                    NSWorkspace.shared.open(Report.url(game: what.game, problem: what.line, output: what.lines, catalog: catalog))
                }
                .help("Opens a new issue on GitHub with these lines filled in. Nothing is sent until you submit it.")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 560, idealWidth: 680, minHeight: 360, idealHeight: 480)
    }
}

/// A game's state, and below it what went wrong: the last install, what stops the
/// buttons, or the agent's background attempt with its report.
struct GameStatusCell: View {
    let hit: Hit
    @ObservedObject var model: Model
    /// Its row's ⋯ menu beside the state: in Games, not in the CrossOver tab.
    var menu = false

    /// The state, in a word or two.
    @ViewBuilder private var state: some View {
        // Greyed, not hidden: the game is there, and the reason says what to do (the user,
        // 2026-12-08: in the CrossOver tab such a game shows "Works only with NotProton").
        if hit.onlyNotProton {
            Text("Works only with NotProton").foregroundStyle(.secondary)
        } else if hit.notBesideYet {
            // In NotProton's plugins, which a bottle never loads (the CrossOver tab's Goes into
            // says Install Selected moves it): not "Installed", which read as fixed.
            Text("Not beside the game yet").foregroundStyle(.orange)
        } else {
            let label = GameRowWords.label(hit)
            Text(label.text).foregroundStyle(label.color)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if menu {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    state
                    Spacer(minLength: 0)
                    GameRowMenuButton(hit: hit, model: model)
                }
            } else {
                state
            }
            // A fix installed from the window only has its button here, as Requires has Install…
            // for an improvement (the user, 2026-12-09): no selecting and no Install Selected.
            if let title = GameRowWords.button(hit) {
                // Bordered: in a Table row a plain button draws as grey text, which read as a label
                // and not as something to click (seen in a dev build, 2026-12-09).
                Button(title) { model.installByHand(hit) }
                    .buttonStyle(.bordered).controlSize(.small).disabled(model.busy)
                    .help(hit.game.byHand ?? "Puts the fix in again now, for this game alone.")
            }
            // What it does and what it takes, under a fix installed from the window only that is not
            // in yet (MGVF-BY-HAND-LINE): Ori's "Stops the hitching… Takes 5 to 30 minutes…".
            if let line = GameRowWords.byHandLine(hit) {
                // A Table row is only as tall as a limit asks: with none it is one line.
                Text(line).font(.appNote).foregroundStyle(.secondary)
                    .lineLimit(5).fixedSize(horizontal: false, vertical: true).help(line)
            }
            // What went wrong in the last install or removal, in the installer's words
            // (GameRowWords.failure), and every line of that run behind Show Details…. A Stop the
            // person asked for is grey: nothing went wrong.
            if let o = hit.outcome {
                Text(o).font(.appNote).foregroundStyle(hit.outcomeStopped ? Color.secondary : Color.orange).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true).help(o)
                // A Stop the person asked for is no failure to look into or report.
                if hit.outcomeLines != nil && !hit.outcomeStopped {
                    Button("Show Details…") { model.whatHappened = WhatHappened(hit) }
                        .font(.appNote).buttonStyle(.link)
                }
            }
            // A NotProton game that plays without its fix says so, its installer's reason in the help.
            if let b = hit.blocker.map(GameRowWords.sentence), !hit.notNeededHere {
                // Waiting for a recipe is not a fault: a catalog update ends it. Nor is a fix not needed.
                // The game's first start is the person's to make: orange (the user, 2026-12-09).
                let tone = GameRowWords.blockerTone(hit)
                Text(b).font(.appNote).foregroundStyle(tone == .orange ? Color.orange : tone == .grey ? Color.secondary : Color.red)
                    .lineLimit(3).help(b)
            }
            // What the installer says of a fix half in place, one to do again or an older build (its
            // "Why:" line), where no blocker says it already: what is missing, what changed.
            if let why = GameRowWords.why(hit) {
                // A catalog's own line (MGVF-BY-HAND-BROKEN-LINE) keeps the installer's reason in its help.
                // A fix installed by hand is never cut short: what it says is what the person does next
                // (FC 27's line, Ori's caveat after a game update).
                let help = why.text + (hit.game.byHandBrokenLine == why.text ? (hit.note.map { "\n\n" + GameRowWords.sentence($0) } ?? "") : "")
                Text(why.text).font(.appNote).foregroundStyle(why.orange ? Color.orange : Color.secondary)
                    .lineLimit(hit.game.byHand != nil && !hit.crossOver ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true).help(help)
            }
            // Where the person gets what the row's button asks for (MGVF-BY-HAND-PAGE): FC 27's Live
            // Editor's Page, for the version made for the game's update.
            if let page = GameRowWords.page(hit) {
                Button(page.title) { NSWorkspace.shared.open(page.url) }
                    .controlSize(.mini).help(page.url.absoluteString)
            }
            // What happens next to a fix that goes in by itself (GameRowWords.next), with the tab it
            // asks for: Keep switched on or off changes it at once.
            if let line = model.nextLine(hit) {
                Text(line.text).font(.appNote).foregroundStyle(line.orange ? Color.orange : Color.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .help(hit.notNeededHere ? (hit.note ?? line.text) : line.text)
                if let go = line.go { GoButton(go: go, model: model) }
            }
            if let line = model.keptLine(hit), line.word == "Failed" {
                let detail = "In the background: \(line.detail ?? "the fix did not take.")"
                Text(detail).font(.appNote).foregroundStyle(.orange).lineLimit(2).help(detail)
                if let r = line.report, let url = URL(string: r) {
                    Button("Report on GitHub…") { NSWorkspace.shared.open(url) }.font(.appNote).buttonStyle(.link)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// Where a fix that writes registry keys, or puts DLLs into a prefix, goes: a menu
/// of every prefix and bottle found, any number of them checked. Two bottles of the
/// same name (CrossOver's and another root's) are told apart by their folder.
struct GamePrefixCell: View {
    let hit: Hit
    @ObservedObject var model: Model

    /// The places offered, by where the game is played (Game.places): its bottles for a game of
    /// CrossOver's, the prefix NotProton keeps for any other.
    private var places: [Prefix] { hit.prefixes }

    /// Whether installing into this prefix puts rows into NotProton's plugins. Not for a fix
    /// with a choice of way: its places are named here only where the plugins cannot be used,
    /// and there it goes beside the game. (NieR's row read "NotProton's plugins" as plain text
    /// in exactly that case, with no way to choose them, 2026-12-04.)
    private func rowsGoIn(_ p: Prefix) -> Bool {
        p.kind == .steamPlay && hit.game.hasRows && !hit.game.hasRowWay
    }

    /// Why the plugins are not offered, in sight: an item that is off in a menu says nothing,
    /// and its reason was only in the help (a game on NotProton's FEX tool looked as if the
    /// choice were missing, 2026-12-04). The cause here, the whole sentence with what to do
    /// in the help.
    @ViewBuilder private var noPlugins: some View {
        if pluginsOnly, !hit.rowCan, let why = hit.rowWhy {
            Text("No plugins: " + (why.components(separatedBy: ": ").first ?? why))
                .font(.appSmall).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .help("NotProton's plugins cannot be used here: " + why + ".")
        }
    }

    /// A prefix NotProton keeps, for a fix that puts rows into NotProton: what the person
    /// chooses there is NotProton's plugins, not a prefix. With two such prefixes, each by
    /// its app id.
    private func name(_ p: Prefix) -> String {
        if rowsGoIn(p) {
            return places.filter({ $0.kind == .steamPlay }).count > 1
                ? "NotProton's plugins (\(p.path.deletingLastPathComponent().lastPathComponent))" : "NotProton's plugins"
        }
        guard hit.prefixes.filter({ $0.label == p.label }).count > 1 else { return p.label }
        let root = p.path.deletingLastPathComponent()
        return p.label + " (" + root.deletingLastPathComponent().lastPathComponent + "/" + root.lastPathComponent + ")"
    }

    /// Where a prefix fix goes, in words: its rows into NotProton's plugins and the rest into
    /// the prefix NotProton keeps for the game, or all of it into a CrossOver bottle.
    private func placeHelp(_ p: Prefix?) -> String {
        guard let p else { return hit.game.prefixWhat + " no prefix found." }
        if rowsGoIn(p) {
            return "Its rows go into NotProton's plugins and are switched on for this game in Steam's launch options; "
                + "what it keeps in the prefix goes into the one NotProton keeps for the game ("
                + p.path.deletingLastPathComponent().lastPathComponent + ")."
        }
        return hit.game.prefixWhat + " " + p.label + "."
    }

    /// What each way means, where the fix is now when that is the other one, and why
    /// NotProton's row cannot be used here when it cannot.
    private func wayHelp(_ now: String) -> String {
        var text: String
        if hit.game.inPrefix {
            text = now == "plugin"
                ? "The fix's DLLs stay in NotProton's plugins: NotProton copies them into the game's prefix at each start, and its row is switched in the game's Compatibility page."
                : "The fix's DLLs and overrides go into the game's prefix, once, by this install."
        } else {
            text = now == "plugin"
                ? "NotProton loads the fix into the game: nothing goes into the game's folder, so a file verification or a game update in Steam leaves the fix alone."
                : "The fix goes beside the game, in its folder, as it does on CrossOver. A file verification or a game update in Steam can take it out."
        }
        if let installed = hit.way, installed != now {
            text += " It is installed " + (installed == "plugin" ? "in NotProton's plugins" : hit.game.inPrefix ? "in the game's prefix" : "in the game's folder")
                + " now" + (model.whatMoves(hit).map { "; " + $0 + "." } ?? ".")
        }
        if !hit.rowCan, let why = hit.rowWhy { text += " NotProton's plugins cannot be used here: " + why + "." }
        return text
    }

    /// A NotProton game whose fix NotProton's row can load: it goes there alone (the user,
    /// 2026-12-08), so there is no choice to offer.
    private var pluginsOnly: Bool { !hit.crossOver && hit.game.hasRowWay }

    var body: some View {
        if hit.game.inApp {
            Text("Its app").font(.appNote).foregroundStyle(.secondary)
                .help("Changes the game's executable and signs it again ad hoc; the original is kept in MacGameFix's app-backup folder.")
        } else if pluginsOnly {
            VStack(alignment: .leading, spacing: 2) {
                Text("NotProton's plugins").font(.appNote).foregroundStyle(.secondary)
                    .help(wayHelp("plugin"))
                // A fix put beside the game by an earlier MacGameFix, or while the game was played in
                // CrossOver, with what moves it (Model.whatMoves): nothing, where the plugins cannot
                // load it, and noPlugins below says why. Up to five lines, and the whole of it on
                // hover: what moves it is the point of the line, and at the column's least width
                // (125 pt, less the cell's padding) its longest form takes four or five (the review
                // of PR 3: two cut it off).
                if let way = hit.way, way != "plugin" {
                    let line = "Now " + (hit.game.inPrefix ? "in its prefix" : "beside the game")
                        + (model.whatMoves(hit).map { "; " + $0 } ?? "")
                    Text(line)
                        .font(.appSmall).foregroundStyle(.secondary).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                        .help(line)
                }
                noPlugins
            }
        } else if hit.crossOver && hit.game.besideTheGame {
            // Played in CrossOver: beside the game alone, with no choice of way (the user, 2026-12-08).
            VStack(alignment: .leading, spacing: 2) {
                Text("Beside the game").font(.appNote).foregroundStyle(.secondary)
                    .help("The fix goes into the game's own folder. A file check or an update in Steam can take it out; "
                          + "Keep puts it back.")
                // In NotProton's plugins, where it was while the game was played with NotProton: a
                // bottle never loads them, and Install Selected moves it.
                if hit.way == "plugin" {
                    Text("Now in NotProton's plugins; Install Selected moves it")
                        .font(.appSmall).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .help("A bottle does not load NotProton's plugins. Install Selected puts the fix beside the game "
                              + "and takes it out of the plugins.")
                }
            }
        } else if hit.onlyNotProton && !hit.leftover {
            // Nothing goes in here. With something left of an earlier install, where it is, below,
            // so that Remove Selected can be pointed at it.
            Text("—").font(.appNote).foregroundStyle(.secondary)
        } else if !hit.game.needsPrefix {
            Text(hit.game.inPrefix ? "Its prefix" : "Its folder").font(.appNote).foregroundStyle(.secondary)
        } else if places.count <= 1 {
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.chosen.first.map(name) ?? "—").font(.appNote).foregroundStyle(.secondary).lineLimit(2)
                    .help(placeHelp(hit.chosen.first))
                noPlugins
            }
        } else {
            Menu {
                ForEach(places) { p in
                    Toggle(name(p), isOn: Binding(get: { hit.chosen.contains(p) },
                                                  set: { on in model.choosePrefix(hit, p, on) }))
                }
            } label: {
                Text(hit.chosen.isEmpty ? "Choose…"
                     : hit.chosen.count == 1 ? name(hit.chosen[0]) : "\(hit.chosen.count) places")
                    .font(.appNote)
            }
            .disabled(model.busy)
            .help(hit.chosen.count == 1 ? placeHelp(hit.chosen[0])
                  : hit.game.prefixWhat + ": " + (hit.chosen.isEmpty ? "none chosen" : hit.chosen.map(name).joined(separator: ", ")) + ".")
        }
    }
}

/// The Wine modules: the part of MacGameFix that does change CrossOver. Each
/// CrossOver has a switch, and the switch is the action; the tab also has the
/// modules' own updates.
/// Improvements: what MacGameFix changes in CrossOver itself, one section each with
/// a switch per CrossOver, then Game Mode, which changes nothing in CrossOver, and the
/// updates they share.
struct EngineView: View {
    @ObservedObject var model: Model

    var body: some View {
        Form {
            if !model.appManagementBlocked.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("macOS does not let MacGameFix change "
                              + ListFormatter.localizedString(byJoining: model.appManagementBlocked) + ".",
                              systemImage: "lock.shield")
                        Text("Turn MacGameFix on in System Settings › Privacy & Security › App Management, then check again. "
                             + "Releases signed with MacGameFix's Developer ID are expected to keep this permission across updates; the first update from a release made before the Developer ID, or a build not signed with it, may need it turned on again.")
                            .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Spacer()
                            Button("Check Again") { model.checkAppManagement() }
                            Button("Open App Management…") { model.openAppManagement() }
                                .keyboardShortcut(.defaultAction)
                        }
                    }
                }
            }

            // First: under NotProton the plugins are how a game gets MacGameFix's fixes, and they
            // were the last but one section of the tab (the user, 2026-12-08).
            NotProtonPluginsSection(model: model)


            Section {
                if model.fansState == .noFans {
                    // A MacBook Air: nothing to switch (the user, 2026-12-14).
                    Text("This Mac has no fans: macOS cools it by slowing the chip. Nothing to install.")
                        .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if model.fansPresent {
                        LabeledContent("A fan helper is installed, with nothing to do here") {
                            Button("Remove…") { model.setFans(false) }.disabled(model.busy)
                        }
                    }
                } else {
                    // The switch turns the function on, which is the helper installed. Its words were "Run
                    // the fans at full speed for the games that ask", which read as the games' own switch
                    // (the user, 2026-11-28). From helper version 5 every game has the fans, and a game is
                    // left to macOS in NotProton (the user, 2026-12-14).
                    Toggle("Enable Fans at full speed", isOn: Binding(
                        get: { model.fansState != .absent }, set: { model.setFans($0) }))
                        .disabled(model.busy)
                        .help("Installs a small helper that turns the fans to their maximum while any game NotProton runs "
                              + "is open, and back to automatic when it closes. macOS asks for your password, because "
                              + "only an administrator can set the fans. It can only raise them.")
                    Text("Runs the fans at full speed for every game NotProton runs, recomps included. It installs a "
                         + "helper that runs as administrator from the Mac's start, in /Library/PrivilegedHelperTools "
                         + "with its LaunchDaemon. macOS asks for your password. Off removes it.")
                        .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if model.fansState == .outdated {
                        LabeledContent("This MacGameFix carries a newer helper") {
                            Button("Update…") { model.setFans(true) }.disabled(model.busy)
                        }
                        .foregroundStyle(.orange)
                        if model.fansOldRule {
                            Text("Until it is updated, the fans run at full speed only for the games with Max fan speed switched on.")
                                .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if model.fansState != .absent && !model.fansLine.isEmpty {
                        Text(model.fansLine).font(.appNote).foregroundStyle(.secondary)
                    }
                }
                if !model.fansError.isEmpty {
                    Text(model.fansError).font(.appNote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                // A Mac with no fans has no fans to raise: its summary says what the section is for.
                ImprovementHeader(symbol: "fan", title: "Fans",
                                  summary: model.fansState == .noFans
                                      ? "Fans at full speed while a game runs, on a Mac that has them."
                                      : "macOS raises the fans about a minute late; by then it has cut the processor to less than half its speed. With the fans already turning, it does not.",
                                  count: model.fansState == .noFans ? "—" : model.fansState == .absent ? "Off" : "On")
            } footer: {
                // The row is in NotProton's panel only while a helper of version 5 or later is in place:
                // with none, or a version 4 one, the footer does not name it.
                if model.fansState != .noFans {
                    Text((model.fansPresent && !model.fansOldRule
                          ? "To leave one game to macOS, switch on \"Leave the fans to macOS\" in its NotProton options, under MacGameFix / Performance. "
                          : "") + "Apple silicon Macs with fans only.")
                        .font(.appNote).foregroundStyle(.secondary)
                }
            }

            BTLinkSection(model: model)

            Section {
                Toggle("Keep each game's compiled shaders whole", isOn: Binding(get: { model.settings.shaderCache },
                                                                              set: { model.setShaderCache($0) }))
                    .help("macOS keeps the shaders a game compiled in one of several files, and hands the game whichever is "
                          + "free at its next start: sometimes an empty one, and the game compiles them all again. With "
                          + "this on, once a game is closed the file it last wrote is copied over the others, so every "
                          + "start finds them. The copies take no space of their own.")
                if model.settings.shaderCache && !model.shaderLine.isEmpty {
                    Text(model.shaderLine).font(.appNote).foregroundStyle(.secondary)
                }
            } header: {
                ImprovementHeader(symbol: "square.stack.3d.up", title: "Shaders",
                                  summary: "A game compiles each shader the first time it draws with it, and should not have to do it twice.",
                                  count: model.settings.shaderCache ? "On" : "Off")
            } footer: {
                Text("For the games NotProton runs. Done from the menu bar while a game is closed; nothing is compiled, and nothing of CrossOver's own cache is touched.")
                    .font(.appNote).foregroundStyle(.secondary)
            }

        }
        .formStyle(.grouped)
        .onAppear {
            if model.engineRows.isEmpty { model.scanEngine() }
            model.refreshFans()
            model.refreshBTLink()
            model.refreshPlugins()
            // With the option on the window does it too, for whoever keeps the menu bar item off.
            model.refreshShaders(keep: model.settings.shaderCache)
        }
    }
}

/// Improvements › Bluetooth: the helper that keeps the controller's Bluetooth link awake
/// (BTLink.swift), beside the fans, as it is the same kind of thing: a helper installed with the
/// password, for every game (the user, 2026-12-17). Off by default; one switch a pad model.
struct BTLinkSection: View {
    @ObservedObject var model: Model

    private func binding(_ m: BTLink.Model) -> Binding<Bool> {
        Binding(get: { model.btState != .absent && model.btOn.contains(m) },
                set: { on in
                    var next = model.btState == .absent ? [] : model.btOn
                    if on { next.insert(m) } else { next.remove(m) }
                    model.setBTLink(next)
                })
    }

    var body: some View {
        Section {
            Toggle("Keep the controller's Bluetooth link awake", isOn: Binding(
                get: { model.btState != .absent },
                set: { on in
                    // On with every paired model, or the regular DualSense when none is paired yet.
                    let paired = Set(model.btPads.map(\.model))
                    model.setBTLink(on ? (paired.isEmpty ? [.dualsense] : paired) : [])
                }))
                .disabled(model.busy)
                .help("macOS puts a controller's Bluetooth link to sleep a moment after every transfer, which leaves "
                      + "about a tenth of its speed. A device named \"Car Kit\" is left awake, so the helper gives the "
                      + "pad that name in macOS's list of Bluetooth devices. Games still see a DualSense.")
            Text("Less input delay, and rumble no longer costs frames. It installs a helper that runs as administrator "
                 + "from the Mac's start and keeps the pad's Bluetooth name as \"Car Kit\", also after a macOS update. "
                 + "macOS asks for your password, and Bluetooth restarts for a few seconds. Then MacGameFix needs Full "
                 + "Disk Access, once, in System Settings: the steps show here. Off gives the pads their names back. "
                 + "The pad then sends about 600 reports a second; games under Wine get 250 of them, as on a cable, "
                 + "which Game Feel's Bluetooth input rate can change.")
                .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.btState != .absent {
                ForEach(BTLink.Model.allCases) { m in
                    let paired = model.btPads.filter { $0.model == m }
                    if !paired.isEmpty || model.btOn.contains(m) {
                        Toggle(isOn: binding(m)) {
                            HStack {
                                Text(m.title)
                                Spacer()
                                Text(paired.isEmpty ? "Not paired" : paired.contains(where: \.awake) ? "Awake" : "Asleep")
                                    .foregroundStyle(paired.contains(where: \.awake) ? .green : .secondary)
                            }
                        }
                        .disabled(model.busy || (model.btOn.count == 1 && model.btOn.contains(m)))
                    }
                }
                Text(BTLink.line(status: model.btStatus, pads: model.btPads, on: model.btOn))
                    .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.btStatus?.state == "no-access" {
                    BTLinkAccessSteps(model: model)
                }
                if model.btState == .outdated {
                    LabeledContent("This MacGameFix carries a newer helper") {
                        Button("Update…") { model.setBTLink(model.btOn) }.disabled(model.busy)
                    }
                    .foregroundStyle(.orange)
                }
                HStack {
                    Spacer()
                    Button("Check Again") { model.refreshBTLink() }.disabled(model.busy)
                }
            }
            if !model.btError.isEmpty {
                Text(model.btError).font(.appNote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            ImprovementHeader(symbol: "gamecontroller", title: "Bluetooth controller",
                              summary: "macOS keeps a controller's Bluetooth link half asleep: rumble then costs frames, and the pad's input pauses every 3 seconds.",
                              count: model.btState == .absent ? "Off" : "On")
        } footer: {
            Text("DualSense and DualSense Edge. MacGameFix needs Full Disk Access for the helper to change the name. The pad's battery may last less with the link awake.")
                .font(.appNote).foregroundStyle(.secondary)
        }
    }
}

/// What to do when the helper has no Full Disk Access, and why: the pads' names are in a file macOS
/// protects even from an administrator, and the helper gets to it through MacGameFix's access
/// (BTLink.installed). Said in steps, with MacGameFix's icon to drag into the list; while it
/// shows, the helper's status is read again every few seconds, so the steps go away by themselves
/// once the helper has the access (it looks again every minute).
struct BTLinkAccessSteps: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("One more step: Full Disk Access for MacGameFix", systemImage: "lock.shield")
                .font(.appHeadline).foregroundStyle(.orange)
            Text("Why: macOS keeps the list of Bluetooth devices, where the pad's name is, in a protected file that "
                 + "not even an administrator can change without Full Disk Access. The helper changes only that file, "
                 + "and keeps a copy of it first. It uses MacGameFix's access, because macOS does not list a helper of "
                 + "its own. You can take the access away at any time in the same list; the pad's link then sleeps again.")
                .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Click Open Full Disk Access. System Settings opens at Privacy & Security › Full Disk Access.")
                Text("2. Drag the MacGameFix icon below into the list. Or click + under the list, choose MacGameFix "
                     + "in Applications and click Open. macOS asks for your password or Touch ID.")
                Text("3. Check that the switch beside MacGameFix is on. If MacGameFix is already in the list, just turn it on.")
                Text("4. If macOS offers to quit and reopen MacGameFix, Later is fine: the helper needs the access, not this window.")
                Text("5. Come back here. This message goes away within a minute, when the helper sees the access.")
            }
            .font(.appNote).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                VStack(spacing: 2) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                        .resizable().frame(width: 48, height: 48)
                    Text("MacGameFix").font(.appNote)
                }
                .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                .help("Drag this into the Full Disk Access list.")
                Spacer()
                Button("Show in Finder") { BTLink.revealHelper() }
                Button("Open Full Disk Access…") { BTLink.openFullDiskAccess() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
        .task {
            while !Task.isCancelled, model.btStatus?.state == "no-access" {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                model.refreshBTStatus()
            }
        }
    }
}

/// The CrossOver tab, shown where Settings › CrossOver asks for it (the user, 2026-12-08):
/// the games in a CrossOver bottle, with their fixes beside the game, and what MacGameFix keeps
/// up in a CrossOver app itself.
struct CrossOverView: View {
    @ObservedObject var model: Model
    @State private var part = Part.games
    enum Part: String, CaseIterable, Identifiable {
        case games = "Games", improvements = "Improvements"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $part) {
                ForEach(Part.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            switch part {
            case .games: GamesView(model: model, scope: .crossOver)
            case .improvements: CrossOverImprovementsView(model: model)
            }
        }
    }
}

/// What MacGameFix keeps up in a CrossOver app: the DualSense controllers, and the runners
/// they go into. They were in Improvements until 2026-12-08.
struct CrossOverImprovementsView: View {
    @ObservedObject var model: Model

    /// "the latest CrossOver Preview (20261111)": the Preview the catalog maintains, named by its date
    /// as the rows below name Preview apps. Not by its major version: every Preview MacGameFix ever had
    /// modules for is a 27, the ones it no longer keeps up too.
    private var keptUp: String {
        "the latest CrossOver Preview" + (Engine.keptUpPreview(model.engineBuilds).map { " (\($0))" } ?? "")
    }

    /// What the warning says of the CrossOver apps MacGameFix no longer keeps up: for one, what its row's
    /// reason says (Engine.notKeptUp); for several, the same in one sentence. And, only where an earlier
    /// install left files of MacGameFix's in one of them, that Take Out puts CrossOver's own back.
    private func behindNote(_ behind: [EngineTarget]) -> String {
        let said: String
        if behind.count == 1, let why = model.engineNotKeptUp(behind[0]) {
            said = why
        } else {
            let head = "MacGameFix no longer keeps up " + ListFormatter.localizedString(byJoining: behind.map(\.name)) + "."
            if let current = Engine.keptUpApp(among: model.engineTargets, builds: model.engineBuilds) {
                said = head + " It keeps up \(current.name), which you have: play with that one, and turn DualSense controllers on for it below."
            } else if behind.allSatisfy({ $0.release.hasPrefix("Preview") }) {
                said = head + " Update CrossOver Preview to keep using MacGameFix with CrossOver."
            } else {
                said = head + " Install the latest CrossOver Preview to keep using MacGameFix with CrossOver."
            }
        }
        let left = model.engineRows.contains { row in row.left && behind.contains { $0.id == row.target.id } }
        return said + (left ? " What an earlier MacGameFix put there stays until you use Take Out on its row below." : "")
    }

    var body: some View {
        // The CrossOver apps found that MacGameFix no longer keeps up.
        let behind = model.engineTargets.filter { $0.app != nil && model.engineNotKeptUp($0) != nil }
        Form {
            // What MacGameFix keeps up for a CrossOver app. From 2.0.0 the other Wine modules for
            // CrossOver are gone (the user, 2026-12-04: maintaining them for each CrossOver costs
            // more than they give); the gamepad controls stay (the user, 2026-12-06), for the latest
            // CrossOver Preview alone from 2026-12-08 (the user: the stable CrossOver 26.3 and the
            // older Previews are no longer kept up).
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Kept up for \(keptUp)", systemImage: "checkmark.seal")
                    Text("DualSense controllers, below, goes into the CrossOver Preview app itself and stays kept up there. "
                         + "The other fixes for CrossOver go beside a game, in Games above. Under NotProton nothing "
                         + "here is needed: a game gets the controllers from NotProton's plugins.")
                        .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                // A CrossOver MacGameFix no longer keeps up: said plainly, with what to do instead. Nothing
                // is taken out of it unless the user asks, with Take Out on its row.
                if !behind.isEmpty {
                    Label(behindNote(behind), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }

            // An improvement that is no longer offered (EnginePart.offered) has nothing here, also
            // where a CrossOver still has it from an earlier version (the user, 2026-12-06).
            ForEach(EnginePart.offered) { part in ImprovementSection(part: part, model: model) }
            Section {
                Toggle("Also into runners for new CrossOver builds", isOn: Binding(
                    get: { model.settings.modulesNewBuilds },
                    set: { model.settings.modulesNewBuilds = $0; model.saveSettings(); model.objectWillChange.send() }))
                    .help("With updates on Automatic: when NotProton adds a runner for a new CrossOver build and "
                          + "there are modules for it, each improvement goes there too, once a runner that is on has it.")
                HStack {
                    let behind = model.engineRows.filter { model.engineBehind($0) }
                    if !behind.isEmpty {
                        Button("Update All (\(behind.count))") { model.engineBatch(behind, install: true) }
                            .help("Brings every improvement that is on and behind up to date.")
                    }
                    Spacer()
                    Button("Look Again") { model.scanEngine() }
                }
                .disabled(model.busy)
            } header: {
                Text("Runners")
            } footer: {
                // A build kept for its NotProton runner alone says so: no CrossOver app of it gets modules.
                Text("New Wine modules come with MacGameFix's updates, in Settings. This MacGameFix has modules for: "
                     + model.engineBuilds.map { $0.appSupport == "none" ? "\($0.crossover) (only for games on NotProton)" : $0.crossover }
                        .joined(separator: ", ") + ".")
                    .font(.appNote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { if model.engineRows.isEmpty { model.scanEngine() } }
    }
}

/// An improvement's title, what it does in a line, and where it is on.
/// The NotProton plugins MacGameFix carries: whether each is in NotProton's plugins folder, and
/// why one is not offered. The agent keeps them; the button does its next pass now.
struct NotProtonPluginsSection: View {
    @ObservedObject var model: Model

    var body: some View {
        Section {
            if let plugins = model.plugins {
                // How they stand and the one button, first: it was at the foot of the list.
                let states = plugins.map(\.state)
                let step = NotProtonPlugins.step(states)
                HStack {
                    Text(NotProtonPlugins.standing(states))
                        .foregroundStyle(step == .nothing ? .secondary : .primary)
                    Spacer()
                    if step == .install {
                        Button(step.rawValue) { model.installPlugins() }
                            .buttonStyle(.borderedProminent).disabled(model.busy)
                            .help("Puts every plugin that is not installed into NotProton: quit Steam and NotProton first. "
                                  + "The installed ones are brought up to date as well, and kept so on their own.")
                    } else if step == .update {
                        Button(step.rawValue) { model.installPlugins() }
                            .disabled(model.busy)
                            .help("Brings the installed plugins up to date now. The menu bar item does the same on its own.")
                    }
                }
                ForEach(plugins, id: \.id) { plugin in
                    // Its own version beside the name; for an update, from which to which, and
                    // under the name what the new one changed.
                    let words = NotProtonPlugins.versionWords(plugin.id, plugin.state, in: model.pluginVersions)
                    let changes = model.pluginVersions[plugin.id]?.changes ?? ""
                    let works = model.pluginVersions[plugin.id]?.works ?? ""
                    LabeledContent {
                        HStack(spacing: 10) {
                            switch plugin.state {
                            case .inPlace: Text("In place")
                            case .behind: Text("Update available" + (words.isEmpty ? "" : ": " + words)).foregroundStyle(.orange)
                            case .notInstalled: Text("Not installed").foregroundStyle(.secondary)
                            case .unworkable(let why): Text("Not offered: \(why)").foregroundStyle(.secondary)
                            case .foreign: Text("Another plugin file has it").foregroundStyle(.secondary)
                            }
                            // One plugin at a time; both want Steam and NotProton closed.
                            switch plugin.state {
                            case .notInstalled:
                                Button("Install") { model.installPlugins(only: plugin.id) }
                                    .controlSize(.small).disabled(model.busy).frame(width: 64)
                                    .help("Puts this plugin into NotProton. Quit Steam and NotProton first.")
                            case .inPlace, .behind:
                                // Installing is not activating (RowsByGame.active): one plugin at a time.
                                if model.activatablePlugins.contains(plugin.id) {
                                    let on = model.activePlugins.contains(plugin.id)
                                    Button(on ? "Deactivate" : "Activate") { model.setPluginActive(plugin.id, label: plugin.label, !on) }
                                        .controlSize(.small).disabled(model.busy).frame(width: 84)
                                        .help(on ? "Takes this plugin's row out of the games MacGameFix put it in, as they were. Quit Steam first."
                                                 : "Switches this plugin's row on in the games it is for, and in the ones Steam installs later. Quit Steam first.")
                                }
                                Button("Remove") { model.installPlugins(only: plugin.id, remove: true) }
                                    .controlSize(.small).disabled(model.busy).frame(width: 64)
                                    .help("Takes this plugin out of NotProton, and it stays out. Quit Steam and NotProton first.")
                            // A build made for another NotProton leaves the installed one where it
                            // is (WorksWith), so that one can still be taken out.
                            case .unworkable where model.pluginVersions[plugin.id]?.present == true:
                                Button("Remove") { model.installPlugins(only: plugin.id, remove: true) }
                                    .controlSize(.small).disabled(model.busy).frame(width: 64)
                                    .help("Takes this plugin out of NotProton, and it stays out. Quit Steam and NotProton first.")
                            default:
                                Color.clear.frame(width: 64, height: 1)
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(plugin.label)
                                if !words.isEmpty, plugin.state != .behind {
                                    Text(words).font(.appNote).monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                            if plugin.state == .behind, !changes.isEmpty {
                                Text(changes).font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            // Which NotProton and which CrossOver builds this build of the plugin is made for.
                            if !works.isEmpty {
                                Text(works).font(.appSmall).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                if let version = model.notProtonVersion {
                    Text(version.text).font(.appNote).foregroundStyle(version.warns ? .orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !model.pluginsLine.isEmpty {
                    Text(model.pluginsLine).font(.appNote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("NotProton is not installed in Steam.").foregroundStyle(.secondary)
            }
        } header: {
            ImprovementHeader(symbol: "puzzlepiece.extension", title: "NotProton plugins",
                              summary: "MacGameFix's fixes and its DualSense controls as NotProton plugins.",
                              count: model.plugins.map { "\($0.filter { $0.state == .inPlace }.count) of \($0.count)" } ?? "Off")
        } footer: {
            Text("Installed and removed with Steam and NotProton closed; an installed one is then kept up to date. "
                 + "One you remove, here or in NotProton, stays out until you install it again. "
                 + "Each one is off until you turn it on for a game, in NotProton's options for that game, under "
                 + "MacGameFix: Game fixes, Graphics, Controllers or Performance. "
                 + "Installing one is not turning it on: Activate turns a plugin on for every game it is for, now and "
                 + "for games Steam installs later, once Steam is closed, and Deactivate takes it out of them again. "
                 + "Game Feel turns DualSense controllers on or off for one game. "
                 + "Game fixes installs the fix of every game MacGameFix has one for, and keeps each up to date: of the games "
                 + "found here at once, of those Steam does not have yet ahead, turned on for its game once Steam has it and is closed. "
                 + (ControlsChecks.summary().map { "Its checks passed on CrossOver \($0); it is for the NotProton tools of those builds. " } ?? "")
                 + "All but Video codecs and Audio at any output rate need NotProton's plugin host, which NotProton has from 1.3.0.")
                .font(.appNote).foregroundStyle(.secondary)
        }
    }
}

struct ImprovementHeader: View {
    let symbol: String
    let title: String
    let summary: String
    let count: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.appHeadline).foregroundStyle(.primary)
                Text(summary).font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(count).font(.appNote).monospacedDigit().foregroundStyle(.secondary)
        }
        .textCase(nil)
        .padding(.bottom, 2)
    }
}

/// One improvement: a switch for each CrossOver, and All or None for every one it is available for.
struct ImprovementSection: View {
    let part: EnginePart
    @ObservedObject var model: Model

    var body: some View {
        // A NotProton runner the improvement has nothing for is not listed. From 2.0.0 that is how
        // it is meant to be: the runner keeps CodeWeavers' files and a game gets the same thing
        // from a row in its own options, so "Not available for this build yet" promised modules
        // that are not coming. A CrossOver app without modules stays listed, greyed, and so does
        // a runner with files of ours an earlier install left, for Take Out.
        let all = model.engineRows(part)
        let rows = all.filter { !($0.state == .noModules && $0.target.app == nil && !$0.left) }
        let available = rows.filter { model.engineSelectable($0) }
        Section {
            if rows.isEmpty {
                Text(model.busy ? "Looking…"
                     : all.isEmpty ? "No CrossOver or NotProton runner found."
                     : "Nothing to install here. In NotProton each game gets this from its own options.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { row in EngineSwitch(row: row, model: model) }
        } header: {
            ImprovementHeader(symbol: part.symbol, title: part.title, summary: part.summary,
                              count: available.isEmpty ? "" : "On in \(available.filter { model.engineKept($0) }.count) of \(available.count)")
                .help(part.detail)
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                Text(part.footer).font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("All") { model.setAllEngine(part, true) }
                    .disabled(available.allSatisfy { model.engineKept($0) })
                Button("None") { model.setAllEngine(part, false) }
                    .disabled(!available.contains { model.engineKept($0) })
            }
            .controlSize(.small)
            .disabled(model.busy || available.isEmpty)
        }
    }
}

/// Report: every Steam game on this Mac. For one that does not work, what MacGameFix
/// finds in it, the steps before a report, and the report an issue starts from.
struct ReportView: View {
    @ObservedObject var model: Model
    @State private var search = ""
    @State private var page = 0
    @State private var selection: ProbeGame.ID?
    @State private var reporting: ProbeGame?
    @AppStorage("reportPerPage") private var perPage = 15
    /// Only the games with something of MacGameFix's: a fix, or a row chosen for the game in
    /// NotProton beyond those every game gets (the user, 2026-12-08: to review them).
    @AppStorage("reportOnlyMacGameFix") private var onlyOurs = false

    private func chosen(_ game: ProbeGame) -> [String] {
        (model.launchRows[game.appid] ?? []).filter { !LaunchRows.everyGame.contains($0) }
    }

    private var filtered: [ProbeGame] {
        var games = model.probeGames
        if onlyOurs { games = games.filter { model.probeFixes[$0.id] != nil || model.probeHiddenFixes[$0.id] != nil || !chosen($0).isEmpty } }
        guard !search.isEmpty else { return games }
        return games.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.appid == search }
    }
    private var pages: Int { max(1, (filtered.count + perPage - 1) / perPage) }
    private var shown: [ProbeGame] { Array(filtered.dropFirst(min(page, pages - 1) * perPage).prefix(perPage)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("A game that does not work").font(.appHeadline)
                Text("Click it. MacGameFix looks at what the game is made of, without changing anything in it, and walks "
                     + "you through a report for an issue on GitHub, which is where it gets fixed. The report names that game alone.")
                    .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                    Toggle("Only games with a fix or a row of MacGameFix's", isOn: $onlyOurs)
                        .help("A fix of MacGameFix's, or a row of its switched on for the game in NotProton beyond "
                              + "those every game gets: the games to say how they run.")
                    Spacer()
                    Button("Look Again") { model.scanProbe() }
                }
                Table(shown, selection: $selection) {
                    TableColumn("Game") { game in
                        HStack(spacing: 10) {
                            PadCover(appid: game.appid, height: 42)
                            Text(game.name)
                        }
                        .padding(.vertical, 2)
                    }
                    TableColumn("Runs in") { game in
                        Text(game.places.isEmpty ? "—" : game.places.joined(separator: ", ")).foregroundStyle(.secondary)
                    }
                    TableColumn("MacGameFix") { game in
                        let parts = (model.probeFixes[game.id] != nil ? ["Has a fix"]
                                     : model.probeHiddenFixes[game.id] != nil ? ["Has a fix being tested"] : []) + chosen(game)
                        Text(parts.isEmpty ? "—" : parts.joined(separator: ", ")).foregroundStyle(.secondary)
                            .help((model.launchRows[game.appid] ?? []).isEmpty ? "No row of MacGameFix's is on for it in NotProton."
                                  : "On in NotProton: " + (model.launchRows[game.appid] ?? []).joined(separator: ", "))
                    }
                }
                .onChange(of: selection) { _, id in
                    if let id, let game = model.probeGames.first(where: { $0.id == id }) { reporting = game }
                }
                HStack {
                    Text(model.probeGames.isEmpty ? "No Steam game found."
                         : filtered.isEmpty ? "No game matches." : "\(filtered.count) game(s)")
                        .font(.appNote).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Show", selection: $perPage) {
                        ForEach([15, 25, 50, 100], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .fixedSize()
                    Button { page = max(0, page - 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0)
                    Text("Page \(min(page, pages - 1) + 1) of \(pages)").font(.appNote).monospacedDigit()
                    Button { page = min(pages - 1, page + 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(page >= pages - 1)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .sheet(item: $reporting, onDismiss: { selection = nil }) { game in ReportSheet(game: game, model: model) }
        .onChange(of: search) { _, _ in page = 0 }
        .onChange(of: perPage) { _, _ in page = 0 }
        .onAppear { if model.probeGames.isEmpty { model.scanProbe() } }
    }
}

/// One game's report, step by step: what goes wrong, what MacGameFix found in the
/// game, what to do before the report, and the report.
struct ReportSheet: View {
    let game: ProbeGame
    @ObservedObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.windowSize) private var windowSize
    @State private var symptom = ProbeSymptom.start
    @State private var findings: ProbeFindings?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("What goes wrong", selection: $symptom) {
                        ForEach(ProbeSymptom.allCases) { Text($0.rawValue).tag($0) }
                    }
                } header: {
                    HStack(alignment: .center, spacing: 14) {
                        PadCover(appid: game.appid, height: 96)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(game.name).font(.appTitle3)
                            Text("Steam app \(game.appid). "
                                 + (game.places.isEmpty ? "No prefix or bottle found beside its library."
                                    : "Runs in: " + game.places.joined(separator: ", ") + "."))
                                .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Text(model.probeFixes[game.id].map { "MacGameFix has a fix for it in Games: \($0)." }
                                 ?? model.probeHiddenFixes[game.id].map {
                                     "MacGameFix has a fix being tested for it: \($0). To see it in Games, turn on "
                                         + "Settings › Testing › Show fixes being tested." }
                                 ?? "MacGameFix has no fix for it yet.")
                                .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 4)
                }
                Section {
                    if let findings {
                        ForEach(Array(findings.summary.enumerated()), id: \.offset) { _, row in
                            LabeledContent(row.0) { Text(row.1).multilineTextAlignment(.trailing) }
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Looking through the game's folder…").foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("1. What MacGameFix found in the game")
                } footer: {
                    Text("Read from the game's folder alone; nothing in it was changed.")
                        .font(.appNote).foregroundStyle(.secondary)
                }
                Section("2. Before you make the report") {
                    ForEach(Array(symptom.steps.enumerated()), id: \.offset) { n, step in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(n + 1).").monospacedDigit().foregroundStyle(.secondary)
                            Text(step).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if symptom == .controller {
                        if model.padAvailable {
                            Toggle("Diagnose this game", isOn: Binding(
                                get: { model.pad.games[game.appid]?.diagnose == true },
                                set: { model.setPadDiagnose(InstalledGame(appid: game.appid, name: game.name), $0) }))
                                .help("The controls log what this game writes to the pad, from its next start. "
                                      + "Turn it off again afterwards.")
                        } else {
                            Text("DualSense controllers is not installed yet, in NotProton or in a CrossOver: install it in Improvements first.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    HStack {
                        Text("Saves the report and opens a new issue on GitHub. Attach the report there, with any "
                             + "screenshot, and say what happens in your own words.")
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Save the Report and Open an Issue…") {
                            if let findings { model.probeReport(game, symptom: symptom, findings: findings) }
                        }
                        .disabled(findings == nil)
                    }
                } header: {
                    Text("3. The report")
                } footer: {
                    Text("The report names this game alone, writes your home folder as ~ and leaves your Mac's name out. "
                         + "It adds the game's own log when the game writes one.")
                        .font(.appNote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .padSheetSize(in: windowSize)
        .task {
            let game = game
            findings = await Task.detached { Probe.look(game) }.value
        }
    }
}

/// Game Feel: the DualSense options, for every game and for each one. Only while something
/// reads them: NotProton's DualSense controllers plugin, or a CrossOver's Wine modules
/// (Model.padAvailable). Every game's are on top; below, the games in pages, each opening the
/// same form for its own.
struct ControllersView: View {
    @ObservedObject var model: Model
    @State private var search = ""
    @State private var page = 0
    @State private var selection: InstalledGame.ID?
    @State private var editing: InstalledGame?
    @State private var global = false
    @AppStorage("gameFeelPerPage") private var perPage = 15

    private var filtered: [InstalledGame] {
        guard !search.isEmpty else { return model.padGames }
        return model.padGames.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.appid == search }
    }
    private var pages: Int { max(1, (filtered.count + perPage - 1) / perPage) }
    private var shown: [InstalledGame] { Array(filtered.dropFirst(min(page, pages - 1) * perPage).prefix(perPage)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Every game").font(.appHeadline)
                    Text(model.pad.defaults.summary.joined(separator: " · "))
                        .font(.appNote).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("Every Game's Settings…") { global = true }
                    .help("What every game gets unless it has settings of its own: the connection, XInput, the "
                          + "haptics' strength and the trigger effects, each with a thirty-second try.")
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Per game").font(.appHeadline)
                    TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                    Spacer()
                    Button("Look Again") { model.scanPad() }
                    Button("Export…") { model.exportPad() }
                        .help("The settings and what was seen of each game, to share. No paths or accounts.")
                }
                Table(shown, selection: $selection) {
                    TableColumn("Game") { game in
                        HStack(spacing: 10) {
                            PadCover(appid: game.appid, height: 42)
                            Text(game.name).foregroundStyle(ownOptions(game).isEmpty ? Color.primary : Color.accentColor)
                        }
                        .padding(.vertical, 2)
                    }
                    TableColumn("Settings") { game in Text(settings(game)).foregroundStyle(.secondary) }
                    TableColumn("Seen") { game in Text(seen(game)).foregroundStyle(.secondary) }
                }
                .onChange(of: selection) { _, id in
                    if let id, let game = model.padGames.first(where: { $0.id == id }) { editing = game }
                }
                HStack {
                    Text(model.padGames.isEmpty ? "No Steam game, or game added to Steam, found."
                         : filtered.isEmpty ? "No game matches." : "\(filtered.count) game(s)")
                        .font(.appNote).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Show", selection: $perPage) {
                        ForEach([15, 25, 50, 100], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .fixedSize()
                    .help("How many games a page shows.")
                    Button { page = max(0, page - 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0)
                    Text("Page \(min(page, pages - 1) + 1) of \(pages)").font(.appNote).monospacedDigit()
                    Button { page = min(pages - 1, page + 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(page >= pages - 1)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .sheet(item: $editing, onDismiss: { selection = nil }) { game in PadGameSheet(game: game, model: model) }
        .sheet(isPresented: $global) { PadGlobalSheet(model: model) }
        .onChange(of: search) { _, _ in page = 0 }
        .onChange(of: perPage) { _, _ in page = 0 }
        .onAppear { model.scanPad() }
    }

    private func ownOptions(_ game: InstalledGame) -> PadOptions { model.pad.games[game.appid]?.options ?? PadOptions() }

    private func settings(_ game: InstalledGame) -> String {
        let changes = model.pad.effective(game.appid, presets: model.padPresets).differences(from: model.pad.defaults)
        guard !changes.isEmpty else { return "As every game" }
        return changes.summary.joined(separator: ", ") + (ownOptions(game).isEmpty ? " (suggested)" : "")
    }

    private func seen(_ game: InstalledGame) -> String {
        (model.pad.games[game.appid]?.seen.keys.sorted() ?? []).map(\.label).joined(separator: ", ")
    }
}

/// The gains offered: the soft limit keeps the strongest hits under the pad's top.
private let padGains: [Double] = [1, 1.5, 2, 2.5, 3]

/// The options' rows, for every game and for one: the same form either way. A
/// row whose value is the game's own is in the accent colour. Showing the pad as
/// a DualShock 4 is a row of one game's form alone (PadOptions.asDualShock4).
struct PadOptionRows: View {
    let flag: (WritableKeyPath<PadOptions, Bool?>) -> Binding<Bool>
    let choice: (WritableKeyPath<PadOptions, String?>) -> Binding<String>
    let own: (PartialKeyPath<PadOptions>) -> Bool
    var perGame = false

    /// Shown as a DualShock 4, Bluetooth is a cable (PadOptions.lines) and the
    /// identity wins over the Edge's, so those rows say so and cannot be changed;
    /// XInput can carry the game's rumble to the motors (ds4XInputRumble), never
    /// the pad itself.
    private var asDualShock4: Bool { perGame && flag(\.asDualShock4).wrappedValue }

    private func title(_ text: String, _ key: PartialKeyPath<PadOptions>) -> Text {
        own(key) ? Text(text).foregroundColor(.accentColor) : Text(text)
    }

    /// A title with what it does under it, always in view.
    private func label(_ text: String, _ key: PartialKeyPath<PadOptions>, _ about: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title(text, key)
            Text(about).font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// XInput's choice; shown as a DualShock 4 it is the game's own rumble or
    /// nothing (PadOptions.ds4XInputRumble), never the pad as a controller.
    private var xinputChoice: Binding<String> {
        guard asDualShock4 else { return choice(\.xinput) }
        let rumble = flag(\.ds4XInputRumble)
        return Binding(get: { rumble.wrappedValue ? "rumble" : "off" },
                       set: { rumble.wrappedValue = $0 == "rumble" })
    }

    private var xinputAbout: String {
        if asDualShock4 {
            return xinputChoice.wrappedValue == "rumble"
                ? "For a game that shows PlayStation buttons through the DualShock 4 but rumbles only through "
                  + "XInput: its rumble goes to the motors. No game played has vibrated through it: Crysis 2 "
                  + "Remastered, played with it on 2026-10-22, sent XInput no rumble."
                : "XInput gets nothing. A game that rumbles through the DualShock 4, as Mortal Kombat 11 does, "
                  + "needs nothing more."
        }
        switch choice(\.xinput).wrappedValue {
        case "rumble": return "The pad stays itself, and a game that rumbles through XInput, such as Beast of "
            + "Reincarnation, gets its rumble on the motors. For a game the Steam store lists for the DualSense."
        case "pad": return "The pad itself is the game's XInput controller, with Sony's ids so the game can show "
            + "PlayStation buttons; its rumble goes to the motors and the trigger effects below apply. For a game "
            + "that reads nothing else. Steam Input must be off for the game."
        default: return "XInput gets nothing of the pad."
        }
    }

    /// The input rate's choice: anything but "max" is a cable's 250 (PadOptions.bluetoothInputRate).
    private var inputRate: Binding<String> {
        let rate = choice(\.bluetoothInputRate)
        return Binding(get: { rate.wrappedValue == "max" ? "max" : "250" }, set: { rate.wrappedValue = $0 })
    }

    private var inputRateAbout: String {
        inputRate.wrappedValue == "max"
            ? "Experimental: every report reaches the game. A pad whose Bluetooth link is kept awake sends some 600 a "
              + "second, and Wine can fall behind with them: in Phantom Blade Zero the controls lagged more and more."
            : "A pad whose Bluetooth link is kept awake sends some 600 reports a second; the game gets 250 of them, "
              + "as on a cable, and a button press at once. With all of them, Phantom Blade Zero's controls lagged "
              + "more and more. A pad left to sleep sends about 64, which this leaves as they are. On NotProton."
    }

    var body: some View {
        Toggle(isOn: asDualShock4 ? .constant(true) : flag(\.bluetoothAsCable)) {
            label("Bluetooth as a cable", \.bluetoothAsCable,
                  asDualShock4 ? "On while the pad is shown as a DualShock 4: the game sees a DualShock 4 on a cable."
                  : "A DualSense or DualSense Edge on Bluetooth is shown to games as the same pad on a cable, so they "
                  + "give it haptics and adaptive triggers as wired.")
        }
        .disabled(asDualShock4)
        Picker(selection: inputRate) {
            Text("250 a second, as on a cable").tag("250")
            Text("As often as the pad sends it (experimental)").tag("max")
        } label: { label("Bluetooth input rate", \PadOptions.bluetoothInputRate, inputRateAbout) }
        Toggle(isOn: flag(\.fullMotorPower)) {
            label("Full motor power on the Edge", \.fullMotorPower,
                  asDualShock4 ? "Shown as a DualShock 4, the game cannot set the motor power: a DualShock 4 has "
                  + "none. This claims it at full for either pad."
                  : "Sony's library claims a standard DualSense's motor power at full and never an Edge's, which then "
                  + "keeps the reduction it stores; this claims it for the Edge too.")
        }
        // Shown as a DualShock 4 the game's file says edge=edge (PadOptions.lines), whatever this row holds.
        Toggle(isOn: asDualShock4 ? .constant(false) : flag(\.edgeAsDualSense)) {
            label("Show the Edge as a standard DualSense", \.edgeAsDualSense,
                  asDualShock4 ? "Off while the pad is shown as a DualShock 4: the game sees a DualShock 4, whichever "
                  + "pad it is."
                  : "For a game whose Sony library does not know the Edge. The game loses the Edge's back buttons and Fn.")
        }
        .disabled(asDualShock4)
        if perGame {
            Toggle(isOn: flag(\.asDualShock4)) {
                label("Show the pad as a DualShock 4", \.asDualShock4,
                      "For a game whose controller code knows only the PS4 pad, such as Mortal Kombat 11, which "
                      + "vibrates through it (played on 2026-10-22). The pad is shown to the game as a DualShock 4 "
                      + "on a cable, over Bluetooth too.")
            }
        }
        Picker(selection: xinputChoice) {
            Text("Off").tag("off")
            Text("Its rumble on the motors").tag("rumble")
            if !asDualShock4 { Text("The pad as an XInput controller").tag("pad") }
        } label: { label("XInput", asDualShock4 ? \PadOptions.ds4XInputRumble : \PadOptions.xinput, xinputAbout) }
        Toggle(isOn: flag(\.rumbleHaptics)) {
            label("Rumble on the haptic actuators", \.rumbleHaptics,
                  "Over Bluetooth, a game's motor rumble played on the haptic actuators, as PlayStation games play theirs: the heavy "
                  + "motor a deep 65 Hz on the left, the light one a finer 160 Hz on the right, at the haptics' "
                  + "strength over Bluetooth below. Only while the game plays no haptics of its own; on a cable the "
                  + "pad's own rumble plays. For an XInput game.")
        }
    }
}

private let padTriggerNames = ["off": "Off", "resist": "Resist", "weapon": "Weapon", "slope": "Slope",
                                "vibrate": "Vibrate", "rumble": "Rumble with the motor", "recoil": "Recoil with the motor"]

/// What each trigger effect does, what it suits, and its default strength. The
/// layouts are those of NotProton's controller bridge (engine/README.md, "XInput,
/// and the triggers").
private let padTriggerAbout: [String: (feel: String, suits: String, strength: String)] = [
    "off": ("Free, as the game leaves it.", "", ""),
    "resist": ("Even resistance from about a third of the way down to the end, like a stiff spring.",
               "A brake, or anything held down.", "4"),
    "weapon": ("Builds up from a third of the way and gives way with a click past the middle, like a gun's trigger.",
               "Shooting on R2, aiming on L2.", "7"),
    "slope": ("Light at first and firmer the further it goes.", "An accelerator, drawing a bow.", "8, at the end"),
    "vibrate": ("Buzzes at 25 Hz once pressed past the first fifth, whatever the game does.",
                "An engine, a tool.", "3"),
    "rumble": ("Vibrates at 40 Hz with the game's own rumble, and is still when the game is: R2 with the light "
               + "motor, L2 with the heavy one.", "An XInput game, to feel hits in the fingers.", "8, a cap"),
    "recoil": ("Stiffens with the game's own rumble and frees when it stops, so each shot or hit kicks back; "
               + "with whichever motor is the stronger.", "Shooting in an XInput game.", "8, a cap"),
]

/// The effects side by side, in a popover from the triggers' section.
private struct PadTriggerGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What each effect does").font(.appHeadline)
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Effect"); Text("How it feels"); Text("Suits"); Text("Default strength")
                }
                .font(.appNote).foregroundStyle(.secondary)
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(PadTrigger.effects, id: \.self) { e in
                    GridRow {
                        Text(padTriggerNames[e] ?? e).fontWeight(.medium)
                        Text(padTriggerAbout[e]?.feel ?? "").frame(width: 300, alignment: .leading)
                        Text(padTriggerAbout[e]?.suits ?? "").frame(width: 200, alignment: .leading)
                        Text(padTriggerAbout[e]?.strength ?? "")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("While the other is pressed: a second effect that replaces a trigger's own while the other "
                 + "trigger is held, a weapon on R2 while L2 aims, say. The other counts as pressed from about a sixth "
                 + "of its travel.")
                .font(.appNote).foregroundStyle(.secondary).frame(width: 640, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Text("Strength runs from 1, light, to 8, the pad's strongest; Default is each effect's own. The pad "
                 + "keeps an effect until something else is written: the Wine modules release the triggers when the "
                 + "game's Wine stops, or when the next game starts.")
                .font(.appNote).foregroundStyle(.secondary).frame(width: 640, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
    }
}

/// Trigger effects for a game that sets none of its own, an XInput title above
/// all: an effect and a strength per trigger. A game that sets an effect of its
/// own takes that trigger over, unless the trigger replaces the game's effect.
struct PadTriggersSection<Footer: View>: View {
    let spec: (WritableKeyPath<PadOptions, String?>) -> Binding<String>
    let flag: (WritableKeyPath<PadOptions, Bool?>) -> Binding<Bool>
    let own: (PartialKeyPath<PadOptions>) -> Bool
    @ViewBuilder let footer: () -> Footer
    @State private var guide = false


    private func effect(_ key: WritableKeyPath<PadOptions, String?>) -> Binding<String> {
        let b = spec(key)
        return Binding(get: { PadTrigger(b.wrappedValue)?.effect ?? "off" },
                       set: { e in b.wrappedValue = PadTrigger(effect: e, strength: PadTrigger(b.wrappedValue)?.strength ?? 0).spec })
    }

    private func strength(_ key: WritableKeyPath<PadOptions, String?>) -> Binding<Int> {
        let b = spec(key)
        return Binding(get: { PadTrigger(b.wrappedValue)?.strength ?? 0 },
                       set: { n in b.wrappedValue = PadTrigger(effect: PadTrigger(b.wrappedValue)?.effect ?? "off", strength: n).spec })
    }

    /// One trigger's effect; a second one, for while the other is pressed, says
    /// "the same" where the first says off.
    private func row(_ label: String, _ key: WritableKeyPath<PadOptions, String?>, second: String? = nil) -> some View {
        GridRow {
            Text(label).foregroundStyle(second == nil ? .primary : .secondary)
            HStack(spacing: 6) {
                Picker("", selection: effect(key)) {
                    ForEach(PadTrigger.effects, id: \.self) { e in
                        Text(e == "off" && second != nil ? "The same as \(second!)" : padTriggerNames[e] ?? e).tag(e)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(Color.accentColor)
                    .opacity(own(key) ? 1 : 0)
            }
            Picker("", selection: strength(key)) {
                Text("Default").tag(0)
                ForEach(1...8, id: \.self) { Text("\($0)").tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(effect(key).wrappedValue == "off")
        }
    }

    var body: some View {
        Section {
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 10) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("Effect").foregroundStyle(.secondary)
                    Text("Strength").foregroundStyle(.secondary)
                }
                row("R2", \.triggerR2)
                row("  while L2 is pressed", \.triggerR2WithL2, second: "R2")
                row("L2", \.triggerL2)
                row("  while R2 is pressed", \.triggerL2WithR2, second: "L2")
            }
            ForEach([("R2", \PadOptions.triggerR2, \PadOptions.triggerR2Replace),
                     ("L2", \PadOptions.triggerL2, \PadOptions.triggerL2Replace)], id: \.0) { label, key, replace in
                Toggle(isOn: flag(replace)) {
                    HStack(spacing: 6) {
                        Text("\(label): replace the game's own effect")
                        Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(Color.accentColor)
                            .opacity(own(replace) ? 1 : 0)
                    }
                }
                .disabled(effect(key).wrappedValue == "off")
                .help("When the game sets an effect of its own on \(label), the pad gets the one chosen above instead: "
                      + "on while the game's is on, off while it is off. A game that sets none keeps the chosen one "
                      + "throughout, as with this off.")
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach([("R2", \PadOptions.triggerR2), ("L2", \PadOptions.triggerL2)], id: \.0) { label, key in
                        let chosen = effect(key).wrappedValue
                        Text("\(label), \((padTriggerNames[chosen] ?? chosen).lowercased()): \(padTriggerAbout[chosen]?.feel ?? "")")
                    }
                }
                .font(.appNote).foregroundStyle(.secondary)
                Spacer()
                Button("What Each Effect Does…") { guide = true }
                    .popover(isPresented: $guide, arrowEdge: .trailing) { PadTriggerGuide() }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Trigger effects")
                Text("For a game that sets none of its own, such as an XInput title. A game that sets one takes "
                     + "that trigger over, unless the trigger replaces the game's own effect. A change reaches a game "
                     + "that is running within a second.")
                    .font(.appNote).foregroundStyle(.secondary)
            }
        } footer: {
            footer()
        }
    }
}

/// The haptics' strength, per connection and per pad, as a table: a pad does not
/// feel the same stream alike on a cable and over Bluetooth, and some games need
/// more on one. A dot marks what is the game's own.
struct PadHapticsSection<Footer: View>: View {
    let gain: (WritableKeyPath<PadOptions, Double?>) -> Binding<Double>
    let own: (PartialKeyPath<PadOptions>) -> Bool
    @ViewBuilder let footer: () -> Footer

    private func cell(_ key: WritableKeyPath<PadOptions, Double?>, _ help: String) -> some View {
        HStack(spacing: 6) {
            Picker("", selection: gain(key)) {
                ForEach(padGains, id: \.self) { Text(PadOptions.times($0)).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(Color.accentColor)
                .opacity(own(key) ? 1 : 0)
        }
        .help(help)
    }

    var body: some View {
        Section {
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 10) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("DualSense").foregroundStyle(.secondary)
                    Text("DualSense Edge").foregroundStyle(.secondary)
                }
                GridRow {
                    Text("Cable")
                    cell(\.hapticsGainCable, "A standard DualSense on a cable.")
                    cell(\.edgeHapticsGainCable, "2× in Spider-Man 2, as over Bluetooth.")
                }
                GridRow {
                    Text("Bluetooth")
                    cell(\.hapticsGainBluetooth,
                         "Spider-Man 2 felt the same at 1× as on a cable; F1 23 needed 2× to feel as steady.")
                    cell(\.edgeHapticsGainBluetooth,
                         "2× made an Edge over Bluetooth feel like a standard DualSense in Spider-Man 2.")
                }
            }
        } header: {
            Text("Haptics strength")
        } footer: {
            footer()
        }
    }
}

/// A game's cover, from Steam's own cache on this Mac (appcache/librarycache:
/// library_600x900.jpg, else header.jpg), made small once and kept.
@MainActor
final class PadCovers {
    static let shared = PadCovers()
    private var images: [String: NSImage] = [:]
    private var none: Set<String> = []

    func image(_ appid: String) -> NSImage? {
        if let image = images[appid] { return image }
        if none.contains(appid) { return nil }
        let steam = Paths.home.appendingPathComponent("Library/Application Support/Steam")
        let dir = steam.appendingPathComponent("appcache/librarycache/\(appid)")
        var candidates = ["library_600x900.jpg", "header.jpg"].map { dir.appendingPathComponent($0) }
        // A game added to Steam has only the art the user gave it, in each account's
        // config/grid, named by the shortcut's own app id: <id>p for the portrait one.
        if SteamShortcuts.isGameID(appid), let id = UInt64(appid).map({ String($0 >> 32) }) {
            let userdata = steam.appendingPathComponent("userdata")
            for user in ((try? FileManager.default.contentsOfDirectory(atPath: userdata.path)) ?? []).sorted() {
                let grid = userdata.appendingPathComponent(user).appendingPathComponent("config/grid")
                candidates += ["\(id)p.png", "\(id)p.jpg", "\(id).png", "\(id).jpg"].map { grid.appendingPathComponent($0) }
            }
        }
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 300,
              ] as CFDictionary)
        else { none.insert(appid); return nil }
        let image = NSImage(cgImage: thumb, size: NSSize(width: thumb.width, height: thumb.height))
        images[appid] = image
        return image
    }
}

/// A game's cover at a height, or a gamepad where Steam keeps none.
struct PadCover: View {
    let appid: String
    let height: CGFloat

    var body: some View {
        Group {
            if let image = PadCovers.shared.image(appid) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "gamecontroller").foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: height * 2 / 3, height: height)
        .clipShape(RoundedRectangle(cornerRadius: height / 15))
    }
}

/// A thirty-second try of the haptics or the triggers on the pad connected now,
/// with the settings shown.
struct PadTryRow: View {
    @ObservedObject var tester: PadTester
    let kind: PadTester.Kind
    let options: PadOptions

    var body: some View {
        HStack(spacing: 10) {
            Text(tester.running == kind || (tester.running == nil && !tester.status.isEmpty) ? tester.status
                 : kind == .haptics ? "Plays a rumble soft, medium and strong, then hits left and right, at the strength above for the pad connected and how it is connected."
                 : "Sets the effects above on the pad connected; rumble and recoil follow a stand-in for a game's rumble.")
                .font(.appNote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(tester.running == kind ? "Stop" : "Try for \(PadTester.seconds) Seconds") {
                if tester.running == kind { tester.stop() } else { tester.start(kind, with: options) }
            }
            .help("Close any game first: the try writes to the pad as the Wine modules do.")
        }
        .padding(.top, 2)
    }
}

/// Every game's options, in a sheet of their own.
struct PadGlobalSheet: View {
    @ObservedObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.windowSize) private var windowSize

    private func flag(_ key: WritableKeyPath<PadOptions, Bool?>) -> Binding<Bool> {
        Binding(get: { model.pad.defaults[keyPath: key] ?? false }, set: { on in model.setPad(log: "Game Feel — options for every game saved") { $0.defaults[keyPath: key] = on } })
    }
    private func text(_ key: WritableKeyPath<PadOptions, String?>) -> Binding<String> {
        Binding(get: { model.pad.defaults[keyPath: key] ?? "off" }, set: { v in model.setPad(log: "Game Feel — options for every game saved") { $0.defaults[keyPath: key] = v } })
    }
    private func gain(_ key: WritableKeyPath<PadOptions, Double?>) -> Binding<Double> {
        Binding(get: { model.pad.defaults[keyPath: key] ?? 1 }, set: { v in model.setPad(log: "Game Feel — options for every game saved") { $0.defaults[keyPath: key] = v } })
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    PadOptionRows(flag: flag, choice: text, own: { _ in false })
                    Toggle("Diagnostics in the modules' log", isOn: Binding(
                        get: { model.pad.diagnostics }, set: { on in model.setPad(log: "Game Feel — options for every game saved") { $0.diagnostics = on } }))
                        .help("What a game writes to the pad and reads from it, and a level meter of its haptics, in "
                              + "/tmp/macgamefix-\(getuid())/pad.log.")
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Every game")
                        Text("The Wine modules read these when a game starts; in CrossOver, when Steam or the game "
                             + "opens the bottle, so make a change before you open it there, or quit and open it "
                             + "again. The haptics' strength is read each time a game starts its haptics. A game's "
                             + "own settings win, and so do its suggested ones.")
                            .font(.appNote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                PadHapticsSection(gain: gain, own: { _ in false }) {
                    PadTryRow(tester: model.padTester, kind: .haptics, options: model.pad.defaults)
                }
                PadTriggersSection(spec: text, flag: flag, own: { _ in false }) {
                    VStack(alignment: .leading, spacing: 6) {
                        PadTryRow(tester: model.padTester, kind: .triggers, options: model.pad.defaults)
                        Text("Measured with NOTPROTON_RAW_CONTROLLERS=1 in the game's launch options and Steam Input off.")
                            .font(.appNote).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .padSheetSize(in: windowSize)
        .onDisappear { model.padTester.stop() }
    }
}

/// One game's own options, in the same form as every game's. A value set back
/// to what the game would get anyway is no longer its own.
struct PadGameSheet: View {
    let game: InstalledGame
    @ObservedObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.windowSize) private var windowSize

    private var preset: PadPreset? { model.padPresets[game.appid] }
    /// NotProton's "DualSense controllers" row for this game; nil until it has been read.
    @State private var row: ControlsRow.State?
    @State private var rowLine = ""
    @State private var rowBusy = false
    private var own: PadOptions { model.pad.games[game.appid]?.options ?? PadOptions() }
    /// What the game gets without options of its own.
    private var base: PadOptions { model.pad.base(game.appid, presets: model.padPresets) }
    private var effective: PadOptions { own.over(base) }

    private func flag(_ key: WritableKeyPath<PadOptions, Bool?>) -> Binding<Bool> {
        Binding(get: { effective[keyPath: key] ?? false },
                set: { v in model.setPadGame(game) { $0[keyPath: key] = v == (base[keyPath: key] ?? false) ? nil : v } })
    }

    private func gain(_ key: WritableKeyPath<PadOptions, Double?>) -> Binding<Double> {
        Binding(get: { effective[keyPath: key] ?? 1 },
                set: { v in model.setPadGame(game) { $0[keyPath: key] = v == (base[keyPath: key] ?? 1) ? nil : v } })
    }

    private func trigger(_ key: WritableKeyPath<PadOptions, String?>) -> Binding<String> {
        Binding(get: { effective[keyPath: key] ?? "off" },
                set: { v in model.setPadGame(game) { $0[keyPath: key] = v == (base[keyPath: key] ?? "off") ? nil : v } })
    }

    private func isOwn(_ key: PartialKeyPath<PadOptions>) -> Bool {
        switch own[keyPath: key] {
        case let v as Bool?: return v != nil
        case let v as Double?: return v != nil
        case let v as String?: return v != nil
        default: return false
        }
    }

    private func readRow() {
        let game = game
        Task { row = await Task.detached { ControlsRow.state(game) }.value }
    }

    private func setRow(_ on: Bool) {
        let game = game
        rowBusy = true
        Task {
            rowLine = await Task.detached { ControlsRow.set(game, on: on) }.value ?? ""
            WindowLog.shared.note("\(game.name) — DualSense controllers in this game, " + (on ? "on" : "off"), rowLine.isEmpty ? "Done." : rowLine)
            row = await Task.detached { ControlsRow.state(game) }.value
            rowBusy = false
        }
    }

    /// The row that makes these settings reach the game on a runner with CodeWeavers' own files.
    @ViewBuilder
    private func controlsRow(_ row: ControlsRow.State) -> some View {
        LabeledContent("DualSense controllers in this game") {
            HStack(spacing: 10) {
                switch row {
                case .on(let ours):
                    Text("On")
                    if ours {
                        Button("Turn Off") { setRow(false) }.controlSize(.small).disabled(rowBusy)
                            .help("Takes the row's switch out of the game's launch options in Steam. Quit Steam first.")
                    }
                case .off:
                    Text("Off").foregroundStyle(.secondary)
                    Button("Turn On") { setRow(true) }.controlSize(.small).disabled(rowBusy)
                        .help("Switches NotProton's DualSense controllers row on for this game, in its launch options "
                              + "in Steam. Quit Steam first.")
                case .notInstalled:
                    Text("Not installed: Improvements, NotProton plugins").foregroundStyle(.secondary)
                case .otherTool(let tool):
                    Text(ControlsChecks.why(tool: tool)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .nonSteam:
                    Text("Turn it on in the game's NotProton options in Steam").foregroundStyle(.secondary)
                case .noNotProton:
                    Text(ControlsChecks.crossOverNote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .help("The row loads the controls into this game; off, a NotProton runner that keeps CodeWeavers' files "
              + "gives the game the pad as Wine does, and the settings below do not reach it.")
        if !rowLine.isEmpty {
            Text(rowLine).font(.appNote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    if let row { controlsRow(row) }
                    PadOptionRows(flag: flag, choice: trigger, own: isOwn, perGame: true)
                } header: {
                    HStack(alignment: .center, spacing: 14) {
                        PadCover(appid: game.appid, height: 96)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(game.name).font(.appTitle3)
                            Text("In blue, or marked with a dot, what is this game's own; the rest follows "
                                 + (preset == nil ? "every game's." : "the suggested settings, then every game's."))
                                .font(.appNote).foregroundStyle(.secondary)
                            Text("They apply under NotProton, from the game's next start; the trigger effects while it "
                                 + "runs. A CrossOver bottle does not tell the modules which game runs, so there every "
                                 + "game's settings apply.")
                                .font(.appNote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 4)
                }
                PadHapticsSection(gain: gain, own: isOwn) {
                    PadTryRow(tester: model.padTester, kind: .haptics, options: effective)
                }
                PadTriggersSection(spec: trigger, flag: flag, own: isOwn) {
                    PadTryRow(tester: model.padTester, kind: .triggers, options: effective)
                }
                Section("About this game") {
                    HStack {
                        Toggle("Diagnose this game", isOn: Binding(get: { model.pad.games[game.appid]?.diagnose == true },
                                                                   set: { model.setPadDiagnose(game, $0) }))
                            .help("The Wine modules log what this game writes to the pad, the haptics' levels and delays, "
                                  + "for this game alone, from its next start.")
                        Spacer()
                        Button("It Vibrates…") { model.padVibrates(game) }
                            .help("Saves this game's report and opens a new issue on GitHub that says it vibrates, with "
                                  + "the controller, the connection and what the pad was shown to the game as, as the "
                                  + "Wine modules saw them, for the list of games played for vibration.")
                        Button("Share These Settings…") { model.padShare(game) }
                            .help("Saves this game's report and opens a new issue on GitHub with these settings in it, "
                                  + "to attach it to.")
                        Button("Make a Report…") { model.padReport(game) }
                            .help("Saves this game's report and opens a new issue on GitHub to attach it to.")
                    }
                    Text("To report a problem: turn on Diagnose, play the moment that goes wrong, close the game, then "
                         + "make a report and attach it to the issue that opens. The report names this game alone, and "
                         + "your home folder is written ~.")
                        .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("If these settings feel right, share them the same way: shared settings that a report backs "
                         + "become this game's suggested ones for everyone.")
                        .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("If it vibrates, say so the same way, once for each controller and connection you played: "
                         + "a game's report that it vibrates adds it to the list of games played for vibration.")
                        .font(.appNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        if let preset {
                            Text("Suggested: \(preset.options.summary.joined(separator: ", ")). \(preset.measured)")
                        }
                        switch model.pad.games[game.appid]?.dualSense {
                        case true?: Text("The Steam store lists it as supporting the DualSense.")
                        case false?: Text("The Steam store does not list it as supporting the DualSense, so it gets the pad as an XInput controller.")
                        case nil: Text(game.nonSteam ? "A game outside Steam's store: it gets every game's options until you give it its own."
                                       : "Not asked of the Steam store yet.")
                        }
                        let seen = (model.pad.games[game.appid]?.seen.keys.sorted() ?? []).map(\.label)
                        if !seen.isEmpty { Text("Seen: " + seen.joined(separator: ", ") + ".") }
                        Text(game.nonSteam ? "Added to Steam as a non-Steam game, game id \(game.appid)" : "Steam app \(game.appid)")
                    }
                    .font(.appNote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            HStack {
                if !own.isEmpty {
                    Button(preset == nil ? "Use Every Game's" : "Use the Suggested") {
                        model.setPadGame(game) { $0 = PadOptions() }
                    }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .padSheetSize(in: windowSize)
        .onAppear { readRow() }
        .onDisappear { model.padTester.stop() }
    }
}

/// One CrossOver: its name, its build and what is in it, the button that brings
/// its modules up to date when they are behind, and the switch.
struct EngineSwitch: View {
    let row: EngineRow
    @ObservedObject var model: Model

    var body: some View {
        let selectable = model.engineSelectable(row)
        HStack(alignment: .center, spacing: 10) {
            EngineTargetIcon(target: row.target)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.target.name).lineLimit(1).truncationMode(.middle)
                let notKeptUp = model.engineNotKeptUp(row.target)
                HStack(spacing: 5) {
                    Circle().fill(selectable ? row.state.color : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
                    // A runner with files of ours left and nothing coming is "no longer put here", not
                    // "not available yet": nothing more is coming for it.
                    Text(notKeptUp != nil ? "\(row.target.build) · No longer kept up"
                         : !selectable && row.left ? "\(row.target.build) · No longer put here"
                         : !selectable ? "\(row.target.build) · \(EngineState.noModules.label)"
                         : row.leaving ? "\(row.target.build) · No longer put here"
                         : "\(row.target.build) · \(row.state.label)")
                        .foregroundStyle(selectable ? row.state.color : .secondary)
                    if let o = row.outcome { Text(o).foregroundStyle(.orange) }
                }
                .font(.appNote)
                if notKeptUp != nil || (!selectable && row.left) {
                    // What to do instead is said once, above the list (CrossOverImprovementsView); the row
                    // says only whether something of ours is still in it.
                    if row.left {
                        Text("What MacGameFix put in it earlier is still there. Take Out puts CrossOver's own files back.")
                            .font(.appNote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                } else if model.engineOnlyKept(row.target) {
                    Text(Engine.keptNote).font(.appNote).foregroundStyle(.orange).help(Engine.keptDetail)
                }
            }
            Spacer()
            // Nothing goes into this CrossOver any more, and files of ours from an earlier install are
            // still there: the user can put CrossOver's own back. Never done unasked.
            if !selectable, row.left {
                Button("Take Out") { model.engineConfirmTakeOut(row.target) }
                    .controlSize(.small)
                    .disabled(model.busy)
                    .help("Puts CrossOver's own files back in place of everything MacGameFix put into it earlier.")
            }
            // On, and something put CrossOver's own files back or newer modules came.
            if model.engineBehind(row) {
                Button(row.leaving ? "Take Out" : row.state == .outdated ? "Update" : "Install Again") { model.engineBatch([row], install: true) }
                    .controlSize(.small)
                    .disabled(model.busy)
            }
            Toggle("", isOn: Binding(get: { model.engineKept(row) }, set: { model.setEngineOn(row, $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!selectable || model.busy)
        }
        .opacity(selectable ? 1 : 0.6)
        .help(row.target.root.path)
    }
}

/// The CrossOver app's own icon, or NotProton's for one of its runners.
struct EngineTargetIcon: View {
    let target: EngineTarget

    var body: some View {
        Group {
            if let icon = Self.icon(target) {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "shippingbox").foregroundStyle(.secondary)
            }
        }
        .frame(width: 20, height: 20)
        .help(target.app != nil ? "A CrossOver app" : "A NotProton runner")
    }

    static func icon(_ target: EngineTarget) -> NSImage? {
        if let app = target.app { return NSWorkspace.shared.icon(forFile: app.path) }
        let notproton = ["/Applications/NotProton.app", Paths.home.appendingPathComponent("Applications/NotProton.app").path]
            .first { FileManager.default.fileExists(atPath: $0) }
        return notproton.map { NSWorkspace.shared.icon(forFile: $0) }
    }
}

/// What runs in the background, the updates, where games are looked for, and the log.
/// Short labels; what each does is in its tooltip, so the tab fits a small screen.
struct SettingsView: View {
    @ObservedObject var model: Model
    @ObservedObject private var windowLog = WindowLog.shared

    var body: some View {
        Form {
            Section("Background") {
                Toggle("Run from the menu bar", isOn: Binding(get: { model.agentOn }, set: { model.setAgent($0) }))
                    .help("MacGameFix starts when you log in and stays in the menu bar. Every two minutes it puts "
                          + "back the fix of a game marked “Keep it applied” after Steam updates or verifies it, "
                          + "once the game is closed.")
                Toggle("Show the controller's battery", isOn: Binding(get: { model.settings.padBattery },
                                                                      set: { model.setPadBattery($0) }))
                    .disabled(!model.agentOn)
                    .help("Beside the raccoon in the menu bar: a gamepad and the battery left in a connected "
                          + "controller, the lowest if there are several. The menu lists each one.")
                Picker("Icon", selection: Binding(get: { model.settings.batteryIcon }, set: { model.setBatteryIcon($0) })) {
                    Text("Raccoon and gamepad").tag("raccoon")
                    Text("Gamepad").tag("gamepad")
                    Text("Battery only").tag("none")
                }
                .disabled(!model.agentOn || !model.settings.padBattery)
                .help("What stands beside the battery in the menu bar. With no controller connected, the gamepad "
                      + "stays if it is chosen; otherwise the raccoon shows.")
                ForEach(model.keptLines.filter { $0.word == "Folder not found" }, id: \.key) { line in
                    LabeledContent {
                        Button("Stop Keeping It") { model.forget(line) }
                    } label: {
                        Text("\(line.name): folder gone").foregroundStyle(.orange)
                    }
                }
            }

            Section {
                Picker("Updates", selection: Binding(get: { model.updateMode }, set: { model.setUpdateMode($0) })) {
                    ForEach(Model.UpdateMode.allCases) { Text($0.label).tag($0) }
                }
                .help("MacGameFix, its game fixes, its Wine modules and its NotProton plugins, looked for "
                      + "\(model.settings.updateWords). Automatic takes the fixes, the modules and the plugins as "
                      + "they come and downloads a new MacGameFix, which starts when you "
                      + "choose Relaunch. “Ask first” tells you, and takes nothing until you choose Update. Off does "
                      + "not look.")
                LabeledContent {
                    Button("Check Now") { model.updateNow() }.disabled(model.busy)
                        .help("Looks now, and takes what is new: the fixes, the Wine modules, the NotProton plugins and MacGameFix itself.")
                } label: {
                    Text(verbatim: "MacGameFix \(Catalog.appVersion)")
                    Text(verbatim: model.catalogLines)
                }
                .help("The MacGameFix that is running and the three catalogs in use. A catalog's version is the moment "
                      + "it was made: the number a release's notes and a report name it by.")
                if model.updateMode == .off {
                    LabeledContent("Looks for updates") { Text(verbatim: UpdateWords.raised(model.looksEvery)) }
                } else {
                    Picker("Looks for updates", selection: Binding(get: { max(10, model.settings.updateMinutes) },
                                                                   set: { model.setUpdateMinutes($0) })) {
                        ForEach(model.updateIntervals, id: \.self) { minutes in
                            Text(verbatim: UpdateWords.raised(AutoSettings.words(minutes))).tag(minutes)
                        }
                    }
                    .help("How often MacGameFix asks whether anything is new: the app, the fixes, the Wine modules and "
                          + "the NotProton plugins are asked about together. What is found is taken or told as the choice above says.")
                }
                LabeledContent("Last looked") { Text(verbatim: UpdateWords.looked(model.lastLook)) }
                    .help("When MacGameFix last asked whether anything is new, from the menu bar or from this window.")
                if model.hasBanner {
                    Text(verbatim: model.noticeLine).font(.appNote).foregroundStyle(.orange)
                } else if !model.updateLine.isEmpty {
                    Text(model.updateLine).font(.appNote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("One update brings everything: MacGameFix, the game fixes, the Wine modules and the NotProton plugins.")
                    .font(.appNote).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show fixes being tested", isOn: Binding(get: { model.settings.testingFixes },
                                                               set: { model.setTestingFixes($0) }))
                    .help("Games also lists the fixes nobody has validated yet, marked Testing. With this on, each goes "
                          + "in the way its row says, as other fixes do. Say how one went with It Works… or Report.")
            } header: {
                Text("Testing")
            } footer: {
                Text("A fix being tested has not been played by MacGameFix yet. It joins the others once it has been.")
                    .font(.appNote).foregroundStyle(.secondary)
            }

            // Off until the person turns it on (Model.crossOverShown; the user, 2026-12-09). It shows
            // the tab, and nothing more: "Install in CrossOver" read as if it installed something.
            Section {
                Toggle("Show CrossOver Tab", isOn: Binding(get: { model.crossOverOn },
                                                           set: { model.setCrossOver($0) }))
                    .help("For the games you play in CrossOver, and the DualSense controllers MacGameFix keeps in "
                          + "CrossOver Preview. Off, the games you moved to CrossOver go back to NotProton, and their "
                          + "fixes move into NotProton's plugins, which CrossOver cannot load.")
            } header: {
                Text("CrossOver")
            } footer: {
                Text("Every game Steam for macOS has gets its fix from NotProton's plugins. A game only the Steam in "
                     + "CrossOver has, or one you chose to play there, is listed in the CrossOver tab, with its fix "
                     + "beside the game. MacGameFix works with CrossOver Preview only.")
                    .font(.appNote).foregroundStyle(.secondary)
            }

            if !model.events.isEmpty {
                Section("Recent") {
                    ForEach(model.events.prefix(5)) { e in
                        HStack(alignment: .firstTextBaseline) {
                            Text(e.game.isEmpty ? e.message : "\(e.game): \(e.message)")
                                .foregroundStyle(e.failed ? .orange : .primary)
                                .lineLimit(2)
                            Spacer()
                            Text(e.date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                            if let r = e.report, let url = URL(string: r) {
                                Button("Report…") { NSWorkspace.shared.open(url) }
                            }
                        }
                        .font(.appNote)
                    }
                }
            }

            Section {
                DisclosureGroup("Folders searched (\(model.libraries.count))") {
                    ForEach(model.libraries, id: \.self) { lib in
                        let state = model.libraryState(lib)
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lib.path).font(.appNote).lineLimit(1).truncationMode(.middle).help(lib.path)
                                if let words = state?.words {
                                    Text(words).font(.appNote)
                                        .foregroundStyle(state?.readable == false ? .orange : .secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer()
                            if state?.readable != false {
                                let n = model.gameCount(in: lib)
                                Text(n == 1 ? "1 game" : "\(n) games").font(.appNote).foregroundStyle(.secondary)
                            }
                            if model.isExtra(lib) {
                                Button("Remove") { model.removeExtra(lib) }.font(.appNote).disabled(model.busy)
                            }
                        }
                    }
                }
                Button("Add Folder…") { model.addFolder() }.disabled(model.busy)
                    .help(GameRowWords.addFolderHelp)
            } header: {
                Text("Games")
            }

            Section {
                DisclosureGroup("Log") {
                    if windowLog.lines.isEmpty {
                        // An empty box read as a log that had failed.
                        Text(WindowLog.empty).font(.appNote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ScrollView {
                            Text(windowLog.lines.joined(separator: "\n"))
                                .font(.system(size: 12, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(height: 160)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if model.engineRows.isEmpty { model.scanEngine() }
            // What the agent did since the window last asked: when it last looked, above all.
            model.refreshEvents()
        }
    }
}

/// The window's process ends with its window: the agent, when it is on, is a
/// process of its own in the menu bar, and a window process left without a
/// window only sat in the Dock. One that is installing or removing a fix
/// finishes that first: its window can be closed (the row says so after 30 seconds), the app
/// stays in the Dock, whose icon opens the window again on that install (Model.shared), and it
/// quits once the install is done, if its window was closed meanwhile and not opened again
/// (closedWhileBusy: a hidden app, Cmd-H, has no visible window either, and stays). Quitting while
/// a fix is installed asks (GameRowWords.quitAsk): Stop and Quit where the step can stop, else Quit
/// When Done; until 2026-12-09 it waited without a word, up to Ori's 30 minutes.
@MainActor
final class WindowApp: NSObject, NSApplicationDelegate {
    static var busy = false {
        didSet {
            guard oldValue && !busy else { return }
            if quitWaiting {
                quitWaiting = false
                NSApp.reply(toApplicationShouldTerminate: true)
            } else if closedWhileBusy
                        && !NSApp.windows.contains(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) {
                // Closed while it worked: the work is done, and nothing is left to show. A hidden
                // app (Cmd-H) has no visible window either, so only a close the app saw counts.
                closedWhileBusy = false
                NSApp.terminate(nil)
            }
        }
    }
    private static var quitWaiting = false
    /// The last window was closed during a busy period; a window opened again clears it.
    static var closedWhileBusy = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        if Self.busy { Self.closedWhileBusy = true; return false }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.busy else { return .terminateNow }
        // A scan or a quick look: it ends in a moment, and the app quits then.
        guard let running = Model.shared.running else {
            Self.quitWaiting = true
            return .terminateLater
        }
        let stoppable = running.install && GameRowWords.canStop(running.game, step: running.step) && !running.waiting
        let ask = GameRowWords.quitAsk(game: running.game.name, step: running.step, fraction: running.fraction,
                                       stoppable: stoppable, install: running.install)
        // Asked from the menu bar's Quit, the window's process is behind the app in front: the alert
        // comes forward with it, or the Quit seems to do nothing.
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = ask.title
        alert.informativeText = ask.text
        for title in ask.buttons { alert.addButton(withTitle: title) }
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        if stoppable { Model.shared.stopInstall() }
        // It may have ended while the alert was open.
        guard Self.busy else { return .terminateNow }
        Self.quitWaiting = true
        return .terminateLater
    }
}

struct MacGameFixApp: App {
    @NSApplicationDelegateAdaptor(WindowApp.self) private var delegate

    var body: some Scene {
        WindowGroup("MacGameFix") { ContentView() }
            // Room for the Games table's five columns; a window the user sized keeps its size.
            .defaultSize(width: 1080, height: 760)
            .windowResizability(.contentMinSize)
    }
}

/// One binary, several ways to run: the window; --agent, which the LaunchAgent
/// starts and which lives in the menu bar; and, for the tests and the release,
/// --agent-once, --menu-report, --games-report, --games-report-json, --engine-report,
/// --engine-install, --engine-remove, --update-from, --app-update-check, --app-update,
/// --updates-report, --games-rows, --steam-ask, --install-outcome,
/// --make-catalog, --new-signing-key, and the reports' --probe-report, --fix-report,
/// --fix-works-url and --works-without-url, which do one thing and exit.
@main
enum Entry {
    static func main() {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        func wait(_ work: @escaping @Sendable () async -> Int32) -> Never {
            let done = DispatchSemaphore(value: 0)
            let box = ExitBox()
            Task.detached { box.code = await work(); done.signal() }
            done.wait()
            exit(box.code)
        }
        if args.contains("--agent") { MainActor.assumeIsolated { Agent.runForever() } }
        if args.contains("--menu-report") {
            // The menu bar item's summary, the games behind it, and its dot.
            let settings = AutoSettings.load(), state = AgentState.load()
            let lines = KeptLine.all(settings: settings, state: state)
            print("news | \(state.news(since: settings.seen) ? "yes" : "no")")
            for group in KeptLine.summary(lines) { print("summary | \(group.text)") }
            for line in lines {
                print("\(line.name) | \(line.word)\(line.detail.map { " | " + $0 } ?? "")\(line.report == nil ? "" : " | report")")
            }
            for line in KeptLine.byHand(settings: settings, state: state) {
                print("needs you | \(line.needsYouItem)\(line.detail.map { " | " + $0 } ?? "")")
            }
            if let version = state.waitingApp { print("app | Update to MacGameFix \(version)…") }
            print("look now | " + (KeptLine.lookable(settings: settings, kept: lines) ? "on" : "off"))
            exit(0)
        }
        if args.contains("--updates-report") {
            // What Settings › Updates shows, and what the notice above the tabs says and
            // offers for what waits. With --downloaded a newer MacGameFix is downloaded and
            // checked first, as Update does and as Automatic has done by the time anybody
            // looks; nothing is put in this app's place.
            let downloaded = args.contains("--downloaded")
            wait {
                let settings = AutoSettings.load(), state = AgentState.load()
                print("app | MacGameFix \(Catalog.appVersion)")
                print("fixes | \(UpdateWords.catalog(Catalog.active().manifest?.version ?? 0))")
                print("modules | \(UpdateWords.catalog(Catalog.active(.modules).manifest?.version ?? 0))")
                print("plugins | \(UpdateWords.catalog(Catalog.active(.plugins).manifest?.version ?? 0))")
                print("looks | \(settings.updatesOff ? "never" : settings.updateWords)")
                print("looked | \(UpdateWords.looked(state.lastLook))")
                // The second notice: the games here whose fix has a newer build in the catalog in use.
                let dir = Catalog.active().dir
                var behind: [String] = []
                // Not a fix installed from the window only, as Model.behind: its row offers it.
                for hit in Libraries.find(Catalog.games(in: dir), extra: []).hits
                where !(hit.game.needsPrefix && hit.chosen.isEmpty) && hit.game.byHand == nil {
                    let word = await Fixer.status(hit.game, folder: hit.folder, prefixes: hit.chosen.map(\.path.path), catalog: dir)
                    if word == .outdated, !behind.contains(hit.game.name) { behind.append(hit.game.name) }
                }
                print("games | \(behind.isEmpty ? "none" : UpdateWords.behind(behind))")
                let offer = settings.appUpdates ? try? await AppUpdate.check() : nil
                let cannot = AppUpdate.whyNot()
                var ready: String?
                if downloaded, let offer, cannot == nil {
                    do {
                        let checked = try await AppUpdate.prepare(offer)
                        ready = checked.version
                        try? FileManager.default.removeItem(at: checked.staging)
                    } catch {
                        print("refused | \(error.localizedDescription)")
                    }
                }
                let parts = (offer.map { ["MacGameFix \($0.version)"] } ?? [])
                    + (state.waiting != nil ? ["new fixes"] : []) + (state.waitingModules != nil ? ["new Wine modules"] : [])
                    + (state.waitingPlugins != nil ? ["new NotProton plugins"] : [])
                guard !parts.isEmpty else { print("notice | none"); return 0 }
                let step = UpdateWords.step(catalogsWait: state.catalogsWait,
                                            appReady: ready != nil, appCannot: cannot != nil)
                print("notice | \(UpdateWords.notice(step, parts: parts, ready: ready))")
                print("button | \(step.rawValue)")
                if offer != nil, let cannot { print("cannot | \(cannot)") }
                return 0
            }
        }
        if args.contains("--app-update-check") || args.contains("--app-update") {
            // A newer MacGameFix, asked about; and with --app-update taken, checked and
            // put in this app's place, as the window does without the relaunch.
            let install = args.contains("--app-update")
            wait {
                do {
                    guard let offer = try await AppUpdate.check() else {
                        print("up to date (\(Catalog.appVersion))")
                        return 0
                    }
                    print("available \(offer.version)")
                    let brings = Notes.line(offer.notes)
                    if !brings.isEmpty { print("brings \(brings)") }
                    guard install else { return 0 }
                    try AppUpdate.install(try await AppUpdate.prepare(offer))
                    print("installed \(offer.version)")
                    return 0
                } catch {
                    print("refused: \(error.localizedDescription)")
                    return 1
                }
            }
        }
        if args.contains("--agent-once") {
            wait {
                for e in await Agent.pass(notify: false) {
                    print("\(e.failed ? "FAILED" : "ok") \(e.game): \(e.message)")
                    if let r = e.report { print("report \(r)") }
                }
                return 0
            }
        }
        if args.contains("--pad-write") {
            // What the Game Feel tab does on a change: the log read, the store
            // asked about each game, pad.json kept, pad.conf and pad.d/ written.
            wait {
                var store = PadStore.load()
                let installed = SteamGames.installed()
                store.absorbLog(names: { Dictionary(installed.map { ($0.appid, $0.name) }, uniquingKeysWith: { a, _ in a }) })
                _ = await store.learnStore(installed)
                store.save()
                store.writeConfig(presets: PadPresets.load())
                PadExes.keep()
                print("pad.conf and \((try? FileManager.default.contentsOfDirectory(atPath: PadStore.perGame.path).count) ?? 0) per-game file(s) written")
                return 0
            }
        }
        if let i = args.firstIndex(of: "--pad-export"), i + 1 < args.count {
            // The Export button's file, without the panel.
            try? PadStore.load().export(presets: PadPresets.load()).write(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        if args.contains("--pad-report") {
            // Each game the options or the log know: what it gets and what was seen.
            let store = PadStore.load(), presets = PadPresets.load()
            print("every game | " + store.defaults.lines.joined(separator: " "))
            for appid in Set(store.games.keys).union(presets.keys).sorted() {
                let seen = (store.games[appid]?.seen.keys.sorted() ?? []).map(\.rawValue).joined(separator: ",")
                print("\(appid) | \(store.games[appid]?.name ?? presets[appid]?.title ?? "") | "
                      + store.effective(appid, presets: presets).lines.joined(separator: " ") + " | seen \(seen)")
            }
            exit(0)
        }
        // The NotProton games found, each asked --status as the window asks it, with the prefixes a
        // kept game was marked with.
        @Sendable func probedRows(_ settings: AutoSettings, catalog dir: URL) async -> [Hit] {
            var found = Libraries.find(Catalog.games(in: dir), extra: [], crossOver: Set(settings.crossOverGames))
                .hits.filter { !$0.crossOver }
            for i in found.indices where found[i].game.needsPrefix {
                if let kept = settings.kept.first(where: { $0.key == found[i].key }) {
                    let chosen = found[i].prefixes.filter { kept.prefixes.contains($0.path.path) }
                    if !chosen.isEmpty { found[i].chosen = chosen }
                }
            }
            var hits: [Hit] = []
            for hit in found { hits.append(await Model.probed(hit, catalog: dir)) }
            return hits
        }
        if args.contains("--by-hand-watch") {
            // What a Scan records for the agent (Model.byHandToWatch): the fixes installed from the
            // window only that are in place and not recorded yet. Prints each game recorded.
            wait {
                var settings = AutoSettings.load()
                let watch = Model.byHandToWatch(settings.byHandInstalled,
                                                hits: await probedRows(settings, catalog: Catalog.active().dir))
                if !watch.isEmpty { settings.byHandInstalled += watch; settings.save() }
                for kept in watch { print("watched | " + kept.name) }
                return 0
            }
        }
        if args.contains("--games-rows") {
            // What Games shows for each NotProton game, as GameRowWords says it: the bar's sentence,
            // whether the CrossOver tab shows, then for each game its state, why nothing can be done yet, the line under it, its own
            // button, its Keep cell, Remove Fix… and the filters that list it, and after them each
            // game's ⋯ menu ("row menu | <game> | <items>"). Each game's installer is asked
            // (--status), as the window asks it; nothing is installed.
            wait {
                let (dir, _) = Catalog.active()
                let settings = AutoSettings.load()
                let ahead = settings.gameFixes == true ? nil : GameFixesAhead.state()
                let entry = settings.gameFixes == true || ahead == .inPlace || ahead == .behind
                let agentOn = LaunchAgent.enabled
                let hits = await probedRows(settings, catalog: dir)
                func said(_ line: GameRowWords.Line) -> String {
                    (line.orange ? "orange: " : "") + line.text + (line.go.map { " [\($0.rawValue)]" } ?? "")
                }
                print("bar | " + said(GameRowWords.bar(entry: entry, agentOn: agentOn, byHand: hits.contains { $0.game.byHand != nil })))
                print("crossover tab | " + (Model.crossOverShown(settings) ? "shown" : "hidden"))
                for hit in hits {
                    let kept = settings.kept.contains { $0.key == hit.key }
                    var parts = [hit.game.name, GameRowWords.label(hit).text]
                    if let b = hit.blocker, !hit.notNeededHere { parts.append(GameRowWords.blockerTone(hit).rawValue + ": " + GameRowWords.sentence(b)) }
                    if let w = GameRowWords.why(hit) { parts.append("why: " + (w.orange ? "orange: " : "") + w.text) }
                    parts.append(GameRowWords.next(hit, entry: entry, agentOn: agentOn, kept: kept,
                                                   declined: settings.keepDeclined.contains(hit.key)).map(said)
                                 ?? GameRowWords.byHandLine(hit) ?? "no line")
                    parts.append(GameRowWords.button(hit).map { "button " + $0 } ?? "no button")
                    if let page = GameRowWords.page(hit) { parts.append("page " + page.title + " " + page.url.absoluteString) }
                    // The switch as the window draws it: "Keep on (agent)" for a game that reads on
                    // because the agent takes it up, before it is kept (GameRowWords.keepOn).
                    let agentKeeps = !kept && GameRowWords.keepOn(hit, entry: entry, agentOn: agentOn, kept: kept,
                                                                  declined: settings.keepDeclined.contains(hit.key))
                    parts.append(GameRowWords.byHandHelp(hit.game).map { "hand: " + $0 }
                                 ?? (kept ? "Keep on" : agentKeeps ? "Keep on (agent)" : "Keep off"))
                    if GameRowWords.removable(hit) { parts.append("Remove Fix…: " + GameRowWords.removeText(hit.game)) }
                    if GameRowWords.installAgain(hit) { parts.append("menu Install Again") }
                    if GameRowWords.installNow(hit, declined: settings.keepDeclined.contains(hit.key)) { parts.append("menu Install Now") }
                    if GameRowWords.removableByItself(hit) { parts.append("menu Remove Fix…") }
                    let filters = GamesView.GamesFilter.allCases.filter { GameRowWords.shows(hit, crossOver: false, filter: $0) }
                    parts.append("in " + filters.map(\.rawValue).joined(separator: ", "))
                    print(parts.joined(separator: " | "))
                }
                // Each row's ⋯ menu, which its context menu shares (GameRowMenu), item by item, after
                // every row's line: "(greyed)" after an item that cannot act on it.
                for hit in hits {
                    let items = GameRowWords.rowItems(hit, declined: settings.keepDeclined.contains(hit.key),
                                                      prefix: hit.prefixes.contains { $0.kind == .steamPlay })
                    print((["row menu", hit.game.name] + items.map { $0.title + ($0.enabled ? "" : " (greyed)") })
                        .joined(separator: " | "))
                }
                // What moves a fix in place the other way, as Goes into says it after "Now beside the
                // game;" (GameRowWords.whatMoves): "moves | <game> | <what>", for those it moves alone.
                for hit in hits {
                    if let what = GameRowWords.whatMoves(hit, entry: entry, agentOn: agentOn,
                                                         kept: settings.kept.contains { $0.key == hit.key },
                                                         declined: settings.keepDeclined.contains(hit.key)) {
                        print("moves | " + hit.game.name + " | " + what)
                    }
                }
                // The Testing capsule's tooltip, by how the row's fix goes in (GameRowWords.testingHelp):
                // "testing | <game> | <help>", for a fix being tested (a WIP one keeps the cell's).
                for hit in hits where hit.game.testing != nil && hit.game.supportStatus != "WIP" {
                    print("testing | " + hit.game.name + " | " + GameRowWords.testingHelp(hit))
                }
                // The line under each game's symptom that names its rows (GameRowWords.rowsLine), for a
                // game Steam lists: "rows line | <game> | <line>", or "no line" where the window has none.
                let appids = hits.filter { !$0.crossOver }.compactMap { hit in SteamApp.of(folder: hit.folder).map { (hit, $0.appid) } }
                let rowsOn = LaunchRows.on(appids.map(\.1))
                for (hit, appid) in appids {
                    let line = GameRowWords.rowsLine(hit, on: rowsOn[appid] ?? [])
                    print("rows line | " + hit.game.name + " | " + (line ?? "no line"))
                }
                // With --review, the window as the menu bar opens it (--review): the toggle, whether it
                // stays on with the rows as they are now, and the games it lists.
                if args.contains("--review") {
                    let state = AgentState.load()
                    let lines = KeptLine.all(settings: settings, state: state) + KeptLine.byHand(settings: settings, state: state)
                    let left = Model.toReview(lines, hits: hits)
                    let on = Model.reviewStays(true, toReview: left)
                    print("review | " + (left.isEmpty ? "no toggle" : "Needs you (\(left.count))")
                          + " | " + (on ? "on | " + hits.filter { Model.needsReview($0, lines) }.map(\.game.name).joined(separator: ", ") : "off"))
                }
                return 0
            }
        }
        // What the window says and asks around an install by hand (step 3 of the Games redesign, the
        // user 2026-12-09), for the tests. A catalog folder's games.json is read with the testing ones.
        func catalogGame(_ dir: String, _ name: String) -> Game? {
            Catalog.games(in: URL(fileURLWithPath: dir), testing: true).first { $0.name == name }
        }
        if let i = args.firstIndex(of: "--by-hand-ask"), i + 3 < args.count {
            // The alert before an install by hand (GameRowWords.ask): <catalog dir> <game> quits|stays
            // [<state> <note or ->]: with the fix's state and its --status note, a repair that keeps the
            // folder in use (GameRowWords.keepsFolder) asks with Keep the One in Use.
            guard let game = catalogGame(args[i + 1], args[i + 2]) else { print("none"); exit(0) }
            let words: [String: FixState] = ["installed": .installed, "outdated": .outdated, "half": .half,
                                             "broken": .broken, "absent": .absent]
            let keeps = i + 5 < args.count
                && GameRowWords.keepsFolder(game, state: words[args[i + 4]] ?? .absent,
                                            note: args[i + 5] == "-" ? nil : args[i + 5])
            guard let ask = GameRowWords.ask(game, quitsSteam: args[i + 3] == "quits", keeps: keeps) else { print("none"); exit(0) }
            print(([ask.title, ask.text] + ask.buttons).joined(separator: " | "))
            exit(0)
        }
        if let i = args.firstIndex(of: "--by-hand-folder"), i + 3 < args.count {
            // The folder an install by hand takes (ByHandFolder.find): <catalog dir> <game> <folder>.
            // Prints the variable and the folder found, or what the alert says.
            guard let game = catalogGame(args[i + 1], args[i + 2]), let folder = game.byHandFolder else { print("none"); exit(0) }
            if let found = folder.find(in: URL(fileURLWithPath: args[i + 3], isDirectory: true)) {
                print("\(folder.variable) | \(found.path)")
            } else {
                print("Not the right folder | " + GameRowWords.notTheFolder(folder))
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--install-step"), i + 1 < args.count {
            // What a row says of an installer's line (GameRowWords.step, stepText), with a fraction
            // after it ("-" for none): "none" for a line that is no step. "-" for the line: before any
            // step, or from an installer that writes none; "remove" after it for a removal.
            let fraction = i + 2 < args.count ? Double(args[i + 2]) : nil
            if args[i + 1] == "-" {
                print(GameRowWords.stepText(nil, fraction: nil, install: !(i + 3 < args.count && args[i + 3] == "remove")))
                exit(0)
            }
            print(GameRowWords.step(args[i + 1]).map { GameRowWords.stepText($0, fraction: fraction) } ?? "none")
            exit(0)
        }
        if let i = args.firstIndex(of: "--can-stop"), i + 3 < args.count {
            // Whether Stop is enabled (GameRowWords.canStop): <catalog dir> <game> <step line or ->;
            // "no Stop" for a fix whose catalog has none.
            guard let game = catalogGame(args[i + 1], args[i + 2]) else { print("none"); exit(0) }
            if game.byHandStop == nil { print("no Stop"); exit(0) }
            print(GameRowWords.canStop(game, step: GameRowWords.step(args[i + 3])) ? "Stop" : "Stop off: " + GameRowWords.cannotStop)
            exit(0)
        }
        if let i = args.firstIndex(of: "--running-lines"), i + 2 < args.count {
            // The lines under a row while its fix is installed: <seconds since it started> <seconds
            // since its step or progress last moved>.
            let lines = GameRowWords.runningLines(sinceStart: Double(args[i + 1]) ?? 0, sinceMove: Double(args[i + 2]) ?? 0)
            print(lines.isEmpty ? "none" : lines.joined(separator: " | "))
            exit(0)
        }
        if let i = args.firstIndex(of: "--space-ask"), i + 2 < args.count {
            // The free space alert (GameRowWords.space): <GB needed> <bytes free>.
            print(GameRowWords.space(ByHandSpace(gb: Double(args[i + 1]) ?? 0, under: "Library/Caches"),
                                     available: Int64(args[i + 2]) ?? 0) ?? "none")
            exit(0)
        }
        if let i = args.firstIndex(of: "--quit-ask"), i + 4 < args.count {
            // Quitting while a fix is installed (GameRowWords.quitAsk): <game> stoppable|not|removing
            // <step line or -> <fraction or ->; "removing" is a removal, which is never stopped.
            let ask = GameRowWords.quitAsk(game: args[i + 1], step: GameRowWords.step(args[i + 3]),
                                           fraction: Double(args[i + 4]), stoppable: args[i + 2] == "stoppable",
                                           install: args[i + 2] != "removing")
            print(([ask.title, ask.text] + ask.buttons).joined(separator: " | "))
            exit(0)
        }
        if args.contains("--after-installed") {
            // What "Before you play" shows (GameRowWords.afterInstalled): the installer's lines on
            // standard input, one paragraph a line.
            var lines: [String] = []
            while let line = readLine(strippingNewline: true) { lines.append(line) }
            for line in GameRowWords.afterInstalled(lines) { print(line) }
            exit(0)
        }
        if let i = args.firstIndex(of: "--install-run"), i + 2 < args.count {
            // An install by hand as the window runs it, without the window: <game> <folder> [stop-at
            // <step>]. The game's installer from the catalog in use, its environment as the window gives
            // it (Model.installEnv), the lock shared with the agent; it prints "waiting" and "going on"
            // around a wait for another install, each step as the row says it, and at the step given it
            // asks Stop, as the row's Stop does. Then the row's line ("none") and the exit code.
            let dir = Catalog.active().dir
            guard let game = Catalog.games(in: dir, testing: true).first(where: { $0.name == args[i + 1] }) else {
                print("no such game"); exit(1)
            }
            let stopAt = i + 4 < args.count && args[i + 3] == "stop-at" ? Int(args[i + 4]) : nil
            wait {
                let said = Collected()
                let control = RunControl(onWaiting: { print($0 ? "waiting" : "going on") })
                let code = await Fixer.run(game, folder: URL(fileURLWithPath: args[i + 2]), prefixes: [], catalog: dir, [],
                                           env: Model.installEnv(game, install: true, update: false, more: [:]),
                                           control: control) { line in
                    said.add(line)
                    if let step = GameRowWords.step(line) {
                        print("step | " + GameRowWords.stepText(step, fraction: nil))
                        if let stopAt, step.n == stopAt, GameRowWords.canStop(game, step: step) { control.stop() }
                    }
                }
                let state = await Fixer.status(game, folder: URL(fileURLWithPath: args[i + 2]), prefixes: [], catalog: dir)
                print("outcome | " + (GameRowWords.failure(said.all, code: code, took: state == .installed, install: true,
                                                           stopped: control.stopped) ?? "none"))
                print("code | \(code)")
                return 0
            }
        }
        if let i = args.firstIndex(of: "--install-outcome"), i + 3 < args.count {
            // The line a row of Games shows after an install or a removal (GameRowWords.failure), for
            // the tests: the exit code, yes|no for whether the fix is as asked afterwards, and
            // install|remove; the installer's lines come on standard input. "none" when it went well.
            // With "report <game>" after them, also the address What happened's Report on GitHub…
            // opens, on a line of its own after "report ".
            var lines: [String] = []
            while let line = readLine(strippingNewline: true) { lines.append(line) }
            // "stopped" after them: the person asked Stop (the window's own flag).
            let line = GameRowWords.failure(lines, code: Int32(args[i + 1]) ?? 1, took: args[i + 2] == "yes",
                                            install: args[i + 3] == "install",
                                            stopped: i + 4 < args.count && args[i + 4] == "stopped")
            print(line ?? "none")
            if let line, i + 5 < args.count, args[i + 4] == "report" {
                print("report " + Report.url(game: args[i + 5], problem: line, output: lines, catalog: 0).absoluteString)
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--steam-ask"), i + 5 < args.count {
            // What an install or a removal asks about Steam (GameRowWords.steamAsk), for the tests:
            // hand|auto, the installer's word, install|remove, steam-open|steam-closed,
            // game-running|no-game, and a reason ("-" for none). Prints the question and its buttons.
            let words: [String: FixState] = ["installed": .installed, "outdated": .outdated, "half": .half,
                                             "broken": .broken, "absent": .absent]
            let state = words[args[i + 2]] ?? .absent
            let note = i + 6 < args.count && args[i + 6] != "-" ? args[i + 6] : nil
            let hand = args[i + 1] == "hand"
            let install = args[i + 3] == "install"
            let ask = GameRowWords.steamAsk(hand: hand ? [(state: state, note: note)] : [], others: hand ? 0 : 1,
                                            install: install, steamOpen: args[i + 4] == "steam-open",
                                            gameRunning: args[i + 5] == "game-running")
            print(([ask.rawValue] + GameRowWords.steamButtons(ask, install: install)
                   + (ask == .gameRunning ? [GameRowWords.gameRunningText(install: install)] : [])).joined(separator: " | "))
            exit(0)
        }
        if args.contains("--games-report-json") {
            // Same discovery as the text report. A versioned schema avoids parsing
            // display strings, and deliberately leaves out game and prefix paths.
            let (dir, _) = Catalog.active()
            let games = Libraries.find(Catalog.games(in: dir), extra: Libraries.extraFolders).hits.map { hit in
                GamesReport.Game(name: hit.game.name, executable: hit.game.exe,
                    requirement: hit.game.requirementNote ?? "no special requirement",
                    manualInstall: hit.game.byHand != nil, needsPrefix: hit.game.needsPrefix,
                    prefixCount: hit.chosen.count)
            }.sorted { ($0.name, $0.executable) < ($1.name, $1.executable) }
            do {
                FileHandle.standardOutput.write(try GamesReport(appVersion: Catalog.appVersion, games: games).encoded())
                FileHandle.standardOutput.write(Data("\n".utf8))
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Could not encode the games report.\n".utf8))
                exit(1)
            }
        }
        if args.contains("--games-report") {
            // Every supported game found, what its fix requires, and for a fix
            // that writes registry keys, where they go.
            let (dir, _) = Catalog.active()
            for hit in Libraries.find(Catalog.games(in: dir), extra: Libraries.extraFolders).hits {
                var parts = [hit.game.name, hit.game.requirementNote ?? "no special requirement"]
                if hit.game.byHand != nil { parts.append("installed from the window only") }
                // Where it is played (Libraries.Placement): said for a game not simply NotProton's.
                if hit.onlyNotProton { parts.append("played in CrossOver, works only with NotProton") }
                else if hit.crossOver { parts.append("played in CrossOver") }
                else if hit.movable { parts.append("library shared with CrossOver, can move there") }
                else if hit.shared { parts.append("library shared with CrossOver") }
                if hit.game.needsPrefix {
                    parts.append(hit.chosen.isEmpty ? "no prefix"
                                 : (hit.game.prefixDLLs ? "DLLs into the " : "keys into the ")
                                   + hit.chosen.map(\.label).joined(separator: " and the "))
                }
                print(parts.joined(separator: " | "))
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--blocked-names"), i + 3 < args.count {
            // The App Management notice's names (Model.blockedNames), for the tests: lists joined by ";".
            func list(_ s: String) -> [String] { s.split(separator: ";").map(String.init) }
            print(Model.blockedNames(before: list(args[i + 1]), checked: list(args[i + 2]), refused: list(args[i + 3]))
                .joined(separator: ";"))
            exit(0)
        }
        if let i = args.firstIndex(of: "--prefix-target"), i + 1 < args.count {
            // Which runner a game's prefix gets (PrefixRunner.swift), for the tests.
            switch PrefixRunner.target(for: URL(fileURLWithPath: args[i + 1])) {
            case .success(let t):
                print("\(t.build) | \(t.flavor.rawValue) | \(t.loader.path) | \(t.server.path) | \(t.tool ?? "record")")
            case .failure(let f): print("refused | \(f.message)")
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--prefix-run"), i + 2 < args.count {
            // A program run in a game's prefix as the Games tab runs it; with --remember <key>
            // it is remembered as the menu remembers it. Waits for nothing it started.
            switch PrefixRunner.run(URL(fileURLWithPath: args[i + 2]), in: URL(fileURLWithPath: args[i + 1])) {
            case .success(let line):
                if let k = args.firstIndex(of: "--remember"), k + 1 < args.count {
                    PrefixRunner.remember(URL(fileURLWithPath: args[i + 2]), for: args[k + 1])
                }
                print(line)
            case .failure(let f): print("refused | \(f.message)"); exit(1)
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--prefix-last"), i + 1 < args.count {
            print(PrefixRunner.lastProgram(args[i + 1])?.path ?? "none")
            exit(0)
        }
        if args.contains("--fans-row-keep") {
            // The fan row in NotProton's panel (Fans.swift), as the agent keeps it.
            print(Fans.keepNotProtonRow() ?? "fans row: nothing to do")
            exit(0)
        }
        if let i = args.firstIndex(where: { $0.hasPrefix("--fans-") }) {
            // The fan helper (Fans.swift), for the tests: installed, removed, its state.
            if args[i] == "--fans-install" || args[i] == "--fans-remove" {
                if let error = Fans.change(install: args[i] == "--fans-install") { print(error); exit(1) }
            }
            print(Fans.state().rawValue)
            exit(0)
        }
        if args.contains("--rows-keep") {
            // NotProton's rows for every game (GeneralRows.swift), as the agent keeps them.
            let lines = NotProtonRow.keepAll()
            print(lines.isEmpty ? "rows: nothing to do" : lines.joined(separator: "\n"))
            exit(0)
        }
        if let i = args.firstIndex(of: "--plugins-activate"), i + 2 < args.count, ["on", "off"].contains(args[i + 2]) {
            // One NotProton plugin activated or deactivated, by its id, as the window's Activate and
            // Deactivate do (RowsByGame.setActive).
            guard RowsByGame.activatable().contains(args[i + 1]) else { print("\(args[i + 1]) has no Activate."); exit(1) }
            let said = RowsByGame.setActive(args[i + 1], args[i + 2] == "on")
            print(said.isEmpty ? "plugins: nothing to do" : said.joined(separator: "\n"))
            exit(0)
        }
        if let i = args.firstIndex(of: "--plugins-remove"), i + 1 < args.count {
            // One NotProton plugin taken out, by its id, as the window's Remove does.
            let (said, refused) = NotProtonPlugins.remove(args[i + 1])
            // The Game fixes entry, recorded as the window records it (Model.installPlugins): the agent
            // no longer takes up a NotProton game Steam installs (Agent.adoptFound).
            if !refused && args[i + 1] == GameFixesAhead.id { AutoSettings.recordGameFixes(false) }
            print(said.isEmpty ? "plugins: nothing to do" : said.joined(separator: "\n"))
            exit(refused ? 1 : 0)
        }
        if let i = args.firstIndex(of: "--plugins-install") {
            // The NotProton plugins installed as the window's Install does, every one or the one
            // whose id follows: Steam and NotProton closed.
            let only = i + 1 < args.count && !args[i + 1].hasPrefix("--") ? args[i + 1] : nil
            let (said, refused) = NotProtonPlugins.install(only: only)
            // Recorded as the window records it: the agent installs and keeps the fixes of the
            // NotProton games found here and of those Steam installs later (Agent.adoptFound).
            if !refused && (only == nil || only == GameFixesAhead.id) { AutoSettings.recordGameFixes(true) }
            print(said.isEmpty ? "plugins: nothing to do" : said.joined(separator: "\n"))
            exit(refused ? 1 : 0)
        }
        if args.contains("--plugins-summary") {
            // The sentences for the rows (RowsByGame.summary), for the tests: the lines
            // --plugins-install or --plugins-remove print, on standard input.
            var lines: [String] = []
            while let line = readLine(strippingNewline: true) { lines.append(line) }
            RowsByGame.summary(lines).forEach { print($0) }
            exit(0)
        }
        if let i = args.firstIndex(of: "--plugins-outcome") {
            guard i + 2 < args.count, ["install", "remove"].contains(args[i + 1]), ["done", "refused"].contains(args[i + 2]) else {
                FileHandle.standardError.write(Data("usage: --plugins-outcome <install|remove> <done|refused>\n".utf8))
                exit(2)
            }
            // What the window shows under the plugins list after an install or a removal, then,
            // after a line "--", what its Log keeps (PluginsOutcome), for the tests: the lines
            // --plugins-install or --plugins-remove print, on standard input.
            var lines: [String] = []
            while let line = readLine(strippingNewline: true) { lines.append(line) }
            let section = PluginsOutcome.section(lines, refused: args[i + 2] == "refused", remove: args[i + 1] == "remove")
            (section + ["--"] + PluginsOutcome.entry(lines)).forEach { print($0) }
            exit(0)
        }
        if args.contains("--plugins-notice") {
            // The plugins section as the notice above the tabs shows it (PluginsOutcome.notice),
            // for the tests: the section's lines, as --plugins-outcome prints them, on standard input.
            var lines: [String] = []
            while let line = readLine(strippingNewline: true) { lines.append(line) }
            PluginsOutcome.notice(lines).forEach { print($0) }
            exit(0)
        }
        if args.contains("--rows-by-game") || args.contains("--rows-by-game-report") {
            // NotProton rows switched on per game (RowsByGame.swift), as the agent does it while Steam is
            // closed; then, or alone with --rows-by-game-report, how each one stands.
            if args.contains("--rows-by-game") { RowsByGame.pass().forEach { print($0) } }
            print(RowsByGame.report())
            exit(0)
        }
        if let i = args.firstIndex(of: "--controls-row"), i + 2 < args.count {
            // "DualSense controllers" for one game, as Game Feel reads and switches it: status, on or off, then the app id.
            let game = InstalledGame(appid: args[i + 2], name: "", nonSteam: SteamShortcuts.isGameID(args[i + 2]))
            if args[i + 1] == "on" || args[i + 1] == "off" {
                if let why = ControlsRow.set(game, on: args[i + 1] == "on") { print(why); exit(1) }
            }
            switch ControlsRow.state(game) {
            case .on(let ours): print(ours ? "on, switched on here" : "on")
            case .off: print("off")
            case .notInstalled: print("not installed")
            case .otherTool(let tool): print("not for \(tool ?? "this game's tool"): \(ControlsChecks.why(tool: tool))")
            case .nonSteam: print("a game added to Steam")
            case .noNotProton: print("no NotProton")
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--steam-shortcut"), i + 2 < args.count {
            // A native port in Steam's library as a non-Steam game: "has <app>", or "add <name> <app>".
            if args[i + 1] == "has" {
                print(SteamShortcuts.has(app: URL(fileURLWithPath: args[i + 2])) ? "in Steam" : "not in Steam")
                exit(0)
            }
            guard args[i + 1] == "add", i + 3 < args.count else { print("usage: --steam-shortcut has <app> | add <name> <app>"); exit(1) }
            switch SteamShortcuts.add(name: args[i + 2], app: URL(fileURLWithPath: args[i + 3])) {
            case .success(let accounts): print(accounts == 0 ? "already in Steam" : "added for \(accounts) account(s)"); exit(0)
            case .failure(let why): print(why.text); exit(1)
            }
        }
        if args.contains("--window-log-report") {
            // Settings' Log (WindowLog): what it says empty, and how it lists what the window did.
            print(WindowLog.report())
            exit(0)
        }
        if args.contains("--native-sources-report") {
            // The ports built from sources (NativePort.swift): how the downloaded sources stand; nothing written.
            print(NativePort.sourcesReport())
            exit(0)
        }
        if args.contains("--native-installers-report") {
            // The native ports with their own installer (NativeInstallers.swift): how each one stands; nothing written.
            print(NativeInstallers.report())
            exit(0)
        }
        if let i = args.firstIndex(of: "--native-installer-stage"), i + 1 < args.count {
            // One port's installer downloaded, checked and taken out of its disk image, as the Recomp tab's
            // Install does before it opens it: where it is, or why not.
            guard let port = NativeInstallers.ports(fresh: true).first(where: { $0.id == args[i + 1] }) else {
                print("\(args[i + 1]) is no port the catalog names."); exit(1)
            }
            switch NativeInstallers.stage(port) {
            case .success(let installer): print(installer.path); exit(0)
            case .failure(let why): print(why.text); exit(1)
            }
        }
        if args.contains("--plugin-packages") {
            // The plugins MacGameFix packages for someone with NotProton and no MacGameFix (PluginPackages).
            print(PluginPackages.list())
            exit(0)
        }
        if let i = args.firstIndex(of: "--plugin-package"), i + 2 < args.count {
            // One plugin's files written into a folder of their own, as the app would install them:
            // --plugin-package <id> <folder>. What app/package-plugins.sh zips.
            switch PluginPackages.write(args[i + 1], into: URL(fileURLWithPath: args[i + 2])) {
            case .success(let files): files.forEach { print($0) }; exit(0)
            case .failure(let why): print(why.text); exit(1)
            }
        }
        if args.contains("--plugins-report") {
            // How each NotProton plugin MacGameFix carries stands (NotProtonPlugins.swift); nothing written.
            print(NotProtonPlugins.report())
            exit(0)
        }
        if args.contains("--cpu-row-keep") {
            // NotProton's "CPU cores" row (ProcessorsRow.swift), as the agent keeps it.
            print(ProcessorsRow.keep() ?? "processors row: nothing to do")
            exit(0)
        }
        if args.contains("--shader-cache-keep") || args.contains("--shader-cache-report") {
            // Each NotProton game's Metal cache made whole, as the agent does it; then, or alone
            // with --shader-cache-report, how it stands.
            if args.contains("--shader-cache-keep") { ShaderCache.keepAll().forEach { print($0) } }
            print(ShaderCache.coverage())
            exit(0)
        }
        if args.contains("--engine-report") {
            // Every CrossOver app and NotProton runner, and what the Wine modules' installer says of
            // it: all of them, then each improvement.
            let (dir, _) = Catalog.active(.modules)
            let builds = Engine.builds(in: dir)
            wait {
                let targets = Engine.targets()
                for t in targets {
                    var line = "\(t.name) | \(t.build)\(t.fex ? " | fex" : "") | \(await Engine.status(t, catalog: dir))"
                    if builds.first(where: { $0.build == t.build })?.kept(for: t) ?? false { line += " | kept" }
                    // A CrossOver app MacGameFix no longer keeps up (Engine.notKeptUp).
                    if Engine.notKeptUp(t, builds: builds, among: targets) != nil { line += " | not kept up" }
                    // Each improvement, and "left" where files of it from an earlier install are still there.
                    for part in EnginePart.allCases {
                        let (state, _, left) = await Engine.statusDetail(t, part: part, catalog: dir)
                        line += " | \(part.rawValue) \(state)\(left ? " left" : "")"
                    }
                    print(line)
                }
                return 0
            }
        }
        if let i = args.firstIndex(of: "--pad-game-report"), i + 2 < args.count {
            // A game's report, as Make a Report writes it, for the tests.
            let (dir, _) = Catalog.active(.modules)
            let appid = args[i + 1], path = args[i + 2]
            wait {
                var engines: [(name: String, build: String, state: String)] = []
                for t in Engine.targets() { engines.append((t.name, t.build, await Engine.status(t, catalog: dir).label)) }
                let store = PadStore.load()
                let name = store.games[appid]?.name ?? SteamGames.installed().first { $0.appid == appid }?.name ?? appid
                try? store.report(appid: appid, name: name, presets: PadPresets.load(), engines: engines)
                    .write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
                return 0
            }
        }
        if let i = args.firstIndex(of: "--probe-report"), i + 2 < args.count {
            // The Report tab's report for a game, for the tests: --probe-report <app id> <path> [symptom].
            let appid = args[i + 1], path = args[i + 2]
            guard let game = ProbeGames.all().first(where: { $0.appid == appid }) else { print("no such game: \(appid)"); exit(1) }
            let symptom = i + 3 < args.count ? ProbeSymptom.allCases.first { "\($0)" == args[i + 3] } ?? .other : .other
            let found = Catalog.fix(at: game.folder, in: Catalog.fixes(in: Catalog.active().dir))
            let fix = found.flatMap { $0.hidden ? nil : $0.name }
            let log = (try? String(contentsOf: PadStore.log, encoding: .utf8)) ?? ""
            // The fix's state as Games shows it: each installer asked (--status), as the window asks it.
            wait {
                let hits = fix == nil ? [] : await probedRows(AutoSettings.load(), catalog: Catalog.active().dir)
                let hit = hits.first { gameKey($0.folder, $0.game.name) == gameKey(game.folder, $0.game.name) }
                let text = Probe.report(game, symptom: symptom.rawValue, findings: Probe.look(game), fix: fix,
                                        hiddenFix: found.flatMap { $0.hidden ? $0.name : nil }, engines: [],
                                        padLines: log.split(separator: "\n").map(String.init).filter { $0.contains(" game=\(appid) ") },
                                        fixState: Probe.fixState(hit))
                try? text.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
                return 0
            }
        }
        if args.contains("--probe-games") {
            // The Report tab's games, for the tests.
            for game in ProbeGames.all() { print("\(game.appid) | \(game.name) | \(game.places.joined(separator: ", "))") }
            exit(0)
        }
        // Settings › Log lives in the window's memory; for the reports' flags, MACGAMEFIX_SESSION_LOG
        // names a file that stands for it, and the game's blocks are taken from it as the buttons take them.
        let sessionLog = ProcessInfo.processInfo.environment["MACGAMEFIX_SESSION_LOG"]
            .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?.components(separatedBy: "\n") ?? []
        if let i = args.firstIndex(of: "--fix-report"), i + 2 < args.count {
            // The report It Works… or Works Without the Fix… saves for a game of Games, for the
            // tests: --fix-report <game name> <path> [works|without]. Refused, with why, as the
            // button is, for a game whose fix is not in the state it needs.
            let name = args[i + 1], path = args[i + 2]
            let kind = i + 3 < args.count ? FixReport.Kind(rawValue: args[i + 3]) ?? .works : .works
            let (dir, _) = Catalog.active(), (modules, _) = Catalog.active(.modules)
            wait {
                let row = await FixReport.row(name, kind: kind, catalog: dir)
                guard let hit = row.hit else { print(row.why); return 1 }
                var engines: [(name: String, build: String, state: String)] = []
                for t in Engine.targets() { engines.append((t.name, t.build, await Engine.status(t, catalog: modules).label)) }
                let session = FixReport.session(sessionLog, game: hit.game.name, folder: hit.folder)
                let made = await FixReport.make(hit, kind: kind, catalog: dir, session: session, engines: engines)
                try? made.text.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
                return 0
            }
        }
        if let name = value("--fix-works-url") ?? value("--works-without-url") {
            // The form It Works… or Works Without the Fix… opens for a game, for the tests; refused as above.
            let kind: FixReport.Kind = value("--fix-works-url") != nil ? .works : .without
            let (dir, _) = Catalog.active()
            wait {
                let row = await FixReport.row(name, kind: kind, catalog: dir)
                guard let hit = row.hit else { print(row.why); return 1 }
                let session = FixReport.session(sessionLog, game: hit.game.name, folder: hit.folder)
                print(FixReport.issue(await FixReport.facts(hit, kind: kind, catalog: dir, session: session))?.absoluteString ?? "")
                return 0
            }
        }
        if let appid = value("--pad-share-url") {
            // The settings form Share These Settings opens for a game, for the tests.
            let store = PadStore.load()
            let name = store.games[appid]?.name ?? SteamGames.installed().first { $0.appid == appid }?.name ?? appid
            print(store.shareIssue(appid: appid, name: name, presets: PadPresets.load())?.absoluteString ?? "")
            exit(0)
        }
        if let appid = value("--pad-vibrates-url") {
            // The form It Vibrates opens for a game, for the tests.
            let store = PadStore.load()
            let name = store.games[appid]?.name ?? SteamGames.installed().first { $0.appid == appid }?.name ?? appid
            let library = ProbeGames.all().first { $0.appid == appid }.flatMap { Probe.look($0).padLibrary }
            let log = (try? String(contentsOf: PadStore.log, encoding: .utf8)) ?? ""
            print(store.vibratesIssue(appid: appid, name: name, presets: PadPresets.load(), library: library,
                                      log: log)?.absoluteString ?? "")
            exit(0)
        }
        if let root = value("--engine-install") ?? value("--engine-remove") {
            // One CrossOver, by the folder that holds lib/wine, for the tests; --part controls|rosetta
            // for one improvement, every one without it.
            let (dir, _) = Catalog.active(.modules)
            let path = Engine.resolved(root)
            guard let target = Engine.targets().first(where: { $0.key == path })
            else { print("not a CrossOver this app knows: \(root)"); exit(1) }
            let part = value("--part").flatMap(EnginePart.init(rawValue:))
            if value("--part") != nil, part == nil { print("unknown improvement: \(value("--part")!)"); exit(2) }
            let remove = args.contains("--engine-remove")
            wait {
                let code = await Engine.run(target, part: part, catalog: dir, remove ? ["--restore"] : []) { print($0) }
                // As from the window: what is put in is kept, what is taken out is left alone.
                if code == 0 {
                    var settings = AutoSettings.load()
                    for p in part.map({ [$0] }) ?? EnginePart.allCases { settings.setKept(p, target.key, !remove) }
                    settings.save()
                }
                return code
            }
        }
        if let source = value("--update-from") {
            let key = value("--pubkey") ?? Updater.publicKey
            let kind = value("--kind").flatMap(CatalogKind.init(rawValue:)) ?? .fixes
            wait {
                do {
                    print(try await Updater.update(kind, from: URL(fileURLWithPath: source), publicKey: key))
                    return 0
                } catch {
                    print("refused: \(error.localizedDescription)")
                    return 1
                }
            }
        }
        if let path = value("--new-signing-key") {
            // A publisher's key: the private half to the file, the public half
            // printed, for Updater.publicKey.
            let key = Curve25519.Signing.PrivateKey()
            guard FileManager.default.createFile(atPath: path, contents: Data((key.rawRepresentation
                .base64EncodedString() + "\n").utf8), attributes: [.posixPermissions: 0o600]) else { exit(1) }
            print(key.publicKey.rawRepresentation.base64EncodedString())
            exit(0)
        }
        if let out = value("--make-catalog"), let key = value("--key") {
            let resources = value("--from").map { URL(fileURLWithPath: $0) }
                ?? Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
            // Each catalog the folder has a manifest for: the fixes', the Wine modules' and the NotProton plugins'.
            let kinds = CatalogKind.allCases.filter { Catalog.manifest(in: resources, $0) != nil }
            guard !kinds.isEmpty else { print("no catalog.json"); exit(1) }
            do {
                for kind in kinds {
                    let manifest = Catalog.manifest(in: resources, kind)!
                    try Updater.makeRelease(kind, from: resources, to: URL(fileURLWithPath: out),
                                            keyFile: URL(fileURLWithPath: key), version: manifest.version,
                                            minimumApp: manifest.minimumApp, names: manifest.files.keys.sorted(),
                                            notes: manifest.notes)
                    print("\(kind.stem) \(manifest.version) written to \(out)")
                }
                exit(0)
            } catch {
                print("could not write the catalog: \(error.localizedDescription)")
                exit(1)
            }
        }
        MacGameFixApp.main()
    }
}

private final class ExitBox: @unchecked Sendable { var code: Int32 = 0 }
