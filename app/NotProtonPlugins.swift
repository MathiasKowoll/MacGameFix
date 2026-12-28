// The NotProton plugins MacGameFix carries: four of MacGameFix's fixes that NotProton's creator
// ported to NotProton's plugins (notproton-plugins/ORIGIN.md), kept in NotProton's plugins folder
// for every game, each off until it is switched on for one.
//
//   40-unreal-video.conf       Unreal Engine videos      patches winegstreamer.dll in memory
//   50-d3dmetal-freeze.conf    D3DMetal freeze fix       d3dmetal-freeze.dylib
//   55-d3dmetal-notifier.conf  D3DMetal video crash fix  d3dmetal-notifier.dylib
//   60-red-dead-online.conf    Red Dead Online           tcp-noopt.dylib, RDR2 and RDO only
//
// and eight of MacGameFix's own, kept the same way:
//
//   mgf-controls.conf          DualSense controllers     mgf-controls.dylib (fixes/controls)
//   mgf-shaders.conf           Shader cache              mgf-shaders.dylib (notproton-plugins/mgf-shaders.c)
//   mgf-pipeline-cache.conf    Pipeline cache            notproton-rosetta-pipeline-cache.dylib (fixes/pbz-pipeline-cache)
//   45-opus-vp9.conf           Video codecs              libgstopus.dylib, libgstvpx.dylib, libgstlibav.dylib
//   mgf-audio-rate.conf        Audio at any output rate  a runner variant: winecoreaudio.so with engine patch 0045
//   mgf-aac-loop.conf          Videos that repeat        patches winegstreamer.dll in memory
//   mgf-utawarerumono.conf     Utawarerumono             patches the i386 imm32.dll in memory, three games only
//   mgf-midnight-suns.conf     Marvel's Midnight Suns    mgf-linux-uname.dylib (notproton-plugins/mgf-linux-uname.c), that game only
//
// A CATALOG OF THEIR OWN. What each row says is data, fixes/notproton-plugins.json, and it
// travels with every file a row brings in the plugins catalog (CatalogKind.plugins: plugins.zip,
// plugins.json and plugins.json.sig in a release), apart from the game fixes' and the Wine
// modules'. A changed row, a rebuilt library or a new plugin reaches an installed app with no
// new MacGameFix. Each plugin has a version of its own, recorded when it is put in, and says
// which NotProton versions and CrossOver builds that build is made for (WorksWith): a build
// can stop fitting a later NotProton, and then it is not offered there.
//
// They carry NotProton's own file names, so a NotProton that installs the same plugins writes
// the same files rather than a second copy: NotProton refuses an id two files declare, and
// neither row would show. A row another file already declares is left alone, with its library.
//
// The libraries and the patches need NotProton's plugin host (plugin-host.dylib, in its support
// folder; NotProton has it from 1.3.0, released 2026-12-07): without it a library loads and does
// nothing, and NotProton skips every patch, so the row is not offered. That holds for the Unreal,
// Videos that repeat and Utawarerumono rows too, which bring patches alone (2026-12-14). They also need a NotProton
// that reads "patch", and the Utawarerumono row one that reads a patch's architecture: its one
// patch is for i386, and an older NotProton gets the x86_64 patches alone. Where a row cannot
// work, the one MacGameFix wrote is taken out; a file MacGameFix did not write is never touched.
//
// INSTALLED BY THE PLAYER, KEPT BY THE AGENT. Nothing goes into NotProton's folder until the
// player installs the plugins (Improvements, NotProton plugins; or --plugins-install), and an
// install wants Steam and NotProton's own app closed: Steam reads the folder each time a game's
// page opens, and NotProton's app lists it and deletes from it. What was installed is noted in
// MacGameFix's own folder (notproton-plugins.installed), and from then on the agent's pass and
// the window's scan keep those plugins current with Steam open or not, as before: a row that
// changed, a library a newer plugins catalog carries. A plugin whose row is gone from NotProton's
// folder was deleted there (NotProton's Plugins page moves the row and its library to the
// Trash): it leaves the note and is not put back until the player installs again. Until
// 2026-11-28 every pass wrote whatever was missing, so a plugin deleted in NotProton came back
// at the next one. A Mac with no note yet starts with the plugins it already has.
//
// "Engine fixes" is one more, kept the same way but written by the catalog's own script
// (fixes/notproton-every-game.sh), since every game's installer writes that row too. So are the
// game fixes laid down before their games (GameFixesAhead, fixes/notproton-game-fixes-ahead.sh).
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What has to be closed for an install: Steam, and NotProton's own app.
enum NotProtonHost {
    /// The names of those that are open. MGVF_STEAM_RUNNING and MGVF_NOTPROTON_RUNNING, 0 or 1,
    /// answer for a test, which must not see the Steam of the Mac it runs on.
    static func open() -> [String] {
        let env = ProcessInfo.processInfo.environment
        var names: [String]?
        func running(_ key: String, _ match: (String) -> Bool) -> Bool {
            if let forced = env[key], forced == "0" || forced == "1" { return forced == "1" }
            if names == nil {
                names = NotProtonPlugins.command("/bin/ps", ["-axo", "comm="], [:]).1
                    .split(separator: "\n").map(String.init)
            }
            return names!.contains(where: match)
        }
        // Steam's process is Steam.AppBundle/Steam/Contents/MacOS/steam_osx.
        let steam = running("MGVF_STEAM_RUNNING") { $0.hasSuffix("/steam_osx") || $0.contains("/Steam.app/Contents/MacOS/steam") }
        let notproton = running("MGVF_NOTPROTON_RUNNING") { $0.contains("/NotProton.app/Contents/MacOS/") }
        return (steam ? ["Steam"] : []) + (notproton ? ["NotProton"] : [])
    }
}

enum NotProtonPlugins {
    struct Plugin: Decodable {
        let name: String
        let file: String
        let id: String
        /// The plugin's own version, raised when its row or one of its files changes
        /// (tools/plugin-versions.py refuses a build where one changed and the version did not).
        let version: String
        /// What this version changed, in a line; empty for a first version.
        let changes: String
        let group: String
        let label: String
        let description: String
        /// The library beside the row, in NotProton's plugins folder; built by build-app.sh.
        let library: String?
        /// The fields past the oldest NotProton with plugins that the row needs.
        let fields: [String]
        let rest: [String]
        /// The games the row is for, "<app id> <sentence>" each (NotProtonRow.games): only where
        /// this repository names the game by its Steam app.
        var neededFor: [String] = []
        var improves: [String] = []
        var companion: Companion? = nil
        /// More runner variants, each for builds of its own: Audio at any output rate carries a
        /// winecoreaudio.so built for each CrossOver, and NotProton lays the one whose builds name
        /// the game's runner (compat_run.sh, np_variant_for_tool). A MacGameFix before 2.1.4 reads
        /// `companion` alone, so the first build's variant stays there.
        var companions: [Companion] = []
        /// Every variant the row can bring, `companion` first.
        var allCompanions: [Companion] { (companion.map { [$0] } ?? []) + companions }
        var codecs: Codecs? = nil
        /// What this build of the plugin is made for (WorksWith); nil where nothing is said.
        var worksWith: WorksWith? = nil

        private enum Keys: String, CodingKey {
            case name, file, id, version, changes, group, label, description, library, fields, rest, neededFor, improves, companion, companions, codecs, worksWith
        }
        // What a definition leaves out is empty: most rows have no games, no variant, no decoders.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            name = try c.decode(String.self, forKey: .name)
            file = try c.decode(String.self, forKey: .file)
            id = try c.decode(String.self, forKey: .id)
            version = try c.decode(String.self, forKey: .version)
            changes = try c.decodeIfPresent(String.self, forKey: .changes) ?? ""
            group = try c.decode(String.self, forKey: .group)
            label = try c.decode(String.self, forKey: .label)
            description = try c.decode(String.self, forKey: .description)
            library = try c.decodeIfPresent(String.self, forKey: .library)
            fields = try c.decodeIfPresent([String].self, forKey: .fields) ?? []
            rest = try c.decodeIfPresent([String].self, forKey: .rest) ?? []
            neededFor = try c.decodeIfPresent([String].self, forKey: .neededFor) ?? []
            improves = try c.decodeIfPresent([String].self, forKey: .improves) ?? []
            companion = try c.decodeIfPresent(Companion.self, forKey: .companion)
            companions = try c.decodeIfPresent([Companion].self, forKey: .companions) ?? []
            codecs = try c.decodeIfPresent(Codecs.self, forKey: .codecs)
            worksWith = try c.decodeIfPresent(WorksWith.self, forKey: .worksWith)
        }
    }

    /// Where a build of a plugin works: a library is compiled against one NotProton's plugin
    /// host and one CrossOver's Wine, so the same plugin can need a build for each (the user,
    /// 2026-12-08: mark each plugin with the NotProton and CrossOver versions it works on).
    ///
    /// `notproton` is a range a build is kept to, for a build that is not for every NotProton
    /// the plugins are for (notproton-versions.json's "oldest" and later, which is what a build
    /// without a range is for): it is not put into a NotProton before `from` or after `to`, and
    /// where the definitions have several builds of one plugin the app takes the newest whose
    /// range holds the NotProton in Steam. `to` is set only once a later NotProton is known to
    /// break the build. What such a build finds already in NotProton stays as it is.
    ///
    /// `crossover` says which CrossOver builds it is made for, in the window and the report; what
    /// keeps a row from a tool is still its own "tools" lines, and for the DualSense controllers
    /// the checks' table (ControlsChecks), which is also what the window says for them.
    struct WorksWith: Decodable {
        struct Range: Decodable {
            let from: String?
            let to: String?
        }
        let notproton: Range?
        let crossover: [String]?

        /// Why this build is not for NotProton `version`, or nil when it is. A NotProton that
        /// says no version is not refused, as with the minimum (NotProtonVersion.tooOld).
        func refuses(_ version: String?) -> String? {
            guard let range = notproton, let version, case let v = NotProtonVersion.numbers(version), !v.isEmpty else { return nil }
            let outside = (range.from.map { Catalog.versionLess(v, $0) } ?? false) || (range.to.map { Catalog.versionLess($0, v) } ?? false)
            return outside ? "made for NotProton \(WorksWith.span(range.from, range.to)), and this one is \(version)" : nil
        }

        static func span(_ from: String?, _ to: String?) -> String {
            switch (from, to) {
            case let (from?, to?): return from == to ? from : "\(from) to \(to)"
            case let (from?, nil): return "\(from) and later"
            case let (nil, to?): return "\(to) and earlier"
            default: return ""
            }
        }

        /// "NotProton 1.3.0 and later; CrossOver 26.3 and 27.0.0.41303": what the window says
        /// under a plugin's name. `oldest` is the first NotProton the plugins are for, for a
        /// build with no range of its own; `checked` stands in for `crossover` where a table
        /// says more (the controls' checks).
        static func words(_ works: WorksWith?, oldest: String?, checked: String? = nil) -> String {
            var parts: [String] = []
            let span = span(works?.notproton?.from ?? oldest, works?.notproton?.to)
            if !span.isEmpty { parts.append("NotProton \(span)") }
            if let checked, !checked.isEmpty {
                parts.append("CrossOver \(checked)")
            } else if let crossover = works?.crossover, !crossover.isEmpty {
                parts.append("CrossOver " + ListFormatter.localizedString(byJoining: crossover))
            }
            return parts.joined(separator: "; ")
        }
    }

    /// GStreamer plugins a row brings: decoders CrossOver does not ship, built by
    /// fixes/build-gst-codecs.sh and carried in the catalog under these names. They land in one
    /// folder of NotProton's plugins folder that every such row shares, and the row's `env`
    /// points GStreamer at it (GST_PLUGIN_PATH). Nothing is injected, so the row needs no plugin
    /// host. One folder for all of them because a game with two such rows on gets one
    /// GST_PLUGIN_PATH, and it has to hold both rows' files. Adding a decoder is a line in
    /// build-gst-codecs.sh and a file name here: fixes/gst-codecs/README.md says how.
    struct Codecs: Decodable {
        static let folder = "mgf-gstreamer"
        static let env = "env = GST_PLUGIN_PATH=~/Library/Application Support/notproton/plugins/\(folder)"
        /// The decoders' licences and sources, put beside them: libopus's and libvpx's ask for
        /// their notices to go with the binaries.
        static let notices = "gst-codecs-LICENCES.md"
        let files: [String]
        func lands(_ file: String) -> URL {
            NotProtonRow.folder.appendingPathComponent(Codecs.folder).appendingPathComponent(file)
        }
    }

    /// A runner variant a plugin's row brings: a file of MacGameFix's laid over a copy of the
    /// runner, for a game with the row on. NotProton builds that copy itself and leaves its
    /// runner as it was; on a tool the variant has nothing for, the row runs without it.
    struct Companion: Decodable {
        /// The variant's id, and its file in NotProton's variants folder (<id>.conf).
        let variant: String
        let variantLabel: String
        /// What the variant replaces, the name NotProton groups variants by.
        let slot: String
        var builds: [String]
        /// The carried file, the folder of MacGameFix's it is laid from, and where in it.
        let program: String
        let folder: String
        let lands: String
        /// More files laid from the same folder, each from the catalog to its place in it: the
        /// Audio at any output rate variant's winecoreaudio.so for the FEX side, beside the one
        /// for Rosetta's side. An app before 2.1.1 reads the first file alone.
        let also: [File]?

        struct File: Decodable {
            let program: String
            let lands: String
        }
        /// Every file the variant lays, the first one first.
        var files: [File] { [File(program: program, lands: lands)] + (also ?? []) }
    }

    /// Every row MacGameFix writes names it: in its group, or in its label where there is none.
    static let mark = "MacGameFix"
    static var host: URL { Engine.notproton.appendingPathComponent("plugin-host.dylib") }
    /// Where a plugin's file comes from: the plugins catalog in use, which the rows' definitions,
    /// their libraries, the decoders and the controls' checks are part of, so a newer one brings
    /// them with no new app and without the game fixes' catalog (CatalogKind.plugins). The app's
    /// own copy is the catalog in use until a newer one is taken. Until 2026-12-08 the libraries
    /// came from the fixes catalog and the rows' text was compiled into the app; until 2026-11-28
    /// the libraries were built into the bundle alone.
    static func carried(_ library: String) -> URL? {
        let fm = FileManager.default
        let inUse = Catalog.active(.plugins).dir.appendingPathComponent(library)
        if fm.fileExists(atPath: inUse.path) { return inUse }
        guard let own = Bundle.main.resourceURL?.appendingPathComponent(library), fm.fileExists(atPath: own.path) else { return nil }
        return own
    }

    /// The descriptions say what a row is for and no more; how each one works:
    /// - Unreal video: CrossOver's winegstreamer hides the NV12 output Unreal's player
    ///   (Electra) asks for, and the patches offer it. x86_64 games, CrossOver 26.3 and
    ///   Preview 41303. Town to City crashes on a menu video with real NV12.
    ///   On Preview 41303's FEX tool the game's winegstreamer.dll is the arm64 one, where the
    ///   x86_64 bytes are not found, so the row carries the same two changes for arm64, from
    ///   NotProton's creator. Read against that runner's file on 2026-12-06: each pattern is
    ///   found once; the first makes the NV12 compare behind the "Darwin" check never match
    ///   (x86_64 jumps past it instead, to the same place), the second passes 0 where 1 was
    ///   in the same two attribute calls, with the same two GUIDs. Not played on FEX here yet.
    ///   A NotProton that does not read an architecture on a patch gets the x86_64 ones alone,
    ///   untagged (`untagged`).
    /// - D3DMetal freeze: answers a D3D12 video memory question about a GPU node other than
    ///   the first with an error, where D3DMetal froze. Acts on D3DMetal 3.0 and 4.0b2; on
    ///   Preview 41303's 4.0b3 it loads and does nothing.
    /// - D3DMetal video crash: gives D3D12 devices the ID3DDestructionNotifier interface older
    ///   D3DMetal lacked; 4.0b3 has it.
    /// - Red Dead Online: sets TCP_NOOPT on the game's sockets before they connect, from
    ///   NotProton's creator's fix. Played online with the row on 2026-11-26. The one row here
    ///   that names its games to NotProton (improves): the other three are for games this
    ///   repository names by title only, or names none, and the pad's row is the player's choice.
    /// - DualSense controllers: mgf-controls.dylib takes the IOKit calls of CodeWeavers'
    ///   winebus.so and the CoreAudio calls of their winecoreaudio.so, and does what engine
    ///   patches 0004-0016 and 0030 do inside ours: the Bluetooth pad as a wired one, haptics,
    ///   XInput, trigger effects, DualShock 4 mode, by the game's settings in Game Feel. For a
    ///   runner that keeps CodeWeavers' two files; where they are MacGameFix's own it leaves
    ///   them alone. Played on NotProton 41303 (Rosetta), 2026-11-26: Marvel's Spider-Man 2
    ///   over Bluetooth and on a cable, Crysis 3 Remastered (XInput, triggers) and Crash
    ///   Bandicoot 4 (DualShock 4 mode).
    ///   On Preview 41303's FEX tool NotProton loads a plugin's library into x64 programs only,
    ///   and the pad's drivers run in winedevice.exe, which is arm64 there. So the row also
    ///   brings mgf-winedevice-fex.exe as a variant of the runner (fixes/controls/fex/winedevice.c):
    ///   Wine's winedevice.exe that first asks for NotProton's plugin loader. NotProton applies it
    ///   on the FEX tool and runs the row without it on the others. Played that way, with NotProton's files as they are,
    ///   2026-12-01: Crysis 3 Remastered over Bluetooth, control and vibration.
    /// - Video codecs (once "Opus and VP8/VP9 videos"): CrossOver's GStreamer has no Opus and
    ///   no VP8 decoder (VP9 it decodes itself, with VideoToolbox), so winegstreamer finds none
    ///   for a video that uses them. The row brings GStreamer's own two plugins (libgstopus, libgstvpx, built from
    ///   GStreamer 1.28.4's sources with libopus and libvpx inside, fixes/build-gst-codecs.sh)
    ///   and points GStreamer at their folder. The row and the two games it names are NotProton's
    ///   creator's (his file 45-opus-vp9.conf, 2026-12-05), made with his own build of the two
    ///   plugins. Ours decode VP8, VP9, 10-bit VP9 and Opus in the Preview 41303 runner's
    ///   GStreamer, both architectures (fixes/gst-codecs/check.sh, 2026-12-06); no game was
    ///   played with them here. For the Preview tools only: CrossOver 26.3's GStreamer is 1.24.4,
    ///   which does not load a 1.28 plugin and has no WebM reader either. His row was for his
    ///   two games alone (apps); ours is in every game's options, off until the player turns
    ///   it on, and names the two as the games it is known to help (improves): which other
    ///   game's videos want these decoders nobody can list.
    ///   Since 2026-12-07 it also brings libgstlibav: GStreamer's FFmpeg plugin with an LGPL
    ///   FFmpeg 8.1.4 inside that has only the Windows Media decoders (VC-1, WMV 7/8/9, WMA
    ///   1/2/Pro/Lossless/Voice), which CrossOver's GStreamer has none of. It decodes WMV 7, 8
    ///   and 9 with WMA 1 and 2 in the Preview 41303 runner's GStreamer, both architectures,
    ///   among them two of NINJA GAIDEN 3's own videos (check.sh). The games with Windows Media
    ///   videos have MacGameFix's own reader (mgvf-asf-reader.dll) today; each one is named
    ///   here once it is played with this row and without that reader. The row keeps its id
    ///   and file, so a game that had it on keeps it on.
    ///   Its label is "Video codecs" and its sentence lists the codecs it brings (2026-12-07).
    ///   MacGameFix switches it on for every Steam game on a tool it is for (RowsByGame), the
    ///   user's decision of 2026-12-07: a game whose videos want one of these decoders then
    ///   plays them without being named first. The fixes that carry MacGameFix's own reader
    ///   leave it out where this row is on (game-fix-row.sh, gfr_codecs_drop).
    /// - Videos that repeat (2026-12-28, issues 358 and 446): Wine's AAC decoder ignores
    ///   MFT_MESSAGE_COMMAND_FLUSH, which Unreal's player sends each time a video starts over, so
    ///   sound left from one turn comes out in a later one and the player stops the video. The
    ///   patch sends FLUSH to the code that makes a new decoder (try_create_wg_transform), one
    ///   place for x86_64 and one for arm64. Read against Preview 41428's and 41531's files; a
    ///   program that repeats a clip had 3 of 4 turns wrong without it and 20 of 20 right with
    ///   it, on the Rosetta and FEX tools of both. Played by the reporter of issue 446 on
    ///   41428's FEX tool, with Unreal Engine videos on: the loops went on past ten turns. Not
    ///   played here, nor on the Rosetta tools or 41531. It names the tools it was checked on.
    /// - Audio at any output rate (2026-12-15, issue 359): CodeWeavers' winecoreaudio.so from
    ///   CrossOver Preview 20261006 on writes the device's buffer frame size counted at the
    ///   stream's rate, so at an output that does not run at 48 kHz each new stream lengthens
    ///   the device's period, and two streams of one game end up with different periods: Horizon
    ///   Forbidden West and Days Gone crackle (engine patch 0045, engine/README.md). NotProton's
    ///   41428 runner keeps CodeWeavers' file (engine-modules.sh, LEAVE), and the Wine modules'
    ///   own winecoreaudio.so also carries the controls' patches, which must reach a game only
    ///   with the DualSense controllers row. So the row brings a runner variant of its own: a
    ///   winecoreaudio.so with 0045 alone on CodeWeavers' sources, for each side
    ///   (VARIANT=audio-rate engine/build.sh: mgf-winecoreaudio-41428-x86_64.so and
    ///   -aarch64.so), laid over lib/wine of the 41428 runners alone (its "build" lines; the
    ///   26.3 runner and older Previews are never touched). One variant holds both files:
    ///   NotProton lays each where the runner has its folder, in a copy of the runner for each
    ///   set of variants a game has on: on the FEX tool one with the controls' winedevice.exe
    ///   (mgf-controls-fex) as well, on the Rosetta tool another with this one alone. A copy is
    ///   made once, so what FH5's and FH6's prefix way put into the runner later goes into each
    ///   copy too (fixes/np-runner-copies.sh). The file exports and imports what CodeWeavers'
    ///   does, binds each CoreAudio call the controls library takes once, and has no
    ///   "/tmp/macgamefix-", so with both rows on the controls still take its calls
    ///   (engine/tests/audio-rate-variant). The row brings nothing else, so it needs no
    ///   plugin host. From 2026-12-24 a second variant (companions) carries the same files built
    ///   for 41531 (mgf-winecoreaudio-41531-*.so), for the 41531 runners alone; NotProton lays the
    ///   one whose builds name the game's runner. MacGameFix switches it on for every Steam game on a 41428 or 41531 tool
    ///   (RowsByGame.everyGame), the user's decision of 2026-12-15. Not played with yet.
    /// - Shaders kept whole: ShaderCache.swift's work, done by the game as it starts (mgf-shaders.c):
    ///   the first process of a start clones the latest full Metal cache file over the others while
    ///   none is held, so the game gets them all whatever file it takes. The agent still does it
    ///   after a game closes, for every game; the row is for a game that should not wait for that,
    ///   or a Mac without the agent. It names Ori and Phantom Blade Zero to NotProton (improves),
    ///   whose starts are the ones the split cache costs most.
    /// - Pipeline cache (2026-12-15): keeps the GPU code of the classic pipelines D3DMetal compiles
    ///   past Metal's own cache, a file of about 1.1 GB (fixes/pbz-pipeline-cache/ORIGIN.md), on
    ///   the Rosetta tools of NotProton's 41303 and 41428 runners. Until then Phantom Blade Zero's
    ///   installer wrote a row of its own for the library; now this plugin is the only row for it,
    ///   which the catalog's table switches on for Phantom Blade Zero, EA SPORTS FC 27 and Forza
    ///   Horizon 6 (notproton-rows.json), and any other game can be switched on by the player. Those
    ///   three games' fixes ask for it (wantedFile), so it comes with them. It names only Phantom
    ///   Blade Zero to NotProton, whose start without it was measured. A plugin file of another id
    ///   that loads the library keeps it out (libraryTaken).
    /// - Utawarerumono (2026-12-14, Cuteshy, issue 363): Mask of Deception (1149550), Mask of
    ///   Truth (1151440) and Prelude to the Fallen (1151450) are 32-bit games whose WinMain sends
    ///   WM_IME_CONTROL with IMC_GETSTATUSWINDOWPOS to the default IME window and stops with its
    ///   own "SendMessage() error." unless the answer is 0. Since CrossOver 25 Wine's builtin IME
    ///   answers 1 to every WM_IME_CONTROL (ime_ui_window_proc, dlls/imm32/ime.c:464-467 in the
    ///   41428 sources: a FIXME and return 1); __wine_ime_wnd_proc only passes that answer on.
    ///   The patch is the reporter's: in the i386 imm32.dll, cmp ebx,0x283 / jne / mov ebx,1,
    ///   whose mov becomes xor ebx,ebx and three nops (RVA 0x3caa), so the function returns 0
    ///   for WM_IME_CONTROL whether the FIXME channel is on or off. Read against the files on
    ///   2026-12-14: Preview 41428's and 41303's imm32.dll (same .text) each have it once, in an
    ///   executable section, with no relocation inside it. All three games were started with
    ///   it on the reporter's runner for CrossOver Preview 41428: each closed with status 0,
    ///   where without it each showed the error. Not run here, where the games are not installed.
    ///   It returns 0 for every WM_IME_CONTROL, not only IMC_GETSTATUSWINDOWPOS. Windows answers
    ///   that one with the status window's position. In Wine that is 0,0 until something sets it
    ///   (ptStatusWndPos, written only by ImmSetStatusWindowPos), so 0 is the faithful answer.
    ///   For the other subcommands 0 means success without the work done, and a GET that fills
    ///   a buffer would leave it unfilled. That is accepted for these three games only: the row
    ///   names them (apps), the call at start is the one they stop on, and all three closed with
    ///   status 0 with it. Whether they send another subcommand later is not known. The
    ///   faithful fix is in Wine: an answer for that subcommand from the input context.
    ///   The reporter's second form, for CrossOver 26.3's imm32.dll, is left out: 26.3 is no
    ///   longer supported, and the reporter's runs were on 41428.
    /// The definitions are data, fixes/notproton-plugins.json, carried in the plugins catalog: a
    /// row's text, its files and its own version. They were this array, compiled in, until
    /// 2026-12-08, so a changed row or a new plugin needed a new MacGameFix (the user,
    /// 2026-12-08: the plugins are to be updated as the catalog is, and versioned one by one).
    /// What the app does with a row by its id (the controls' tools, the variant, what makes a
    /// row unworkable) is still code here.
    struct Definitions: Decodable {
        let schema: Int
        let plugins: [Plugin]
    }
    /// The newest definitions' layout this app reads.
    static let schema = 1
    static let definitions = "notproton-plugins.json"

    static func read(in dir: URL) -> [Plugin]? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(definitions)),
              let table = try? JSONDecoder().decode(Definitions.self, from: data), table.schema <= schema else { return nil }
        return table.plugins
    }

    private static let reading = NSLock()
    private static var kept: (key: String, plugins: [Plugin])?

    /// The plugins of the catalog in use; the app's own where that one's cannot be read, and
    /// none where neither can. Read once for each catalog and each NotProton.
    static var all: [Plugin] {
        let active = Catalog.active(.plugins)
        let notproton = NotProtonVersion.installed()
        let key = "\(active.dir.path)#\(active.manifest?.version ?? 0)#\(notproton ?? "")"
        return reading.withLock {
            if let kept, kept.key == key { return kept.plugins }
            let dirs = [active.dir] + (Bundle.main.resourceURL.map { [$0] } ?? [])
            let plugins = chosen(dirs.lazy.compactMap { NotProtonPlugins.read(in: $0) }.first ?? [], for: notproton)
            kept = (key, plugins)
            return plugins
        }
    }

    /// One build of each plugin, in the definitions' order: where they have several builds of
    /// one id, the newest that is for this NotProton (WorksWith), and the newest of all where
    /// none is, which then reads as not offered and says for which NotProton it is made.
    static func chosen(_ builds: [Plugin], for notproton: String?) -> [Plugin] {
        var order: [String] = [], best: [String: Plugin] = [:]
        for p in builds {
            guard let now = best[p.id] else { order.append(p.id); best[p.id] = p; continue }
            let fits = p.worksWith?.refuses(notproton) == nil, nowFits = now.worksWith?.refuses(notproton) == nil
            if fits != nowFits ? fits : Catalog.versionLess(now.version, p.version) { best[p.id] = p }
        }
        return order.compactMap { best[$0] }
    }

    /// A row's lines for a NotProton that does not read a patch's architecture: the x86_64
    /// patches without their tag, as they were written before the tag existed, and no others.
    static func untagged(_ rest: [String]) -> [String] {
        rest.compactMap { line in
            guard line.hasPrefix("patch = "), let colon = line.firstIndex(of: ":"),
                  let slash = line[..<colon].firstIndex(of: "/") else { return line }
            return line[slash..<colon] == "/x86_64" ? String(line[..<slash] + line[colon...]) : nil
        }
    }

    /// `alone` leaves the plugin's variant out: a package's row, which has no variant with it.
    static func text(_ p: Plugin, grouped: Bool, alone: Bool = false) -> String {
        var lines = ["[\(p.id)]", NotProtonRow.label(p.label, grouped: grouped)]
        if grouped { lines.append("group = \(p.group)") }
        lines.append("description = \(p.description)")
        lines += NotProtonRow.games(neededFor: p.neededFor, improves: p.improves)
        let rest = rest(p)
        lines += NotProtonRow.readsPatchArchitectures() ? rest : untagged(rest)
        if let library = p.library {
            lines.append("requires = Library/Application Support/notproton/plugins/\(library)")
        }
        for file in p.codecs?.files ?? [] {
            lines.append("requires = Library/Application Support/notproton/plugins/\(Codecs.folder)/\(file)")
        }
        if !alone { lines += companions(p).map { "variants = \($0.variant)" } }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A plugin's lines past its description. The DualSense controllers row takes its "tools" lines
    /// from the controls' checks (ControlsChecks): the NotProton tools of this Mac whose CrossOver
    /// build and side passed them. A catalog without the checks' table keeps the row's own lines.
    static func rest(_ p: Plugin) -> [String] {
        guard p.id == ControlsRow.id, let tools = ControlsChecks.tools() else { return p.rest }
        let others = p.rest.filter { !$0.hasPrefix("tools = ") }
        // A row with no tools line is for every tool; with nothing checked it is for none.
        return others + (tools.isEmpty ? ["tools = \(ControlsChecks.noTool)"] : tools.map { "tools = \($0)" })
    }

    /// A plugin's variant, where it can be offered: the NotProton in Steam reads variants, runs
    /// the row without them on a tool they have nothing for, and this MacGameFix carries the
    /// variant's file. A NotProton that skips the row there gets the row without its variant.
    static func companion(_ p: Plugin) -> Companion? {
        guard var c = p.companion, NotProtonRow.knows("variants"), NotProtonRow.runsRowWithoutVariant(),
              c.files.allSatisfy({ carried($0.program) != nil }) else { return nil }
        // The FEX variant of the controls: for the builds whose FEX side passed their checks.
        if p.id == ControlsRow.id, let builds = ControlsChecks.builds(.fex) {
            guard !builds.isEmpty else { return nil }
            c.builds = builds
        }
        return c
    }

    /// Every variant of a plugin that can be offered, as companion(_:) has it for the first; one
    /// whose file this MacGameFix does not carry is left out, the others still go.
    static func companions(_ p: Plugin) -> [Companion] {
        guard NotProtonRow.knows("variants"), NotProtonRow.runsRowWithoutVariant() else { return [] }
        return (companion(p).map { [$0] } ?? []) + p.companions.filter { c in c.files.allSatisfy { carried($0.program) != nil } }
    }

    static var variants: URL { Engine.notproton.appendingPathComponent("variants") }
    static func variantFile(_ c: Companion) -> URL { variants.appendingPathComponent("\(c.variant).conf") }
    static func variantFolder(_ c: Companion) -> URL { Paths.support.appendingPathComponent(c.folder) }

    /// The variant as NotProton reads it: the folder laid over lib/wine of the builds it names
    /// (a variant that replaces a file of Wine's has to name its builds).
    static func variantText(_ c: Companion) -> String {
        (["# MacGameFix writes this file with its \(c.variantLabel) row and removes it with it; edits do not last.",
          "[\(c.variant)]", "label = \(c.variantLabel) (\(mark))", "variant = \(c.slot)",
          "src = \(variantFolder(c).path)", "dst = lib/wine"] + c.builds.map { "build = \($0)" })
            .joined(separator: "\n") + "\n"
    }

    /// Whether the variant's file and its descriptor are the ones this MacGameFix carries.
    static func variantInPlace(_ c: Companion) -> Bool {
        let fm = FileManager.default
        return c.files.allSatisfy { file in
            guard let source = carried(file.program), let carried = fm.contents(atPath: source.path) else { return false }
            return fm.contents(atPath: variantFolder(c).appendingPathComponent(file.lands).path) == carried
        } && (try? String(contentsOf: variantFile(c), encoding: .utf8)) == variantText(c)
    }

    /// The variant's file and descriptor put in place; what was done, or why not.
    static func keepVariant(_ c: Companion, name: String) -> [String] {
        let sources = c.files.compactMap { file in carried(file.program).map { (file, $0) } }
        guard sources.count == c.files.count else { return [] }
        var said: [String] = [], placed = 0
        for (file, source) in sources {
            switch place(source, as: variantFolder(c).appendingPathComponent(file.lands)) {
            case .some(.success): placed += 1
            case .some(.failure(let error)): return ["\(name) variant: \(error.localizedDescription)"]
            case .none: break
            }
        }
        if placed > 0 { said.append("\(name) variant: \(placed == 1 ? "its file" : "its files") put in place") }
        let text = variantText(c)
        if (try? String(contentsOf: variantFile(c), encoding: .utf8)) != text {
            do {
                try FileManager.default.createDirectory(at: variants, withIntermediateDirectories: true)
                try text.write(to: variantFile(c), atomically: true, encoding: .utf8)
                said.append("\(name) variant: written")
            } catch {
                said.append("\(name) variant: \(error.localizedDescription)")
            }
        }
        return said
    }

    /// The variant taken out: its descriptor where MacGameFix wrote it, and its file. A runner
    /// NotProton built with it stays until NotProton clears it; nothing asks for it any more.
    static func removeVariant(_ c: Companion, name: String) -> [String] {
        let fm = FileManager.default
        var said: [String] = []
        if let text = try? String(contentsOf: variantFile(c), encoding: .utf8), text.contains(mark) {
            try? fm.removeItem(at: variantFile(c))
            said.append("\(name) variant: removed")
        }
        try? fm.removeItem(at: variantFolder(c))
        return said
    }

    /// Why a plugin cannot work with the NotProton on this Mac, or nil when it can.
    static func unworkable(_ p: Plugin) -> String? {
        if let why = p.worksWith?.refuses(NotProtonVersion.installed()) { return why }
        if let field = (p.fields + (p.library == nil ? [] : ["inject"])).first(where: { !NotProtonRow.knows($0) }) {
            return "the NotProton in Steam does not read \(field)"
        }
        // A patch is the plugin host's work as much as a library is: NotProton 1.3.1 skips every
        // patch where plugin-host.dylib is missing ("plugin patches and Windows DLLs are skipped",
        // compat_run.sh), so a row of patches alone would show, be on and do nothing (2026-12-14).
        let patches = p.rest.contains { $0.hasPrefix("patch = ") }
        // A NotProton that reads no patch's architecture gets the x86_64 patches alone (untagged);
        // a row whose patches are all for another architecture would have none left.
        if patches && !NotProtonRow.readsPatchArchitectures() && !untagged(p.rest).contains(where: { $0.hasPrefix("patch = ") }) {
            return "the NotProton in Steam does not read a patch's architecture"
        }
        if (p.library != nil || patches) && !FileManager.default.fileExists(atPath: host.path) {
            return "NotProton's plugin host is not installed"
        }
        // A row whose runner variant is all it brings (Audio at any output rate) does nothing
        // without it, so it is not offered where the variant cannot be.
        if variantOnly(p), companions(p).isEmpty {
            if let missing = p.allCompanions.flatMap(\.files).first(where: { carried($0.program) == nil }) {
                return "this build of MacGameFix carries no \(missing.program)"
            }
            return "the NotProton in Steam cannot lay its runner variant"
        }
        return nil
    }

    /// Whether a row's runner variant is all it brings: no library, no decoders, no patch and no
    /// environment line (Audio at any output rate).
    static func variantOnly(_ p: Plugin) -> Bool {
        !p.allCompanions.isEmpty && p.library == nil && p.codecs == nil
            && !p.rest.contains { $0.hasPrefix("patch = ") || $0.hasPrefix("env = ") }
    }

    /// How a plugin stands on this Mac, for the window; nothing is written.
    enum State: Sendable, Equatable {
        case inPlace
        /// Installed, and not the one this MacGameFix carries: the next pass puts it in place.
        case behind
        /// Never installed, or deleted in NotProton: only an install puts it in.
        case notInstalled
        case unworkable(String)
        case foreign
    }

    /// The plugins the player installed, by id, each with whether its row is out for now because
    /// it could not work (the pass that finds it can again puts it back).
    struct Installed {
        var waiting: [String: Bool] = [:]
        /// The version of each plugin as it was last put in place; none for one that waits, and
        /// none on a Mac whose note is from before the plugins had versions.
        var versions: [String: String] = [:]
        static var file: URL { Paths.support.appendingPathComponent("notproton-plugins.installed") }

        /// nil when nothing was ever noted on this Mac.
        static func load() -> Installed? {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            var list = Installed()
            for line in text.split(separator: "\n") {
                let words = line.split(separator: " ")
                guard let id = words.first else { continue }
                // "<id>", "<id> waiting" or "<id> <version>": an app from before the versions reads
                // the last as installed and not waiting, which it is.
                let second = words.dropFirst().first.map(String.init)
                list.waiting[String(id)] = second == "waiting"
                if let second, second != "waiting" { list.versions[String(id)] = second }
            }
            return list
        }

        /// A Mac from before the note: the plugins whose rows MacGameFix wrote are the installed ones.
        static func found() -> Installed {
            var list = Installed()
            for p in all where NotProtonPlugins.mine(p) { list.waiting[p.id] = false }
            return list
        }

        func save() {
            let text = waiting.keys.sorted().map { id in
                waiting[id] == true ? "\(id) waiting" : versions[id].map { "\(id) \($0)" } ?? id
            }.joined(separator: "\n")
            try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
            try? (text + "\n").write(to: Installed.file, atomically: true, encoding: .utf8)
        }
    }

    /// Whether the row in NotProton's folder is one MacGameFix wrote: its id, and the mark.
    static func mine(_ p: Plugin) -> Bool {
        guard let row = try? String(contentsOf: NotProtonRow.folder.appendingPathComponent(p.file), encoding: .utf8)
        else { return false }
        // A package's .conf starts with a line that says what it is (PluginPackages.stamp); the
        // row is under it, and is as much MacGameFix's as one the app wrote.
        let body = row.split(separator: "\n", omittingEmptySubsequences: false).drop { $0.hasPrefix("#") }.joined(separator: "\n")
        return body.hasPrefix("[\(p.id)]\n") && row.contains(mark)
    }

    static func state(_ p: Plugin) -> State { state(p, Installed.load() ?? Installed.found()) }

    /// Another plugin file in NotProton's folder that loads this plugin's library under a row of
    /// another id: NotProton would show both rows, two switches for one library. So the plugin is
    /// taken as that file's, as for a file with its id, and is left out until the file goes
    /// (2026-12-15, for Pipeline cache: the row someone wrote by hand for its library,
    /// NOTPROTON_ROSETTA_PIPELINE_CACHE, and Phantom Blade Zero's own descriptor from before then,
    /// which that game's install takes out). nil where there is none.
    static func libraryTaken(_ p: Plugin) -> String? {
        guard let library = p.library else { return nil }
        let folder = NotProtonRow.folder
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        for name in names where name.hasSuffix(".conf") && name != p.file {
            guard let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) else { continue }
            let loads = text.split(separator: "\n").contains { line in
                let words = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard words.count == 2, words[0] == "requires" else { return false }
                return words[1] == library || words[1].hasSuffix("/" + library)
            }
            if loads { return name }
        }
        return nil
    }

    static func state(_ p: Plugin, _ list: Installed) -> State {
        if let why = unworkable(p) { return .unworkable(why) }
        if NotProtonRow.headers(besides: p.file).contains("[\(p.id)]") || libraryTaken(p) != nil { return .foreign }
        let fm = FileManager.default
        let row = try? String(contentsOf: NotProtonRow.folder.appendingPathComponent(p.file), encoding: .utf8)
        guard let waiting = list.waiting[p.id], row != nil || waiting else { return .notInstalled }
        guard row == text(p, grouped: NotProtonRow.knowsGroups()) else { return .behind }
        if let library = p.library {
            guard let source = carried(library),
                  let carried = fm.contents(atPath: source.path),
                  fm.contents(atPath: NotProtonRow.folder.appendingPathComponent(library).path) == carried
            else { return .behind }
        }
        for file in p.codecs?.files ?? [] {
            guard let source = carried(file), let carried = fm.contents(atPath: source.path),
                  fm.contents(atPath: p.codecs!.lands(file).path) == carried
            else { return .behind }
        }
        if companions(p).contains(where: { !variantInPlace($0) }) { return .behind }
        return .inPlace
    }

    /// Each plugin's id, label and state; nil when there is no NotProton in Steam.
    /// What the section's one button does, and the notice's above the tabs. Install All while a
    /// plugin is not installed, which also brings the installed ones up to date; Update All when
    /// the installed ones alone are behind; none when all is as it should be. Its words were
    /// "Put in Place" at the foot of the list, which did not say an update (the user, 2026-12-08).
    enum Step: String { case install = "Install All", update = "Update All", nothing = "none" }

    static func step(_ states: [State]) -> Step {
        if states.contains(.notInstalled) { return .install }
        return states.contains(.behind) ? .update : .nothing
    }

    /// Nothing of MacGameFix's is in NotProton yet and something can be: the notice above the tabs.
    static func noneYet(_ states: [State]) -> Bool {
        states.contains(.notInstalled) && !states.contains { $0 == .inPlace || $0 == .behind }
    }

    /// The line beside the button: how the plugins stand, and what an install wants first.
    static func standing(_ states: [State]) -> String {
        let missing = states.filter { $0 == .notInstalled }.count
        let behind = states.filter { $0 == .behind }.count
        if noneYet(states) { return "Not installed yet. Quit Steam and NotProton first." }
        if missing > 0 { return "\(missing) not installed. Quit Steam and NotProton first." }
        if behind > 0 { return behind == 1 ? "1 has an update." : "\(behind) have an update." }
        if !states.contains(.inPlace) { return "None can be installed here." }
        // Some are not offered on this NotProton, or another plugin file has them: not "all".
        return states.allSatisfy { $0 == .inPlace } ? "All installed and up to date." : "The installed ones are up to date."
    }

    static func states() -> [(id: String, label: String, state: State)]? {
        guard FileManager.default.fileExists(atPath: Engine.notproton.path) else { return nil }
        let list = Installed.load() ?? Installed.found()
        return all.map { ($0.id, $0.label, state($0, list)) } + [(EveryGameRows.id, EveryGameRows.label, EveryGameRows.state()),
                                                                 (GameFixesAhead.id, GameFixesAhead.label, GameFixesAhead.state())]
    }

    /// Each plugin's own version: the one this catalog carries, the one last put in place where
    /// the note has it, and what the carried one changed. Engine fixes has none of its own: its
    /// row and library are the fixes catalog's, which every game's installer writes too.
    static func versions() -> [String: (carried: String, installed: String?, changes: String, works: String, present: Bool)] {
        let list = Installed.load() ?? Installed.found()
        let oldest = NotProtonVersion.table()?.oldest
        return Dictionary(uniqueKeysWithValues: all.map { p in
            // The controls say where their checks passed, which is more than a list of builds.
            let works = WorksWith.words(p.worksWith, oldest: oldest, checked: p.id == ControlsRow.id ? ControlsChecks.summary() : nil)
            // `present`: its row is in NotProton's folder and is ours, whatever its state reads.
            return (p.id, (p.version, list.versions[p.id], p.changes, works, mine(p)))
        })
    }

    /// What the window says beside a plugin's state: its version, or from which to which an
    /// update goes. Nothing for a plugin without a version of its own.
    static func versionWords(_ id: String, _ state: State, in versions: [String: (carried: String, installed: String?, changes: String, works: String, present: Bool)]) -> String {
        guard let v = versions[id] else { return "" }
        switch state {
        case .behind:
            if let installed = v.installed, installed != v.carried { return "\(installed) → \(v.carried)" }
            return v.carried
        case .inPlace, .notInstalled: return v.carried
        // One that cannot work here and is in NotProton all the same: the version that is there.
        case .unworkable: return v.present ? v.installed ?? "" : ""
        case .foreign: return ""
        }
    }

    /// The rows in NotProton's folder, everyone's, of the most it reads (NotProtonRow.maxRows).
    static func rows() -> Int { NotProtonRow.headers(besides: "").count }

    /// One line per plugin, for --plugins-report and the tests.
    static func report() -> String {
        guard let states = states() else { return "plugins: no NotProton" }
        // How the installed NotProton stands to the first one the plugins are for, first.
        return (NotProtonVersion.line().map { $0.text + "\n" } ?? "") + states.map { _, label, state in
            switch state {
            case .inPlace: return "\(label): in place"
            case .behind: return "\(label): update available"
            case .notInstalled: return "\(label): not installed"
            case .unworkable(let why): return "\(label): not offered, \(why)"
            case .foreign: return "\(label): another plugin file has it"
            }
        }.joined(separator: "\n")
            + "\n" + versionLines(states)
            + "\nbutton: \(step(states.map(\.state)).rawValue), \(standing(states.map(\.state)))"
            + "\nrows: \(rows()) of \(NotProtonRow.maxRows)"
    }

    /// One line per plugin with a version of its own, for --plugins-report: the catalog the
    /// plugins come from, then "version | <label> | <what the window says>".
    static func versionLines(_ states: [(id: String, label: String, state: State)]) -> String {
        let versions = versions()
        return (["plugins catalog: \(Catalog.active(.plugins).manifest?.version ?? 0)"]
            + states.compactMap { id, label, state in
                let words = versionWords(id, state, in: versions)
                return words.isEmpty ? nil : "version | \(label) | \(words)"
            }
            + states.compactMap { id, label, _ in
                guard let works = versions[id]?.works, !works.isEmpty else { return nil }
                return "works with | \(label) | \(works)"
            }).joined(separator: "\n")
    }

    /// What to say, with nothing changed, while Steam or NotProton is open; nil when both are closed.
    static func closedFirst(_ then: String) -> String? {
        let open = NotProtonHost.open()
        guard !open.isEmpty else { return nil }
        return "\(open.joined(separator: " and ")) \(open.count == 1 ? "is" : "are") open. "
            + "Quit \(open.count == 1 ? "it" : "them"), then \(then). Nothing was changed."
    }

    /// The plugins not installed yet put in, every one or the one with this id, and the installed
    /// ones kept. Refused, with nothing changed, while Steam or NotProton is open and there is one
    /// to put in, and where NotProton is older than the first version the plugins are for
    /// (NotProtonVersion.tooOld). What was done, and whether it was refused.
    static func install(only id: String? = nil) -> (said: [String], refused: Bool) {
        guard FileManager.default.fileExists(atPath: Engine.notproton.path) else { return ([], false) }
        if let id, id != EveryGameRows.id, id != GameFixesAhead.id, !all.contains(where: { $0.id == id }) {
            return (["\(id) is no plugin of MacGameFix's."], true)
        }
        var list = Installed.load() ?? Installed.found()
        let fresh = all.filter {
            (id == nil || $0.id == id) && (list.waiting[$0.id] == nil || (!mine($0) && list.waiting[$0.id] == false))
        }
        let rows: State = id == nil || id == EveryGameRows.id ? EveryGameRows.state() : .inPlace
        let ahead: State = id == nil || id == GameFixesAhead.id ? GameFixesAhead.state() : .inPlace
        if !fresh.isEmpty || rows == .notInstalled || ahead == .notInstalled {
            // A plugin goes into a NotProton the plugins are for; the installed ones are still kept.
            if let refusal = NotProtonVersion.tooOld() { return ([refusal], true) }
            if let refusal = closedFirst("install") { return ([refusal], true) }
        }
        // Noted as installed and out for now: the pass below puts each one in.
        for p in fresh { list.waiting[p.id] = true }
        list.save()
        var said = keep(everyGame: false)
        if rows == .notInstalled || rows == .behind { said += EveryGameRows.run([]) }
        if ahead == .notInstalled || ahead == .behind { said += GameFixesAhead.run([]) }
        // The rows the catalog and Game Feel want, switched on for their games now that both are closed.
        said += RowsByGame.pass()
        // Installing is not activating (RowsByGame.active): a plugin just put in that has an Activate
        // is in no game until the person presses it.
        let activatable = RowsByGame.activatable(), active = RowsByGame.active()
        if fresh.contains(where: { activatable.contains($0.id) && !active.contains($0.id) }) { said.append(RowsByGame.leftAlone) }
        return (said, false)
    }

    /// One plugin taken out of NotProton: its row, its library where no other row names it, and
    /// its place in the note, so no pass puts it back. Refused while Steam or NotProton is open.
    /// A game with the row switched on keeps the variable in its launch options, which then
    /// names no row. A row MacGameFix did not write is left alone.
    static func remove(_ id: String) -> (said: [String], refused: Bool) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Engine.notproton.path) else { return ([], false) }
        guard id == EveryGameRows.id || id == GameFixesAhead.id || all.contains(where: { $0.id == id }) else {
            return (["\(id) is no plugin of MacGameFix's."], true)
        }
        if let refusal = closedFirst("remove it") { return ([refusal], true) }
        if id == EveryGameRows.id { return (EveryGameRows.run(["--restore"]), false) }
        if id == GameFixesAhead.id { return (GameFixesAhead.run(["--restore"]), false) }
        guard let p = all.first(where: { $0.id == id }) else { return ([], false) }
        var list = Installed.load() ?? Installed.found()
        var said: [String] = []
        let path = NotProtonRow.folder.appendingPathComponent(p.file)
        if fm.fileExists(atPath: path.path) {
            guard mine(p) else {
                return (["\(p.name) row: \(p.file) is not one MacGameFix wrote, left alone"], true)
            }
            try? fm.removeItem(at: path)
            said.append("\(p.name) row: removed")
        }
        if let library = p.library {
            let lib = NotProtonRow.folder.appendingPathComponent(library)
            let named = ((try? fm.contentsOfDirectory(atPath: NotProtonRow.folder.path)) ?? [])
                .filter { $0.hasSuffix(".conf") }
                .compactMap { try? String(contentsOf: NotProtonRow.folder.appendingPathComponent($0), encoding: .utf8) }
                .contains { $0.contains("/\(library)") }
            if fm.fileExists(atPath: lib.path) && !named {
                try? fm.removeItem(at: lib)
                said.append("\(p.name) library: removed")
            }
        }
        if let codecs = p.codecs {
            // A file another row of MacGameFix's still brings stays; the folder goes when empty.
            let others = Set(all.filter { $0.id != p.id && mine($0) && fm.fileExists(atPath: NotProtonRow.folder.appendingPathComponent($0.file).path) }
                .flatMap { $0.codecs?.files ?? [] })
            var removed = false
            for file in codecs.files where !others.contains(file) && fm.fileExists(atPath: codecs.lands(file).path) {
                try? fm.removeItem(at: codecs.lands(file))
                removed = true
            }
            if removed { said.append("\(p.name) decoders: removed") }
            // The notices go with the last decoder, and the folder once nothing is left in it.
            let folder = NotProtonRow.folder.appendingPathComponent(Codecs.folder)
            var left = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? ["?"]
            if !left.contains(where: { $0.hasSuffix(".dylib") || $0 == "?" }) {
                try? fm.removeItem(at: folder.appendingPathComponent(Codecs.notices))
                left.removeAll { $0 == Codecs.notices }
            }
            if left.isEmpty { try? fm.removeItem(at: folder) }
        }
        for c in p.allCompanions { said += removeVariant(c, name: p.name) }
        said += RowsByGame.retired.flatMap(RowsByGame.undo)
        // Each game it was switched on for gets its launch options back as they were.
        said += RowsByGame.undo(p.id)
        // Taken out, it is no longer activated: installed again, it waits for Activate.
        var settings = AutoSettings.load()
        if let active = settings.activePlugins, active.contains(p.id) {
            settings.activePlugins = active.filter { $0 != p.id }
            settings.save()
        }
        list.waiting[p.id] = nil
        list.save()
        return (said, false)
    }

    /// The plugins a game's fix of MacGameFix's asks for, "<id> <app id>" a line (2026-12-15): the
    /// Pipeline cache plugin, which Phantom Blade Zero's, EA SPORTS FC 27's and Forza Horizon 6's
    /// installers ask for on NotProton (notproton-plugins.sh, np_plugin_want), so the cache is on
    /// for those games without the player installing the plugin (the user's decision: on by default
    /// for those three; the catalog's table switches it on for them, RowsByGame). The app takes each
    /// up once and marks it "done"; the installer writes a line only where none is for its game, and
    /// a removal of the fix leaves the line. So a plugin the player removed stays out at the fix's
    /// next installs, and comes back only when the player installs it again from the plugins.
    static var wantedFile: URL { Paths.support.appendingPathComponent("notproton-plugins.wanted") }

    /// Each plugin a game's fix asked for, noted as installed and waiting, with Steam and NotProton
    /// closed and a NotProton the plugins are for, as install() asks for a plugin to go in. A line
    /// for an id this catalog has no plugin of is left for a later one. What was done.
    static func adoptWanted(_ list: inout Installed) -> [String] {
        guard let text = try? String(contentsOf: wantedFile, encoding: .utf8) else { return [] }
        var lines = text.split(separator: "\n").map(String.init)
        let asks = lines.indices.filter { i in
            let words = lines[i].split(separator: " ")
            return words.count == 2 && all.contains { $0.id == words[0] }
        }
        guard !asks.isEmpty, NotProtonVersion.tooOld() == nil, NotProtonHost.open().isEmpty else { return [] }
        var said: [String] = []
        for i in asks {
            let words = lines[i].split(separator: " ").map(String.init)
            guard let p = all.first(where: { $0.id == words[0] }) else { continue }
            if list.waiting[p.id] == nil {
                list.waiting[p.id] = true
                said.append("\(p.name): installed, MacGameFix's fix for \(words[1]) uses it")
            }
            lines[i] += " done"
        }
        try? (lines.joined(separator: "\n") + "\n").write(to: wantedFile, atomically: true, encoding: .utf8)
        return said
    }

    /// Every installed plugin brought up to date, taken out where it cannot work, and left out
    /// where it was deleted in NotProton. What was done; nothing when all was already right or
    /// there is no NotProton.
    static func keep(everyGame: Bool = true) -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Engine.notproton.path) else { return [] }
        var said: [String] = []
        let noted = Installed.load()
        var list = noted ?? Installed.found()
        let before = list.waiting, versionsBefore = list.versions
        defer { if noted == nil || list.waiting != before || list.versions != versionsBefore { list.save() } }
        said += adoptWanted(&list)
        for p in all {
            guard let waiting = list.waiting[p.id] else { continue }
            let path = NotProtonRow.folder.appendingPathComponent(p.file)
            // A build for another NotProton than this one: what is there stays as it is, neither
            // brought to this build nor taken out.
            if p.worksWith?.refuses(NotProtonVersion.installed()) != nil { continue }
            if let why = unworkable(p) {
                // Only a row MacGameFix wrote: its id, and the mark.
                if mine(p) {
                    try? fm.removeItem(at: path)
                    said.append("\(p.name) row: taken out, \(why)")
                }
                // A variant that is all the row brings goes with it: nothing else asks for it.
                if variantOnly(p) { for c in p.allCompanions { said += removeVariant(c, name: p.name) } }
                list.waiting[p.id] = true
                continue
            }
            if NotProtonRow.headers(besides: p.file).contains("[\(p.id)]") {
                said.append("\(p.name) row: another plugin file has \(p.id), left alone")
                continue
            }
            if let other = libraryTaken(p) {
                // A row of ours written before the other file came, or by an app that did not look
                // (2.1.0 asked only for the id): taken out and kept waiting, so NotProton never
                // shows two switches for one library; it comes back once the other file is gone.
                if mine(p) {
                    try? fm.removeItem(at: path)
                    list.waiting[p.id] = true
                    said.append("\(p.name) row: taken out, plugins/\(other) loads \(p.library ?? "its library") already; it comes back once that file is gone")
                } else {
                    said.append("\(p.name) row: plugins/\(other) loads \(p.library ?? "its library") already, left alone")
                }
                continue
            }
            if !waiting && !fm.fileExists(atPath: path.path) {
                list.waiting[p.id] = nil
                list.versions[p.id] = nil
                said.append("\(p.name) row: deleted from NotProton's plugins, left out until it is installed again")
                // NotProton deletes the row's file alone, never a variant (Plugins.swift): the
                // row's goes with it, or NotProton's variant picker would still offer it.
                for c in p.allCompanions { said += removeVariant(c, name: p.name) }
                continue
            }
            if let library = p.library {
                guard let source = carried(library), fm.fileExists(atPath: source.path) else {
                    said.append("\(p.name) row: this build of MacGameFix carries no \(library)")
                    continue
                }
                switch place(source, as: NotProtonRow.folder.appendingPathComponent(library)) {
                case .some(.success): said.append("\(p.name) library: put in place")
                case .some(.failure(let error)):
                    said.append("\(p.name) library: \(error.localizedDescription)")
                    continue
                case .none: break
                }
            }
            if let codecs = p.codecs {
                guard codecs.files.allSatisfy({ carried($0) != nil }) else {
                    said.append("\(p.name) row: this build of MacGameFix carries no \(codecs.files.first { carried($0) == nil } ?? "decoder")")
                    continue
                }
                var placed = false, failed = false
                for file in codecs.files {
                    switch place(carried(file)!, as: codecs.lands(file)) {
                    case .some(.success): placed = true
                    case .some(.failure(let error)):
                        said.append("\(p.name) decoders: \(error.localizedDescription)")
                        failed = true
                    case .none: break
                    }
                }
                if failed { continue }
                if placed { said.append("\(p.name) decoders: put in place") }
                if let notices = carried(Codecs.notices) {
                    _ = place(notices, as: NotProtonRow.folder.appendingPathComponent(Codecs.folder).appendingPathComponent(Codecs.notices))
                }
            }
            // The variant before the row that names it; one NotProton cannot offer goes out.
            let offered = companions(p)
            for c in p.allCompanions {
                if let o = offered.first(where: { $0.variant == c.variant }) { said += keepVariant(o, name: p.name) }
                else { said += removeVariant(c, name: p.name) }
            }
            if let line = NotProtonRow.keep(name: p.name, id: p.id, file: p.file, written: "written",
                                            text: { .success(text(p, grouped: $0)) }) {
                said.append(line)
            }
            if fm.fileExists(atPath: path.path) {
                list.waiting[p.id] = false
                // In place as this catalog has it: that is the version installed now.
                if list.versions[p.id] != p.version, state(p, list) == .inPlace { list.versions[p.id] = p.version }
            }
        }
        // A Mac from before the note: the rows for every game that a game's fix already put in
        // are taken as installed, as the plugins above were.
        if noted == nil { EveryGameRows.adopt() }
        // The rows for every game, once installed, are kept by the catalog's script.
        if everyGame && EveryGameRows.state() == .behind { said += EveryGameRows.run([]) }
        // So are the game fixes laid down ahead of their games: a new catalog's builds, or a game
        // it adds to the table, put in without a word from the player once some are in.
        if everyGame && GameFixesAhead.state() == .behind { said += GameFixesAhead.run([]) }
        return said
    }

    /// What one of the catalog's scripts said of an install or a removal (EveryGameRows.run,
    /// GameFixesAhead.run), each line named with the label. A line set in under an error goes on
    /// with it, so the error says what to do in one line ("error: NotProton reads at most 512
    /// plugin rows, ..." and "Remove a plugin you do not use ..." under it). A script that failed
    /// with no error of its own says so with its last line, its reason, as
    /// "<label>: its installer failed: <reason>", so the plugins section shows why (PluginsOutcome).
    static func scriptSaid(_ code: Int32, _ text: String, label: String, removal: Bool) -> [String] {
        var lines: [String] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line != "Installed.", line != "Restored." else { continue }
            if raw.first?.isWhitespace == true, let last = lines.last, last.hasPrefix("error:") || last.hasPrefix("Why:") {
                lines[lines.count - 1] = last + " " + line
                continue
            }
            lines.append(line)
        }
        guard let reason = lines.last else {
            return code != 0 ? ["\(label): its installer failed"] : removal ? ["\(label): removed"] : []
        }
        guard code != 0, !lines.contains(where: { $0.hasPrefix("error:") || $0.hasPrefix("Why:") }) else {
            return lines.map { "\(label): \($0)" }
        }
        return lines.dropLast().map { "\(label): \($0)" } + ["\(label): its installer failed: \(reason)"]
    }

    /// A command's exit status and its output, trimmed; -1 when it could not be started.
    static func command(_ executable: String, _ arguments: [String], _ environment: [String: String]) -> (Int32, String) {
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
        return (proc.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The carried library copied over the one in NotProton's folder when they differ, through a
    /// rename, so a game still running keeps the one it loaded. nil when it was already the same.
    static func place(_ source: URL, as target: URL) -> Result<Void, Error>? {
        let fm = FileManager.default
        if let have = fm.contents(atPath: target.path), have == fm.contents(atPath: source.path) { return nil }
        let staged = target.deletingLastPathComponent().appendingPathComponent("." + target.lastPathComponent + ".mgf-new")
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: staged)
            try fm.copyItem(at: source, to: staged)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
            guard rename(staged.path, target.path) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            return .success(())
        } catch {
            try? fm.removeItem(at: staged)
            return .failure(error)
        }
    }
}

/// What an install or a removal of the NotProton plugins leaves under the plugins list, and what
/// the window's Log keeps of it. The list's states and versions already say how it went, so an
/// install or removal that went through leaves one line, which says where the rest is (the user,
/// 2026-12-15: what was done belongs in Settings › Log). A refusal, what failed, and a game whose
/// launch options start with a program stay under the list, because the person has to do
/// something about them.
enum PluginsOutcome {
    /// Where the window lists what it did: Settings, its "Log" section.
    static let log = "Settings › Log"

    /// The lines under the plugins list. Nothing said is "Nothing to do."; a refusal is said as
    /// it is. With nothing failed: "Installed." (or "Removed.") and where the rest is, then the
    /// games whose launch options start with a program. Else what failed and those games, as
    /// RowsByGame.summary says them, then where the rest is when there is more.
    static func section(_ said: [String], refused: Bool, remove: Bool) -> [String] {
        guard !said.isEmpty else { return ["Nothing to do."] }
        if refused { return RowsByGame.summary(said) }
        let shown = said.filter { failed($0) || program($0) || $0 == RowsByGame.leftAlone }
        guard said.contains(where: failed) else {
            return ["\(remove ? "Removed" : "Installed"). What was done is in \(log)."] + RowsByGame.summary(shown)
        }
        return RowsByGame.summary(shown) + (shown.count < said.count ? ["The rest is in \(log)."] : [])
    }

    /// The Log's lines: the sentences for the rows first (RowsByGame.summary), then the plugins'
    /// own lines, then each game's line, so a report still names every game.
    static func entry(_ said: [String]) -> [String] {
        guard !said.isEmpty else { return ["Nothing to do."] }
        let games = said.filter { RowsByGame.parse($0) != nil }
        return RowsByGame.summary(games) + said.filter { RowsByGame.parse($0) == nil } + games
    }

    /// The section as the notice above the tabs shows it, in three lines at most: past three, the
    /// first two and where the rest is, so the last line is never cut off.
    static func notice(_ section: [String]) -> [String] {
        section.count <= 3 ? section : Array(section.prefix(2)) + ["The rest is in Improvements › NotProton plugins."]
    }

    /// A game whose launch options start with a program: the row is not switched on there, and
    /// MacGameFix does not try that game again (RowsByGame.pass notes it as refused). Nothing
    /// else says so, not the Games tab either, and the Log is gone once the app quits, so it
    /// stays under the list: the person can put the row's variable in those options by hand.
    static func program(_ line: String) -> Bool {
        if let (_, _, kind) = RowsByGame.parse(line), case .program = kind { return true }
        return false
    }

    /// Whether a line of an install or a removal that went through says something failed. A
    /// line not known to say that something was done counts as failed, so a new error shows.
    static func failed(_ line: String) -> Bool {
        if let (_, _, kind) = RowsByGame.parse(line) {
            if case .notBack = kind { return true }
            return false
        }
        // The catalog's scripts: their own words, an error said as "error:" or "Why:", a script
        // that failed (NotProtonPlugins.scriptSaid), and a row left out because the NotProton in
        // Steam does not read it, which says to update NotProton.
        for label in [EveryGameRows.label, GameFixesAhead.label] where line.hasPrefix(label + ": ") {
            let rest = line.dropFirst(label.count + 2)
            return rest.hasPrefix("error:") || rest.hasPrefix("Why:") || rest.hasPrefix("its installer failed")
                || rest.contains(" is left out: ")
        }
        // Taken out where it cannot work, or left out after it was deleted in NotProton: the
        // list's state says so.
        if line.contains(" row: taken out, ") { return false }
        if line == RowsByGame.leftAlone { return false }
        let done = [" row: written", " row: removed", " library: put in place", " library: removed",
                    " decoders: put in place", " decoders: removed", " variant: its file put in place",
                    " variant: its files put in place",  // a variant of more than one file, PR 397's audio row
                    " variant: written", " variant: removed",
                    " row: deleted from NotProton's plugins, left out until it is installed again"]
        return !done.contains { line.hasSuffix($0) }
    }
}


/// "Engine fixes", the row MacGameFix keeps on every game's page for a game no fix knows (one
/// with Denuvo needs it to start), and the library it loads. Every game's installer writes that
/// row too, into one file they share, so the app writes nothing itself: it runs the catalog's
/// script (fixes/notproton-every-game.sh), which says how the row stands and installs it.
enum EveryGameRows {
    static let id = "NOTPROTON_MGF_ENGINE"
    static let label = "Engine fixes"

    static var script: URL { Catalog.active(.fixes).dir.appendingPathComponent("notproton-every-game.sh") }

    private static func script(_ arguments: [String]) -> (Int32, String) {
        NotProtonPlugins.command("/bin/bash", [script.path] + arguments,
                                 ["HOME": Paths.home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
    }

    static func state() -> NotProtonPlugins.State {
        guard FileManager.default.fileExists(atPath: script.path) else {
            return .unworkable("this catalog of fixes has no installer for it")
        }
        let lines = script(["--status"]).1.split(separator: "\n").map(String.init)
        switch lines.last {
        case "installed": return .inPlace
        case "half": return .behind
        case "absent": return .notInstalled
        default:
            let why = lines.first { $0.hasPrefix("Why: ") }.map { String($0.dropFirst(5)) }
            return .unworkable(why ?? "its installer could not say how it stands")
        }
    }

    /// Rows a game's fix already put in, noted as installed; nothing where there are none.
    static func adopt() {
        guard FileManager.default.fileExists(atPath: script.path) else { return }
        _ = script(["--adopt"])
    }

    /// The script's install, or its removal with ["--restore"]: what it said, each line named.
    static func run(_ arguments: [String]) -> [String] {
        let (code, text) = script(arguments)
        return NotProtonPlugins.scriptSaid(code, text, label: label, removal: !arguments.isEmpty)
    }
}

/// The game fixes laid down in NotProton's plugins folder before the game is installed, so that a
/// game installed or bought later already has its fix: the catalog's script
/// (fixes/notproton-game-fixes-ahead.sh, with its table game-fixes-ahead.txt) runs each game's own
/// installer for that. Suggested by NotProton's author (2026-12-08). A game Steam has is left to
/// its own install, as before; its row is switched on by RowsByGame once Steam has it.
enum GameFixesAhead {
    static let id = "MGF_GAME_FIXES_AHEAD"
    /// "Game fixes": one place to install every NotProton game's fix (the user, 2026-12-08).
    /// The script lays down those of the games Steam does not have; the window installs those of
    /// the games it found (Model.installPlugins).
    static let label = "Game fixes"

    static var script: URL { Catalog.active(.fixes).dir.appendingPathComponent("notproton-game-fixes-ahead.sh") }

    private static func script(_ arguments: [String]) -> (Int32, String) {
        NotProtonPlugins.command("/bin/bash", [script.path] + arguments,
                                 ["HOME": Paths.home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
    }

    static func state() -> NotProtonPlugins.State {
        guard FileManager.default.fileExists(atPath: script.path) else {
            return .unworkable("this catalog of fixes has no installer for it")
        }
        let lines = script(["--status"]).1.split(separator: "\n").map(String.init)
        switch lines.last {
        case "installed": return .inPlace
        case "half": return .behind
        case "absent": return .notInstalled
        default:
            let why = lines.first { $0.hasPrefix("Why: ") }.map { String($0.dropFirst(5)) }
            return .unworkable(why ?? "its installer could not say how it stands")
        }
    }

    /// "<app id> <row>" for each game whose fix is laid down and each row it uses: the rows
    /// RowsByGame switches on once Steam has the game. The script says which rows those are: the
    /// Game fix row, a row a fix brings with it (Rayman Legends Retold's Engine fixes, without
    /// which it does not start) and a row of the game's own (NINJA GAIDEN 3's DLLs). Until
    /// 2026-12-08 only the Game fix rows were taken.
    static func rows() -> [(appid: String, id: String)] {
        guard FileManager.default.fileExists(atPath: script.path) else { return [] }
        return script(["--list"]).1.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ").map(String.init)
            guard words.count == 2, words[0].allSatisfy(\.isNumber), words[1].hasPrefix("NOTPROTON_MGF_") else { return nil }
            return (words[0], words[1])
        }
    }

    /// The game each app id of the script's two tables is, by the title its installer's MGVF-GAME
    /// line gives (the catalog's game name): "<app id>|<installer>|<title>[|<files>]" in
    /// game-fixes-ahead.txt, "<app id>|<row>|<title>" in game-switches-ahead.txt. For RowsByGame,
    /// which writes an ahead row's switch only for a game the agent would take up (2026-12-14).
    static func titles() -> [String: String] {
        var out: [String: String] = [:]
        for file in ["game-fixes-ahead.txt", "game-switches-ahead.txt"] {
            let url = script.deletingLastPathComponent().appendingPathComponent(file)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
                let fields = trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 3, !fields[0].isEmpty, fields[0].allSatisfy(\.isNumber) else { continue }
                if out[fields[0]] == nil { out[fields[0]] = fields[2] }
            }
        }
        return out
    }

    /// The script's install, or its removal with ["--restore"]: what it said, each line named.
    static func run(_ arguments: [String]) -> [String] {
        let (code, text) = script(arguments)
        return NotProtonPlugins.scriptSaid(code, text, label: label, removal: !arguments.isEmpty)
    }
}

/// "DualSense controllers" switched on for one game. NotProton has one switch for a row: the
/// row's variable in the game's Steam launch options, which its Compatibility page writes. Game
/// Feel writes it too, so a game's pad is set up in one place: with the catalog's
/// steam-launch-options.pl, as a game's fix switches its rows on, which keeps what each account
/// had so that turning it off gives that back, and writes nothing while Steam runs.
/// RowsByGame switches the same row on by itself, once, for every Steam game on a tool the row
/// is for; both write through RowsByGame's journal and note what they did in its record, so a
/// row turned off here is not switched on again by the agent's pass.
/// Where the DualSense controls passed their checks: fixes/controls-checked.json, which
/// fixes/check-controls-runners.sh writes by running the checks of build-controls.sh on every
/// NotProton runner of the Mac it runs on, one CrossOver build each, Rosetta's side and FEX's. It
/// travels in the plugins catalog, so a new CrossOver checked there reaches every Mac with no new app.
/// The DualSense controllers row is for the NotProton tools whose build and side read "passed";
/// a tool of a build not checked yet, or one that failed, does not get the row.
enum ControlsChecks {
    enum Side: String { case rosetta, fex }
    struct Entry: Decodable {
        let rosetta: String
        let fex: String
        let checked: String?
    }
    struct Table: Decodable {
        let builds: [String: Entry]
        /// The CrossOver builds the controls are not made for, by the start of their number.
        let leftOut: [String]?
    }
    /// A tool name no tool has: the row's only "tools" line when no tool passed.
    static let noTool = "none-checked-yet"
    static let file = "controls-checked.json"

    static var table: Table? {
        guard let url = NotProtonPlugins.carried(file), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Table.self, from: data)
    }

    /// "passed", "failed" or "none" for a build's side; nil when the build is not in the table.
    static func result(_ build: String, _ side: Side, in table: Table? = table) -> String? {
        guard let e = table?.builds[build] else { return nil }
        return side == .rosetta ? e.rosetta : e.fex
    }

    /// The builds whose side passed; nil without the table.
    static func builds(_ side: Side) -> [String]? {
        guard let t = table else { return nil }
        return t.builds.keys.filter { result($0, side, in: t) == "passed" }.sorted()
    }

    /// A NotProton tool of this Mac: its folder's name, the runner build and the side it runs.
    struct Tool { let name: String; let build: String; let side: Side }
    static func installedTools() -> [Tool] {
        let dir = PrefixRunner.steam.appendingPathComponent("compatibilitytools.d")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.sorted().compactMap { name in
            guard name.lowercased().hasPrefix("notproton"),
                  let build = firstLine(dir.appendingPathComponent(name).appendingPathComponent("build")),
                  let side = firstLine(dir.appendingPathComponent(name).appendingPathComponent("flavor")).flatMap(Side.init(rawValue:))
            else { return nil }
            return Tool(name: name, build: build, side: side)
        }
    }

    /// The tools the row is for: this Mac's NotProton tools whose build and side passed. nil
    /// without the table, where the row keeps its own lines.
    static func tools() -> [String]? {
        guard let t = table else { return nil }
        return installedTools().filter { result($0.build, $0.side, in: t) == "passed" }.map(\.name)
    }

    /// What Game Feel says for a game on a tool the row is not for.
    static func why(tool: String?) -> String {
        guard let tool, let found = installedTools().first(where: { $0.name == tool }) else {
            return "This game runs on \(tool ?? "another tool"), not NotProton. \(crossOverNote)"
        }
        let side = found.side == .fex ? "FEX" : "Rosetta"
        if let t = table, (t.leftOut ?? []).contains(where: { found.build.hasPrefix($0) }) {
            return "The controls are not made for this game's CrossOver (\(found.build)): they are for "
                + "NotProton's CrossOver 27 tools"
        }
        switch result(found.build, found.side) {
        case "failed"?:
            return "The controls did not pass their checks on this game's CrossOver (\(found.build), \(side)): "
                + "these settings do not reach it"
        case "passed"?:
            return "Checked on this game's CrossOver (\(found.build), \(side)): install the plugins again in Improvements"
        default:
            return "The controls are not checked yet on this game's CrossOver (\(found.build), \(side)): "
                + "these settings do not reach it until they are"
        }
    }

    /// Why NotProton is the controls' way: in CrossOver they are its modules, the same for every
    /// game, read when the bottle starts.
    static let crossOverNote = "In CrossOver the controls are its own modules, the same for every game, and a "
        + "change reaches a game only once CrossOver is restarted; on NotProton the row loads them in each game, "
        + "which takes its settings at its next start."

    /// The CrossOver builds and sides the controls passed on, for a line of the app's.
    static func summary() -> String? {
        guard let t = table else { return nil }
        let passed: [String] = t.builds.keys.sorted().compactMap { build in
            let sides = [Side.rosetta, .fex].filter { result(build, $0, in: t) == "passed" }
                .map { $0 == .fex ? "FEX" : "Rosetta" }
            return sides.isEmpty ? nil : "\(build) (\(sides.joined(separator: ", ")))"
        }
        return passed.isEmpty ? nil : passed.joined(separator: "; ")
    }

    private static func firstLine(_ url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let line = text.split(separator: "\n", omittingEmptySubsequences: false).first?
                .trimmingCharacters(in: .whitespaces), !line.isEmpty else { return nil }
        return line
    }
}

enum ControlsRow {
    static let id = "NOTPROTON_MGF_CONTROLS"

    enum State: Equatable, Sendable {
        /// On; `ours` when Game Feel switched it on, and so can switch it off again.
        case on(ours: Bool)
        case off
        /// The plugin is not in NotProton: Improvements, NotProton plugins.
        case notInstalled
        /// The game runs on a tool the row is not for; the tool's name, or none.
        case otherTool(String?)
        /// A game added to Steam keeps its launch options elsewhere.
        case nonSteam
        case noNotProton
    }

    static var script: URL { RowsByGame.writer }

    /// What each Steam account had before, kept so that turning the row off gives it back.
    static func journal(_ appid: String) -> URL { RowsByGame.journal(appid, id) }

    /// The tools the row is for, from its own "tools" line, without the trailing "*".
    static var tools: [String] {
        guard let plugin = NotProtonPlugins.all.first(where: { $0.id == id }) else { return [] }
        return NotProtonPlugins.rest(plugin).filter { $0.hasPrefix("tools = ") }
            .map { String($0.dropFirst(8)).trimmingCharacters(in: CharacterSet(charactersIn: "*")) }
    }

    private static func run(_ mode: String, _ appid: String) -> (Int32, String) {
        RowsByGame.options(mode, appid, id)
    }

    static func state(_ game: InstalledGame) -> State {
        guard FileManager.default.fileExists(atPath: Engine.notproton.path),
              let plugin = NotProtonPlugins.all.first(where: { $0.id == id }) else { return .noNotProton }
        if game.nonSteam { return .nonSteam }
        switch NotProtonPlugins.state(plugin) {
        case .inPlace, .behind: break
        default: return .notInstalled
        }
        let tool = PrefixRunner.mappedTool(game.appid)
        guard let tool, tools.contains(where: { tool.hasPrefix($0) }) else { return .otherTool(tool) }
        guard run("status", game.appid).0 == 0 else { return .off }
        return .on(ours: FileManager.default.fileExists(atPath: journal(game.appid).path))
    }

    /// The row switched on or off for the game; nil when done, else why not, with nothing changed.
    static func set(_ game: InstalledGame, on: Bool) -> String? {
        if NotProtonHost.open().contains("Steam") {
            return "Steam is open. Quit it, then turn it \(on ? "on" : "off"). Nothing was changed."
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: script.path) else { return "This catalog of fixes cannot change a game's launch options." }
        if on {
            try? fm.createDirectory(at: journal(game.appid).deletingLastPathComponent(), withIntermediateDirectories: true)
        } else if !fm.fileExists(atPath: journal(game.appid).path) {
            return "Game Feel did not switch it on: turn it off in the game's NotProton options in Steam."
        }
        let (code, text) = run(on ? "install" : "restore", game.appid)
        guard code == 0 else { return text.isEmpty ? "The game's launch options could not be changed." : text }
        RowsByGame.note(game.appid, id, on ? "on" : "off")
        return nil
    }
}


/// A plugin as a package: the files it is in NotProton's plugins folder, written into a folder of
/// their own, for someone who has NotProton and not MacGameFix (the zips app/package-plugins.sh
/// makes for a release). It is what the app installs, written by what installs it, so there is no
/// second copy of a row's text: a plugin's row from `NotProtonPlugins.text`, Engine fixes from its
/// own installer run against an empty folder. A Mac that gets MacGameFix later finds the same
/// files under the same names and takes them for its own, where a second file with the same id
/// would make NotProton refuse both.
///
/// Offered: the plugins that are MacGameFix's alone. The four NotProton's creator took into
/// NotProton (Unreal video, the two D3DMetal ones, Red Dead Online) are his to publish; the rows
/// made for each Mac and the ones a game's fix brings stay with the app.
///
/// NOT PUBLISHED (2026-11-29): the released NotProton, 1.2.8, has no plugin host and loads none
/// of these libraries; and how its app will take a plugin is not decided (NotProton issue 323:
/// today it says to put the .conf in the plugins folder). The files inside will not change with
/// that; the zip around them may.
enum PluginPackages {
    struct Package {
        let id: String
        let name: String
        /// The release asset is notproton-plugin-<slug>.zip.
        let slug: String
    }

    static let all = [
        Package(id: ControlsRow.id, name: "DualSense controllers", slug: "dualsense-controllers"),
        Package(id: "NOTPROTON_MGF_SHADERS", name: "Shaders kept whole", slug: "shaders-kept-whole"),
        Package(id: EveryGameRows.id, name: EveryGameRows.label, slug: "engine-fixes"),
    ]

    /// The first line of each package's .conf: what it is and which catalog of fixes it was cut
    /// from, for a Mac without the app to say what it has. MacGameFix writes its rows without it,
    /// so the app, once there, writes the file again as its own.
    static func stamp(_ package: Package) -> String {
        "# MacGameFix plugin package: \(package.name), fixes catalog \(Catalog.active(.fixes).manifest?.version ?? 0)"
    }

    static func list() -> String {
        all.map { "\($0.id) | \($0.name) | notproton-plugin-\($0.slug).zip" }.joined(separator: "\n")
    }

    struct Refusal: Error { let text: String }

    /// The package's files written into `folder`, which has to be empty or not there yet: the
    /// names written, sorted. Nothing of NotProton's or Steam's is read or touched.
    static func write(_ id: String, into folder: URL) -> Result<[String], Refusal> {
        guard let package = all.first(where: { $0.id == id }) else {
            return .failure(Refusal(text: "\(id) is no plugin MacGameFix packages. It packages: " + all.map(\.id).joined(separator: ", ") + "."))
        }
        let fm = FileManager.default
        if let there = try? fm.contentsOfDirectory(atPath: folder.path), !there.isEmpty {
            return .failure(Refusal(text: "\(folder.path) is not empty; a package is written into a folder of its own."))
        }
        NotProtonRow.everyField = true
        defer { NotProtonRow.everyField = false }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if id == EveryGameRows.id { try engine(into: folder) } else { try plugin(id, into: folder) }
            // The stamp, first in every .conf.
            for name in try fm.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".conf") {
                let file = folder.appendingPathComponent(name)
                try (stamp(package) + "\n" + String(contentsOf: file, encoding: .utf8)).write(to: file, atomically: true, encoding: .utf8)
            }
            return .success(try fm.contentsOfDirectory(atPath: folder.path).sorted())
        } catch let refusal as Refusal {
            try? fm.removeItem(at: folder)
            return .failure(refusal)
        } catch {
            try? fm.removeItem(at: folder)
            return .failure(Refusal(text: "The package could not be written: \(error.localizedDescription)"))
        }
    }

    /// A row of NotProtonPlugins and its library, as `keep` puts them in, with its group: every
    /// NotProton that can load the library reads groups.
    private static func plugin(_ id: String, into folder: URL) throws {
        guard let p = NotProtonPlugins.all.first(where: { $0.id == id }) else { throw Refusal(text: "\(id) has no row.") }
        // Its own row alone: the row's variant is a file outside the plugins folder, with a
        // path of this Mac in its descriptor, which a package cannot carry.
        try NotProtonPlugins.text(p, grouped: true, alone: true).write(to: folder.appendingPathComponent(p.file), atomically: true, encoding: .utf8)
        guard let library = p.library else { return }
        guard let carried = NotProtonPlugins.carried(library) else { throw Refusal(text: "This MacGameFix carries no \(library).") }
        try FileManager.default.copyItem(at: carried, to: folder.appendingPathComponent(library))
    }

    /// Engine fixes, by its installer (fixes/notproton-every-game.sh) given a home of its own in
    /// which NotProton is an empty folder: what it writes there is what it writes on a Mac where no
    /// game's fix is installed. MGVF_NOTPROTON_GROUPS=1 and MGVF_NOTPROTON_FIELDS=all for the
    /// reason above; the two "running" answers because nothing of Steam's or NotProton's is involved.
    private static func engine(into folder: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: EveryGameRows.script.path) else { throw Refusal(text: "This catalog of fixes has no installer for Engine fixes.") }
        let home = fm.temporaryDirectory.appendingPathComponent("mgf-package-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let notproton = home.appendingPathComponent("Library/Application Support/notproton")
        try fm.createDirectory(at: notproton, withIntermediateDirectories: true)
        fm.createFile(atPath: notproton.appendingPathComponent("plugin-host.dylib").path, contents: Data())
        let (status, said) = NotProtonPlugins.command("/bin/bash", [EveryGameRows.script.path], [
            "HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "MGVF_STEAM_ROOT": home.appendingPathComponent("no-steam").path,
            "MGVF_NOTPROTON_GROUPS": "1", "MGVF_NOTPROTON_FIELDS": "all", "MGVF_STEAM_RUNNING": "0", "MGVF_NOTPROTON_RUNNING": "0",
            // A package is not an install into this Mac's NotProton: its version is not asked.
            "MGVF_NOTPROTON_MINIMUM": "",
        ])
        guard status == 0 else { throw Refusal(text: "Engine fixes' installer failed: " + said) }
        let plugins = notproton.appendingPathComponent("plugins")
        for name in try fm.contentsOfDirectory(atPath: plugins.path) {
            try fm.copyItem(at: plugins.appendingPathComponent(name), to: folder.appendingPathComponent(name))
        }
    }
}
