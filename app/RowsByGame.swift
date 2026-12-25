// NotProton rows switched on for a game, once, by MacGameFix.
//
// NotProton loads a plugin only into a game whose row is switched on in the game's launch
// options (NOTPROTON_<ID>=1); a row has no "on for every game". So the rows a game is known to
// want are switched on for it here, from four sources:
//
//   the catalog   notproton-rows.json, carried by the signed fixes catalog: for each game by its
//                 Steam app id, the rows that help it (Shaders kept whole for Ori and Phantom
//                 Blade Zero). A catalog update adds games without a new app.
//   Game Feel     a game whose DualSense options were set up there gets the DualSense
//                 controllers row, which loads the library that reads those options.
//   every game    the DualSense controllers row again, for every Steam game that runs on a tool
//                 the row is for: the pad's options are every game's unless a game has its own
//                 (Pad.swift), and a runner that keeps CodeWeavers' files gives a game none of
//                 them without the row. So installing the plugin is what puts the controls into
//                 every game, as the Wine modules in a runner did, and Game Feel's switch takes
//                 them out of one. The Video codecs row too (2026-12-07, the user's decision, as
//                 CXPatcher and MacGameVideoFix put their codecs in for every game): it only adds
//                 decoders CrossOver's GStreamer lacks, and where both have one (VP9) CrossOver's
//                 own VideoToolbox decoder, vtdec_hw, ranks above the row's vp9dec. And the
//                 Audio at any output rate row (2026-12-15, the user's decision): CodeWeavers'
//                 winecoreaudio.so makes a game crackle at an output that does not run at
//                 48 kHz, and nobody can say which game opens two streams; with an output and
//                 streams at 48 kHz both files give the same periods. Its tools are the 41428
//                 and 41531 ones alone.
//   ahead         a game fix laid down before its game (GameFixesAhead, NotProtonPlugins.swift):
//                 the rows it uses, the Game fix row, a row the fix brings with it (Engine fixes
//                 for Rayman Legends Retold and Phantom Blade Zero) or a row of the game's own
//                 (NINJA GAIDEN 3's and Phantom Blade Zero's DLLs; 2026-12-08), each on the tools
//                 its record names; and the Game fix row of a game whose files cannot go ahead
//                 (game-switches-ahead.txt: Marvel's Spider-Man 2). A row's "default" in its
//                 record is only what the game's page shows; NotProton applies the row only with
//                 its variable in the launch options (webpatch.c, feat_rows), so the fix laid down
//                 ahead does nothing until this switches it on. Since 2026-12-14 (the user's
//                 decision) these go in whether Steam has the game or not, a game it has no entry
//                 for getting one (steam-launch-options.pl --create), on the tool Steam gives a
//                 game it has no mapping for: so when Steam installs or updates the game, its
//                 fix files go in with Steam open (Agent.adoptFound), with nothing left to write
//                 into the launch options. Until then they went in once Steam had the game.
//                 Only for a game the agent would take up: not a fix being tested while those
//                 are hidden, a game whose Keep was turned off or one played in CrossOver (the
//                 review of 2026-12-14).
//
// Installing a plugin is not activating it (the user, 2026-12-20, after NotProton's author found
// the Audio at any output rate row and others in his games' launch options without having asked
// for them). A plugin's row goes into the games of the catalog and of every game only once the
// person presses that plugin's Activate (Improvements › NotProton plugins; `active`), and then
// into the games Steam installs later too; Deactivate gives each of those games its launch options
// back, through its journal, with Steam closed. One at a time: there is no Activate All, since not
// every row is wanted in every game. A game's fix switches its own rows on (ahead, and the agent's
// install of a game Steam installs), since the fix does nothing without them; so does Game Feel,
// for a game set up there, and its switch (byHand), which Deactivate leaves alone.
//
// A row is switched on only where its plugin is installed and in place, only for a game a Steam
// library has (an ahead row: any game) that runs on a NotProton tool the row is for (a game set up in Game Feel may run
// on CrossOver 26.3's tool, where the controls row is not offered, or not on NotProton at all), only while
// Steam is closed (Steam writes the launch options back when it quits), and only once for each
// game: steam-launch-options.pl writes it in front of the game's options and keeps a journal of
// what was there. A row the player then switches off, in Steam or in Game Feel, stays off.
// Game Feel's own switch for the controls row (ControlsRow, NotProtonPlugins.swift) writes
// through the same journal and the same record, so the two never disagree about a game.
// Removing the plugin gives each game's launch options back as they were, through its journal.
// Options that start with a program rather than variables are not touched, and that is noted.
// MacGameFix's own play scripts are the exception (the user, 2026-12-15): F1 25's and EA SPORTS
// FC 27's fixes put theirs right before %command%, and a row goes in front of it as into any
// game's options, the script kept where it is (steam-launch-options.pl --keep). Only the one
// script of that game, at the path its installer writes, in the quotes it writes it in.
//
// The JSON has a schema version, and the app says in its Info.plist which one it reads
// (MacGameFixRowsSchemaVersion), so another program can tell what this app understands without
// trying it; a newer schema than this app reads is not applied. The idea of a versioned JSON
// with the version in the Info.plist is from Tobias Sauer's games report (PR #139).
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum RowsByGame {
    /// The notproton-rows.json schema this app reads.
    static let schema = 1
    static let controls = "NOTPROTON_MGF_CONTROLS"
    /// The rows every Steam game gets, where it runs on a tool the row is for.
    static let everyGame = [controls, "NOTPROTON_OPUS_VP9", "NOTPROTON_MGF_AUDIO_RATE"]
    /// Rows MacGameFix no longer writes, taken back out of the games they were switched on for:
    /// the controls' FEX row, whose variant the controls row brings itself now.
    static let retired = ["NOTPROTON_MGF_CONTROLS_FEX"]

    struct Table: Decodable {
        let schema: Int
        let games: [Entry]
    }
    struct Entry: Decodable {
        let appid: String
        let title: String
        let rows: [String]
    }

    /// One row for one game, and where it came from.
    struct Want: Hashable {
        let appid: String
        let id: String
        let why: String
    }

    /// The play script a game's fix of MacGameFix's puts right before %command%, by app id, under
    /// MacGameFix's folder: install-f125-swofty.sh's and install-fc27-live-editor.sh's STORE.
    static let playScripts = ["3059520": "swofty/f125-swofty-play.sh", "4080220": "fc27-live-editor/fc27-le-play.sh"]
    static func playScript(_ appid: String) -> URL? { playScripts[appid].map { Paths.support.appendingPathComponent($0) } }
    /// What a refusal for another program is recorded as. Until 2026-12-15 a game's own play
    /// script was refused too, with the words of `refusedBefore`.
    static let refused = "refused the launch options start with a program that is not ours"
    static let refusedBefore = "refused the launch options start with a program"

    static var record: URL { Paths.support.appendingPathComponent("notproton-rows.applied") }
    /// "<app id> <id>" of each row Game Feel's switch put in (ControlsRow.set), one a line: the
    /// person's, so the pass does not give it back when Settings › Steam is off. A file of its own,
    /// so an older app reading the record sees the same "on" as before.
    static var byHandRecord: URL { Paths.support.appendingPathComponent("notproton-rows.by-hand") }
    static var journals: URL { Paths.support.appendingPathComponent("notproton-rows") }
    static func journal(_ appid: String, _ id: String) -> URL { journals.appendingPathComponent("\(appid)-\(id).json") }

    /// The catalog's table; nil when there is none, or its schema is newer than this app reads.
    static func table(in dir: URL = Catalog.active().dir) -> Table? {
        // MACGAMEFIX_ROWS_TABLE stands in for the catalog's in the tests.
        let file = ProcessInfo.processInfo.environment["MACGAMEFIX_ROWS_TABLE"].map { URL(fileURLWithPath: $0) }
            ?? dir.appendingPathComponent("notproton-rows.json")
        guard let data = try? Data(contentsOf: file),
              let table = try? JSONDecoder().decode(Table.self, from: data), table.schema <= schema else { return nil }
        return table
    }

    /// Every row some source wants, for every game it names.
    static func wanted() -> [Want] {
        var out: [Want] = []
        for game in table()?.games ?? [] where game.appid.allSatisfy(\.isNumber) && !game.appid.isEmpty {
            out += game.rows.map { Want(appid: game.appid, id: $0, why: "catalog") }
        }
        if PadStore.exists {
            for (appid, game) in PadStore.load().games
            where appid.allSatisfy(\.isNumber) && !appid.isEmpty && !game.options.lines.isEmpty {
                out.append(Want(appid: appid, id: controls, why: "Game Feel"))
            }
        }
        // A game fix laid down before its game (GameFixesAhead): its rows, whether Steam has the game
        // or not (pass). Only for a game the agent would take up (Agent.adoptFound), since a switch
        // written ahead lets its fix go in with Steam open: not a fix still being tested unless the
        // person shows those (AutoSettings.testingFixes; The Wolf Among Us Remastered), nor a game
        // whose Keep they turned off, nor one they play in CrossOver (Marvel's Spider-Man 2 too).
        // Those settings name a game by its folder and title; ahead there may be no folder, so a
        // game of that title in any folder counts (the review of 2026-12-14). A game the tables
        // give no title for is not judged.
        let ahead = GameFixesAhead.rows()
        if !ahead.isEmpty {
            let settings = AutoSettings.load(), titles = GameFixesAhead.titles()
            let taken = Set(Catalog.games(in: Catalog.active().dir, testing: settings.testingFixes)
                .filter { $0.byHand == nil }.map(\.name))
            let left = Set((settings.keepDeclined + settings.crossOverGames).compactMap { key in
                key.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init)
            })
            for row in ahead {
                if let title = titles[row.appid], !taken.contains(title) || left.contains(title) { continue }
                out.append(Want(appid: row.appid, id: row.id, why: "ahead"))
            }
        }
        let tools = PrefixRunner.toolMap()
        for game in SteamGames.installed() where !game.nonSteam {
            for id in everyGame where runsOn(game.appid, id, in: tools) {
                out.append(Want(appid: game.appid, id: id, why: "every game"))
            }
        }
        // One for a game and a row: the first source that names it is the one the report gives.
        var seen: Set<String> = []
        return out.filter { seen.insert("\($0.appid) \($0.id)").inserted }.sorted { ($0.appid, $0.id) < ($1.appid, $1.id) }
    }

    /// What was done for each game and row: "<app id> <id> on" or "<app id> <id> refused <why>".
    /// A refusal from before 2026-12-15 of a game with a play script of ours is left out, so the
    /// row is tried once more: that script is what it refused. A new refusal has other words.
    static func done() -> [String: String] {
        let text = (try? String(contentsOf: record, encoding: .utf8)) ?? ""
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ", maxSplits: 2).map(String.init)
            guard words.count >= 3 else { continue }
            if words[2] == refusedBefore && playScripts[words[0]] != nil { continue }
            out["\(words[0]) \(words[1])"] = words[2]
        }
        return out
    }

    static func save(_ done: [String: String]) {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        let text = done.keys.sorted().map { "\($0) \(done[$0]!)" }.joined(separator: "\n")
        try? (text.isEmpty ? "" : text + "\n").write(to: record, atomically: true, encoding: .utf8)
    }

    /// Whether a Steam library has the game.
    static func installed(_ appid: String) -> Bool {
        let fm = FileManager.default
        return Libraries.all(extra: []).contains {
            fm.fileExists(atPath: $0.deletingLastPathComponent().appendingPathComponent("appmanifest_\(appid).acf").path)
        }
    }

    /// Whether the game runs on a tool the row is for: the tools its row names (a plugin's, or the
    /// record a game's fix wrote, recordLines), or any of NotProton's where it names none. A row
    /// on a tool it is not for would only be a variable in the game's launch options that nothing
    /// reads. `map` is PrefixRunner.toolMap(), for a caller that asks for many games.
    static func runsOn(_ appid: String, _ id: String, in map: [String: String]? = nil) -> Bool {
        guard let tool = PrefixRunner.mappedTool(appid, in: map)?.lowercased() else { return false }
        let lines = NotProtonPlugins.all.first { $0.id == id }?.rest ?? recordLines(appid, id)
        let tools = lines.filter { $0.hasPrefix("tools = ") }
            .map { String($0.dropFirst(8)).trimmingCharacters(in: CharacterSet(charactersIn: "*")).lowercased() }
        return tools.isEmpty ? tool.hasPrefix("notproton") : tools.contains { tool.hasPrefix($0) }
    }

    /// The lines of a row that is no plugin of the list, as a game's fix wrote it into NotProton's
    /// plugins folder: the game's own record (mgf-<app id>.conf, Phantom Blade Zero's DLLs) or a
    /// shared row (mgf-shared.conf: Engine fixes, Game fix). NotProton offers a row only on the
    /// tools its record names, so these say where switching it on does anything. Until 2026-12-08
    /// such a row was taken to be for every NotProton tool, so Engine fixes, a row for the Rosetta
    /// tools, would go into the launch options of a game laid down ahead that runs on the FEX tool,
    /// where nothing reads it, and the record of it kept it from being looked at again. Empty
    /// where neither file has the row: any NotProton tool, as before.
    static func recordLines(_ appid: String, _ id: String) -> [String] {
        for file in ["mgf-\(appid).conf", "mgf-shared.conf"] {
            guard let text = try? String(contentsOf: NotProtonRow.folder.appendingPathComponent(file), encoding: .utf8) else { continue }
            var inside = false, found = false, lines: [String] = []
            for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if line.hasPrefix("[") {
                    if found { break }
                    inside = line == "[\(id)]"
                    found = inside
                } else if inside {
                    lines.append(line)
                }
            }
            if found { return lines }
        }
        return []
    }

    /// The rows this pass switched on for a game Steam now starts through the recomp tool
    /// (nsr_proton): a port of the game took its place. Their switches do nothing there (NSR's
    /// launcher takes only the rows that name its tool, since 2026-12-09; before, a row that named
    /// none went to every tool). A recomp's rows are its own three, the Metal HUD, the fans and the
    /// shader cache (the user, 2026-12-09), so each is given back, and none is switched on again
    /// while the game stays there (runsOn).
    static func onRecomps(_ done: [String: String]) -> [String] {
        let map = PrefixRunner.toolMap()
        return done.filter { $0.value == "on" }.keys.sorted().filter { key in
            let appid = String(key.split(separator: " ")[0])
            return PrefixRunner.mappedTool(appid, in: map)?.lowercased() == RecompHUDRows.tool
        }
    }

    /// What Game Feel did for a game and a row, "on" or "off", noted where the pass reads it.
    static func note(_ appid: String, _ id: String, _ what: String) {
        var all = done()
        all["\(appid) \(id)"] = what
        save(all)
        var hand = byHand()
        if what == "on" { hand.insert("\(appid) \(id)") } else { hand.remove("\(appid) \(id)") }
        saveByHand(hand)
    }

    /// The plugins that have an Activate: those whose row MacGameFix puts into games, every game's
    /// and the catalog's.
    static func activatable(_ table: Table? = table()) -> Set<String> {
        Set(everyGame + (table?.games ?? []).flatMap(\.rows)).intersection(NotProtonPlugins.all.map(\.id))
    }

    /// The plugins activated (AutoSettings.activePlugins). Before anyone pressed Activate or
    /// Deactivate, a plugin whose row an earlier MacGameFix switched on in a game counts as
    /// activated, so what is there stays and goes on as before. MACGAMEFIX_ACTIVE_PLUGINS stands
    /// in for it in the tests, whose settings file is written over many times: "all", or ids
    /// separated by commas.
    static func active() -> Set<String> {
        if let value = ProcessInfo.processInfo.environment["MACGAMEFIX_ACTIVE_PLUGINS"] {
            return value == "all" ? activatable() : Set(value.split(separator: ",").map(String.init))
        }
        if let list = AutoSettings.load().activePlugins { return Set(list) }
        // Not a row a game's fix or Game Feel switched on: that one says nothing of the plugin.
        let ids = activatable(), hand = byHand()
        let mine = Set(wanted().filter { $0.why == "ahead" || $0.why == "Game Feel" }.map { "\($0.appid) \($0.id)" })
        return Set(done().filter { $0.value == "on" && !hand.contains($0.key) && !mine.contains($0.key) }.keys
            .compactMap { $0.split(separator: " ").last.map(String.init) }.filter { ids.contains($0) })
    }

    /// A plugin activated or deactivated: recorded, then its rows switched on in its games or
    /// given back, now if Steam is closed, else at the agent's first pass after it quits. What was done.
    static func setActive(_ id: String, _ on: Bool) -> [String] {
        var list = active()
        if on { list.insert(id) } else { list.remove(id) }
        var settings = AutoSettings.load()
        settings.activePlugins = list.sorted()
        settings.save()
        return pass()
    }

    /// What an install says when a plugin with an Activate went in and is not activated.
    static let leftAlone = "Installed, and in no game yet: press Activate to switch its row on in your games."

    static func byHand() -> Set<String> {
        let text = (try? String(contentsOf: byHandRecord, encoding: .utf8)) ?? ""
        return Set(text.split(separator: "\n").map(String.init))
    }

    static func saveByHand(_ keys: Set<String>) {
        guard !keys.isEmpty else { try? FileManager.default.removeItem(at: byHandRecord); return }
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        try? (keys.sorted().joined(separator: "\n") + "\n").write(to: byHandRecord, atomically: true, encoding: .utf8)
    }

    /// The program that writes a game's launch options. MACGAMEFIX_LAUNCH_OPTIONS stands in for it
    /// in the tests, which must not ask whether the Mac's own Steam is running.
    static var writer: URL {
        if let path = ProcessInfo.processInfo.environment["MACGAMEFIX_LAUNCH_OPTIONS"] { return URL(fileURLWithPath: path) }
        return Catalog.active().dir.appendingPathComponent("steam-launch-options.pl")
    }

    /// Whether the writer knows --keep. The one of a catalog from before 2026-12-15 does not and
    /// dies on it, and a catalog published later from a branch without it is newer than the one
    /// this app carries, so it is the active one (the review of 2026-12-15).
    static var keeps: Bool { (try? String(contentsOf: writer, encoding: .utf8))?.contains("'--keep'") == true }

    /// `create`: an entry is made for a game Steam's settings have none for (an ahead row's game,
    /// installed or not: Steam makes a game's entry only at its first start).
    /// The game's play script of ours, where it has one, is kept before %command% (`playScripts`).
    /// Not for status, which reads only the variables in front of any program, and not with a
    /// writer that does not know --keep (`keeps`).
    static func options(_ mode: String, _ appid: String, _ id: String, create: Bool = false) -> (Int32, String) {
        let keep = mode == "status" || !keeps ? [] : playScript(appid).map { ["--keep", $0.path] } ?? []
        return NotProtonPlugins.command("/usr/bin/perl", [writer.path, mode, appid, journal(appid, id).path] + keep + (create ? ["--create"] : []) + ["\(id)=1"],
                                        ["HOME": Paths.home.path])
    }

    /// The rows whose plugin is installed and in place, by id.
    static func ready() -> Set<String> {
        guard let states = NotProtonPlugins.states() else { return [] }
        return Set(states.filter { $0.state == .inPlace }.map(\.id))
    }

    /// Every wanted row not switched on yet, switched on: nothing while Steam is open. What was done.
    static func pass() -> [String] {
        let ready = ready()
        let stale = retired.filter { id in Self.done().keys.contains { $0.hasSuffix(" \(id)") } }
        var done = Self.done()
        // A game fix laid down ahead is there by the script's word: its row is not a plugin of the list.
        // Its rows go in whether Steam has the game or not (2026-12-14); every other row waits for it.
        // A game with a play script of ours waits for a writer that keeps it: without one its rows
        // would be refused as starting with a program, and never tried again.
        // A plugin's row goes in only once it is activated; a game's fix's own rows and Game Feel's always.
        let keeps = keeps, active = active(), activatable = activatable()
        let mine = Set(wanted().filter { $0.why == "ahead" || $0.why == "Game Feel" }.map { "\($0.appid) \($0.id)" })
        let todo = wanted().filter {
            ($0.why == "ahead" || $0.why == "Game Feel" || active.contains($0.id))
                && (ready.contains($0.id) || $0.why == "ahead") && done["\($0.appid) \($0.id)"] == nil
                && ($0.why == "ahead" || installed($0.appid)) && runsOn($0.appid, $0.id)
                && (keeps || playScript($0.appid) == nil)
        }
        let recomps = onRecomps(done)
        // A plugin deactivated: each row of it the pass switched on is given back, not one a game's
        // fix or Game Feel wants, nor one Game Feel's switch put in (byHand).
        let hand = byHand()
        let back = done.filter { entry in
            guard entry.value == "on", !hand.contains(entry.key), !mine.contains(entry.key),
                  let id = entry.key.split(separator: " ").last.map(String.init) else { return false }
            return activatable.contains(id) && !active.contains(id)
        }.keys.sorted()
        guard !todo.isEmpty || !stale.isEmpty || !recomps.isEmpty || !back.isEmpty,
              !NotProtonHost.open().contains("Steam") else { return [] }
        var said = stale.flatMap(undo)
        done = Self.done()
        func giveBack(_ key: String, _ words: String) {
            let parts = key.split(separator: " ").map(String.init)
            if options("status", parts[0], parts[1]).0 != 0 {
                // The player took it out in Steam already: nothing to give back, and it stays out
                // if the game goes back to a NotProton tool, or Settings › Steam is turned on again.
                try? FileManager.default.removeItem(at: journal(parts[0], parts[1]))
                done[key] = "refused the player took it out of the launch options"
                return
            }
            let (status, output) = options("restore", parts[0], parts[1])
            guard status == 0 else {
                said.append("\(key): launch options not given back, \(output.split(separator: "\n").last.map(String.init) ?? "it failed")")
                return
            }
            done[key] = nil
            said.append("\(key): \(words)")
        }
        for key in recomps where done[key] == "on" { giveBack(key, "launch options given back, the game is a recomp now") }
        for key in back where done[key] == "on" { giveBack(key, "launch options given back") }
        save(done)
        try? FileManager.default.createDirectory(at: journals, withIntermediateDirectories: true)
        for want in todo {
            // Every ahead row may make the game's entry, not only that of a game Steam does not have:
            // a game Steam installed and never started has no apps/<id> entry either, and was refused
            // as "missing from Steam's user settings" at every pass with Steam closed (the review of
            // 2026-12-14). A test with the real Steam that day showed it keeps an entry made for a
            // game never on the Mac; that it keeps one made for a game it has and never started is
            // inferred from that, not tested.
            let (status, output) = options("install", want.appid, want.id, create: want.why == "ahead")
            let key = "\(want.appid) \(want.id)"
            if status == 0 {
                // An ahead row of a game Steam does not have is not looked at again either: a test
                // with the real Steam (2026-12-14) showed it keeps an apps/<id> entry made for a
                // game never on the Mac across an open and a quit, so the switch is still there
                // when Steam installs the game.
                done[key] = "on"
                said.append("\(key): switched on (\(want.why))")
            } else if output.contains("start with a program") {
                // The player's own, or another fix's: never touched, and not tried again.
                done[key] = refused
                said.append("\(key): not switched on, the game's launch options start with a program that is not ours")
            }
            // Anything else (a row that is not ahead, of a game Steam has not started yet, has no entry
            // to write into) is tried again at the next pass, without a word each time: the report
            // says what waits.
        }
        save(done)
        return said
    }

    /// Every game's launch options given back for one row, as they were before it was switched on;
    /// for a plugin being removed (Steam closed). What was done.
    static func undo(_ id: String) -> [String] {
        var done = Self.done()
        var said: [String] = []
        for key in done.keys.sorted() where key.hasSuffix(" \(id)") {
            let appid = String(key.split(separator: " ")[0])
            if done[key] == "on" {
                let (status, output) = options("restore", appid, id)
                guard status == 0 else {
                    said.append("\(key): launch options not given back, \(output.split(separator: "\n").last.map(String.init) ?? "it failed")")
                    continue
                }
                said.append("\(key): launch options given back")
            }
            done[key] = nil
        }
        save(done)
        saveByHand(byHand().filter { !$0.hasSuffix(" \(id)") })
        return said
    }

    /// What the window shows of an install or a removal: the lines pass() and undo() give, one
    /// for each game and row ("<app id> <id>: switched on (every game)"), said as one sentence
    /// for each row and outcome, with the games named where there are three or fewer and counted
    /// where there are more. With the Audio at any output rate row on 41 games, an install wrote
    /// 41 such lines under the plugins list (the user, 2026-12-15: "that big text cannot stay
    /// there"). A refusal and a launch option given back are said once for all rows, since both
    /// are the game's options and not the row's. A launch option not given back keeps its row,
    /// every game's name and the reason. Every other line is kept as it is. The
    /// activity log, the agent and the command line keep the lines of each game. Names come from
    /// Steam's appmanifests and the catalog's tables (gameNames); a game with no name is counted,
    /// never named by its app id, except in a failure, which says "Steam app <id>".
    static func summary(_ lines: [String]) -> [String] {
        guard lines.contains(where: { parse($0) != nil }) else { return lines }
        let labels = Dictionary(NotProtonPlugins.all.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })
        return summary(lines, names: gameNames(), label: { rowLabel($0, appid: $1, labels: labels) })
    }

    /// The summary from the names (app id to name) and the row labels (row id, app id) given.
    /// The sentences stand together where the first game's line stood: each row's in the order the
    /// rows came, every game first, then ahead, then the catalog and Game Feel, then what was
    /// not given back; after the rows, the refusals and the launch options given back.
    static func summary(_ lines: [String], names: [String: String], label: (String, String) -> String) -> [String] {
        var out: [String] = [], at: Int?
        var groups: [(kind: Outcome, label: String, games: [String])] = [], index: [String: Int] = [:], rows: [String] = []
        for line in lines {
            guard let (appid, id, kind) = parse(line) else { out.append(line); continue }
            if at == nil { at = out.count }
            // Refusals and options given back are the game's, so one sentence covers every row.
            let name = kind.rank >= 4 ? "" : label(id, appid)
            if !rows.contains(name) { rows.append(name) }
            let key = "\(kind)|\(name)"
            if let i = index[key] {
                if !groups[i].games.contains(appid) { groups[i].games.append(appid) }
            } else {
                index[key] = groups.count
                groups.append((kind, name, [appid]))
            }
        }
        guard let at else { return out }
        func games(_ ids: [String], always: Bool = false) -> String {
            let named = ids.map { names[$0] ?? (always ? SteamGames.label($0) : "") }
            guard always || (ids.count <= 3 && !named.contains("")) else { return ids.count == 1 ? "1 game" : "\(ids.count) games" }
            return named.count < 2 ? named.joined() : named.dropLast().joined(separator: ", ") + " and " + named.last!
        }
        let order = groups.indices.sorted {
            let a = groups[$0], b = groups[$1]
            return (a.kind.rank >= 4 ? 1 : 0, a.kind.rank >= 4 ? a.kind.rank : rows.firstIndex(of: a.label)!, a.kind.rank, $0)
                < (b.kind.rank >= 4 ? 1 : 0, b.kind.rank >= 4 ? b.kind.rank : rows.firstIndex(of: b.label)!, b.kind.rank, $1)
        }
        let sentences = order.map { i -> String in
            let g = groups[i], one = g.games.count == 1
            switch g.kind {
            case .on(let why):
                switch why {
                case "every game": return "\(g.label): switched on for \(games(g.games))."
                case "ahead": return "\(g.label): switched on ahead for \(games(g.games))."
                default: return "\(g.label): switched on for \(games(g.games)), from \(why == "catalog" ? "the catalog" : why)."
                }
            case .notBack(let reason):
                // The reason is the last line steam-launch-options.pl wrote, most often a sentence
                // with its own capital and full stop, so it stands after a colon, a stop added if missing.
                let stop = reason.hasSuffix(".") || reason.hasSuffix("!") || reason.hasSuffix("?") ? "" : "."
                return "\(g.label): launch options not given back for \(games(g.games, always: true)): \(reason)\(stop)"
            case .program:
                return "Not switched on for \(games(g.games)): \(one ? "its" : "their") launch options start with a program."
            case .back:
                return "Launch options given back for \(games(g.games))."
            case .backRecomp:
                return "Launch options given back for \(games(g.games)), which \(one ? "is a recomp" : "are recomps") now."
            }
        }
        out.insert(contentsOf: sentences, at: at)
        return out
    }

    /// What a line of pass() or undo() says, as summary() groups it.
    enum Outcome: CustomStringConvertible {
        case on(String), program, back, backRecomp, notBack(String)
        /// Where its sentence stands: a row's switched on for every game, ahead, from another
        /// source, not given back; then, from 4, the game's own: refused, given back.
        var rank: Int {
            switch self {
            case .on(let why): return why == "every game" ? 0 : why == "ahead" ? 1 : 2
            case .notBack: return 3
            case .program: return 4
            case .back: return 5
            case .backRecomp: return 6
            }
        }
        var description: String {
            switch self {
            case .on(let why): return "on \(why)"
            case .program: return "program"
            case .back: return "back"
            case .backRecomp: return "recomp"
            case .notBack(let reason): return "not back \(reason)"
            }
        }
    }

    /// "<app id> <id>: <outcome>", or nil for any other line, which summary() keeps as it is.
    static func parse(_ line: String) -> (appid: String, id: String, kind: Outcome)? {
        let words = line.split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2, !words[0].isEmpty, words[0].allSatisfy(\.isNumber),
              let colon = words[1].range(of: ": ") else { return nil }
        let id = String(words[1][..<colon.lowerBound]), rest = String(words[1][colon.upperBound...])
        guard !id.isEmpty, id.allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }) else { return nil }
        let kind: Outcome
        if rest.hasPrefix("switched on ("), rest.hasSuffix(")") {
            kind = .on(String(rest.dropFirst("switched on (".count).dropLast()))
        } else if rest.hasPrefix("not switched on, the game's launch options start with a program") {
            // Also "... a program that is not ours", the words once the rows go in front of MacGameFix's own play scripts.
            kind = .program
        } else if rest == "launch options given back" {
            kind = .back
        } else if rest == "launch options given back, the game is a recomp now" {
            kind = .backRecomp
        } else if rest.hasPrefix("launch options not given back, ") {
            kind = .notBack(String(rest.dropFirst("launch options not given back, ".count)))
        } else {
            return nil
        }
        return (words[0], id, kind)
    }

    /// A row's name as the Games tab says it (LaunchRows.name): the plugin's label, Engine fixes,
    /// Game fix for the rows a game's fix brings; else the label its record in NotProton's
    /// plugins folder gives it, without " (MacGameFix)"; else its variable.
    static func rowLabel(_ id: String, appid: String, labels: [String: String]) -> String {
        if let label = labels[id] { return label }
        if id == EveryGameRows.id { return EveryGameRows.label }
        // A retired row is the controls' FEX row, which the catalog no longer lists: it is said
        // as the controls row, not as a game's fix.
        if retired.contains(id) { return rowLabel(controls, appid: appid, labels: labels) }
        if id.hasPrefix("NOTPROTON_MGF_") { return "Game fix" }
        if let line = recordLines(appid, id).first(where: { $0.hasPrefix("label = ") }) {
            let label = String(line.dropFirst("label = ".count)).replacingOccurrences(of: " (MacGameFix)", with: "")
            if !label.isEmpty { return label }
        }
        return id
    }

    /// App id to the game's name: Steam's appmanifests (and the games added to Steam), then the
    /// catalog's table of rows and the titles of the game fixes laid down ahead, for a game Steam
    /// does not have.
    static func gameNames() -> [String: String] {
        var out = GameFixesAhead.titles()
        for game in table()?.games ?? [] where !game.title.isEmpty { out[game.appid] = game.title }
        for game in SteamGames.installed() where !game.name.isEmpty { out[game.appid] = game.name }
        return out
    }

    /// One line for each wanted row, for --rows-by-game-report and the tests.
    static func report() -> String {
        let ready = ready(), done = done(), map = PrefixRunner.toolMap(), keeps = keeps, active = active()
        // A recomp's rows are its own three: the others are not named for it, unless one is still
        // switched on there, to be given back.
        let lines = wanted().filter {
            done["\($0.appid) \($0.id)"] == "on" || PrefixRunner.mappedTool($0.appid, in: map)?.lowercased() != RecompHUDRows.tool
        }.map { want -> String in
            let key = "\(want.appid) \(want.id)"
            let state: String
            if let d = done[key] {
                state = d == "on" ? "switched on" : d == "off" ? "switched off in Game Feel"
                    : d.replacingOccurrences(of: "refused ", with: "not switched on, ")
            }
            else if want.why != "ahead" && want.why != "Game Feel" && !active.contains(want.id) { state = "the plugin is not activated" }
            else if !ready.contains(want.id) && want.why != "ahead" { state = "waits for its plugin" }
            else if want.why != "ahead" && !installed(want.appid) { state = "the game is not installed" }
            else if !runsOn(want.appid, want.id) { state = "the game does not run on a NotProton tool the row is for" }
            else if !keeps && playScript(want.appid) != nil { state = "waits for a catalog of fixes that keeps the game's play script" }
            else { state = "to switch on while Steam is closed" }
            return "\(key) (\(want.why)): \(state)"
        }
        return (lines.isEmpty ? ["rows by game: none"] : lines).joined(separator: "\n")
    }
}

/// The rows of MacGameFix's switched on in each game's Steam launch options, by name: what the
/// game runs with, for Games and the Report tab (the user, 2026-12-08: Games follows each game's
/// fixes and rows, and the games where an improvement was chosen, to review them). Read with the
/// catalog's steam-launch-options.pl ("vars"), which only reads.
enum LaunchRows {
    /// The rows NotProton switches on for every game by itself, which say nothing of a choice.
    static let everyGame: Set<String> = ["DualSense controllers", "Video codecs", "Audio at any output rate", "Engine fixes"]

    /// App id to the names of MacGameFix's rows that are on for it, in the order they stand.
    static func on(_ appids: [String]) -> [String: [String]] {
        let ids = appids.filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
        guard !ids.isEmpty else { return [:] }
        let (status, text) = NotProtonPlugins.command("/usr/bin/perl", [RowsByGame.writer.path, "vars"] + ids,
                                                      ["HOME": Paths.home.path])
        guard status == 0 else { return [:] }
        let labels = Dictionary(NotProtonPlugins.all.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })
        var out: [String: [String]] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let eq = parts[1].firstIndex(of: "=") else { continue }
            let key = String(parts[1][..<eq]), value = String(parts[1][parts[1].index(after: eq)...])
            // A row switched off is 0, but the fans row switched on is 0 as well.
            guard value != "0" || key.hasSuffix("MGF_FANS"), let name = name(key, value, labels) else { continue }
            if out[parts[0], default: []].contains(name) { continue }
            out[parts[0], default: []].append(name)
        }
        return out
    }

    /// A row's name, or nil for a variable that is no row of MacGameFix's.
    static func name(_ key: String, _ value: String, _ labels: [String: String]) -> String? {
        switch key {
        case FrameCapRow.id: return "Frame cap \(value)"
        case ProcessorsRow.id: return "Processors \(value)"
        case RayTracingRow.id: return "Ray tracing off"
        case DriverVersionRow.id: return "NVIDIA driver version"
        case EveryGameRows.id: return "Engine fixes"
        // The fans row: "Leave the fans to macOS" writes 0 (helper version 5), the old "Max fan
        // speed" 1. For a recomp the panel writes the row's env line, MGF_FANS=0.
        case "NOTPROTON_MGF_FANS": return value == "0" ? "Leave the fans to macOS" : "Max fan speed"
        case "MGF_FANS" where value == "0": return "Leave the fans to macOS"
        // The Pipeline cache plugin (2026-12-15): its label comes from the plugins catalog (labels,
        // below), which an app from before reads too; this names it where the catalog in use is
        // older than the plugin, and would call it "Game fix".
        case "NOTPROTON_MGF_PIPELINE_CACHE": return "Pipeline cache"
        default: break
        }
        if let label = labels[key] { return label }
        // The Game fix row, and the rows a game's own fix adds beside it (FH5's sign-in).
        if key.hasPrefix("NOTPROTON_MGF_") { return "Game fix" }
        return nil
    }
}
