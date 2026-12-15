// NotProton panel rows MacGameFix keeps for every game: one plugin file each, written where
// NotProton is, and rewritten only when what this Mac calls for has changed.
//
//   ProcessorsRow  "CPU cores"   (ProcessorsRow.swift)
//   FrameCapRow    "Frame rate cap"              D3DM_MAX_FPS, in the rates this Mac's display holds
//   RayTracingRow  "Ray tracing off"             D3DM_SUPPORT_DXR=0, in Graphics
//   DriverVersionRow "NVIDIA driver version"     D3DMetal's driver version, patched in memory
//   RecompHUDRows  "Metal HUD", "Metal HUD contents"  the Metal HUD of a recomp started by NSR
//   RecompShaderRow "Metal shader cache"        RT_METAL_CACHE, a recomp's compiled shaders kept
//
// and the plugins NotProton's creator ported from MacGameFix's fixes (NotProtonPlugins.swift).
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

enum NotProtonRow {
    /// The most rows NotProton reads in all (NP_CONF_RECORDS_MAX in its conf.h): 512 from 1.3.0, 32
    /// before, and one that says no version is taken as a current one. It was 32 here for every
    /// NotProton until 2026-12-08. A choice row offers 16 values.
    static var maxRows: Int {
        guard let version = NotProtonVersion.installed().map(NotProtonVersion.numbers), !version.isEmpty else { return 512 }
        return Catalog.versionLess(version, "1.3.0") ? 32 : 512
    }
    static let maxChoices = 16
    static var folder: URL { Engine.notproton.appendingPathComponent("plugins") }

    /// Whether the NotProton Steam runs knows the group field. An older one refuses a row with a
    /// field it does not know.
    static func knowsGroups() -> Bool { knows("group") }

    /// A row's label line. A row in one of MacGameFix's groups does not name MacGameFix again;
    /// with no group to say whose it is, the label does.
    static func label(_ name: String, grouped: Bool) -> String {
        grouped ? "label = \(name)" : "label = \(name) (MacGameFix)"
    }

    /// The lines that say which games a row is for, "<app id> <one short sentence>" each: with
    /// them NotProton's Compatibility page offers a row that is off on that game's page, in a box
    /// "Fixes for This Game" with Apply and Dismiss, the sentence under the row's name.
    /// `neededFor` where the game does not run or crashes without the row, `improves` for the
    /// rest. Only the fields the NotProton in Steam reads: an older one refuses a row with a
    /// field it does not know, and gets the row as it was. NotProton allows neither on a row
    /// with a type, an app in only one of the two, 16 of each and 200 characters of sentence.
    static func games(neededFor: [String] = [], improves: [String] = []) -> [String] {
        (neededFor.isEmpty || !knows("needed_for") ? [] : neededFor.map { "needed_for = \($0)" })
            + (improves.isEmpty || !knows("improves") ? [] : improves.map { "improves = \($0)" })
    }

    /// Set while a package is written (PluginPackages): it is for a NotProton that can load its
    /// library, which reads every field, whatever the NotProton on this Mac reads.
    nonisolated(unsafe) static var everyField = false

    /// Whether every NotProton Steam runs knows a field: its run script lists the fields it reads.
    static func knows(_ field: String) -> Bool {
        if everyField { return true }
        return everyRun { script in
            guard let line = script.split(separator: "\n").first(where: { $0.contains("split(\"label description") })
            else { return false }
            return line.split(whereSeparator: { $0 == " " || $0 == "\"" }).contains(Substring(field))
        }
    }

    /// Whether every NotProton Steam runs keeps a row whose variants have nothing for the tool,
    /// and runs it without them (NotProton's plugin-pt3, 2 December 2026). An older one skips the
    /// row instead, so a row with a variant for the FEX tool alone would lose its library on the
    /// Rosetta tool. The run script says so in the line it logs.
    static func runsRowWithoutVariant() -> Bool {
        everyField || everyRun { $0.contains("has no variant for this tool, runs without one") }
    }

    /// Whether every NotProton Steam runs reads a patch that names its architecture,
    /// "patch = file.dll/arm64: ..." (NotProton after 1.2.8, "Architecture tags for plugin
    /// patches"). An older one refuses the row for a module name it cannot read. The run script
    /// strips the tag in one line, which is what this looks for.
    static func readsPatchArchitectures() -> Bool {
        everyField || everyRun { $0.contains("(x86_64|arm64|i386)") }
    }

    /// Whether every NotProton tool's run script passes a test; false with none.
    private static func everyRun(_ test: (String) -> Bool) -> Bool {
        let tools = Paths.home.appendingPathComponent("Library/Application Support/Steam/compatibilitytools.d")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: tools.path) else { return false }
        // A folder with no run script is no tool Steam can run (one NotProton emptied, with
        // other files left in it), so it has no say.
        let runs = names.filter { $0.lowercased().hasPrefix("notproton") }
            .map { tools.appendingPathComponent($0).appendingPathComponent("run") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !runs.isEmpty else { return false }
        return runs.allSatisfy { run in
            guard let script = try? String(contentsOf: run, encoding: .utf8) else { return false }
            return test(script)
        }
    }

    /// One row put in place, or brought up to date. `text` is the row for a NotProton that
    /// knows groups or not, or nil with the reason it cannot be made on this Mac. What it did,
    /// or why it did nothing; nil when the row was already right or there is no NotProton.
    static func keep(name: String, id: String, file: String, written: String,
                     text: (Bool) -> Result<String, Failure>) -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Engine.notproton.path) else { return nil }
        let path = folder.appendingPathComponent(file)
        let headers = headers(besides: file)
        // NotProton refuses an id that two files declare: neither row would show.
        if headers.contains("[\(id)]") { return "\(name) row: another plugin file has \(id), left alone" }
        let mine = try? String(contentsOf: path, encoding: .utf8)
        if mine == nil && headers.count >= maxRows { return "\(name) row: NotProton's \(maxRows) rows are taken" }
        let row: String
        switch text(knowsGroups()) {
        case .success(let made): row = made
        case .failure(let why): return "\(name) row: \(why.text)"
        }
        guard mine != row else { return nil }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try row.write(to: path, atomically: true, encoding: .utf8)
        } catch {
            return "\(name) row: \(error.localizedDescription)"
        }
        return "\(name) row: \(written)"
    }

    /// The ids the other plugin files in NotProton's folder declare, "[ID]" each.
    static func headers(besides file: String) -> [String] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".conf") && $0 != file }
            .compactMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
            .flatMap { $0.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) } }
            .filter { $0.hasPrefix("[") && $0.hasSuffix("]") }
    }

    struct Failure: Error { let text: String }

    /// Every row MacGameFix keeps, in the agent's pass and the window's scan.
    static func keepAll() -> [String] {
        ([ProcessorsRow.keep(), FrameCapRow.keep(), RayTracingRow.keep(), DriverVersionRow.keep(), RecompShaderRow.keep()]
            + RecompHUDRows.keep())
            .compactMap { $0 }
            + NotProtonPlugins.keep()
    }
}

/// D3DMetal 4 holds a game to D3DM_MAX_FPS by presenting each frame no sooner than 1/cap after
/// the one before. A Mac's display only shows a frame at its own steps: an M4 Max MacBook Pro's
/// panel at 240/n, so 120, 80, 60, 48, 40... A cap of exactly 60 asks for no sooner than the
/// 60 Hz step itself, any delay pushes a frame to the next one, and the game holds 48: any cap
/// from 48 to 60 held 48, and 70 held 60.00 with a flat 16.67 ms (measured 2026-09-26, Metal
/// HUD). So each rate offered writes the value halfway to the next faster step, and the row
/// is made from the display this Mac has. D3DMetal 3 has no such variable: the row is for the
/// Preview tools, which run D3DMetal 4.
enum FrameCapRow {
    static let id = "NOTPROTON_ENV_D3DM_MAX_FPS"
    static let file = "mgf-fps.conf"

    /// The main display's fastest rate and the rate of its steps (0: steps of its refresh).
    /// MACGAMEFIX_DISPLAY="<fastest>,<steps>" stands in for the display in the tests.
    static func display() -> (fastest: Int, steps: Double)? {
        if let given = ProcessInfo.processInfo.environment["MACGAMEFIX_DISPLAY"] {
            let parts = given.split(separator: ",").compactMap { Double($0) }
            return parts.count == 2 && parts[0] > 0 ? (Int(parts[0]), parts[1]) : nil
        }
        guard let screen = NSScreen.screens.first, screen.maximumFramesPerSecond > 0 else { return nil }
        let granularity = screen.displayUpdateGranularity
        // The step comes as an interval (1/240 s reads back as 239.99... Hz): whole hertz.
        return (screen.maximumFramesPerSecond, granularity > 0 ? (1 / granularity).rounded() : 0)
    }

    /// The rates offered below the fastest, each with the value that holds it: whole rates
    /// from 24 up, the display's steps.
    static func choices(fastest: Int, steps: Double) -> [(rate: Int, value: Int)] {
        let base = steps > 0 ? steps : Double(fastest)
        var picked: [(Int, Int)] = []
        var n = 2.0
        while base / n >= 24 {
            let rate = base / n, faster = base / (n - 1)
            if rate < Double(fastest) - 0.01, abs(rate - rate.rounded()) < 0.01 {
                picked.append((Int(rate.rounded()), Int(((rate + faster) / 2).rounded(.down))))
            }
            n += 1
        }
        return Array(picked.prefix(NotProtonRow.maxChoices - 1))
    }

    static func text(fastest: Int, steps: Double, grouped: Bool) -> String {
        var lines = ["[\(id)]", NotProtonRow.label("Frame rate cap", grouped: grouped)]
        if grouped { lines.append("group = MacGameFix / Performance") }
        lines += [
            "description = Caps the game's refresh rate to one that matches your display.",
            "section = dev",
            "type = choice",
            "default = 0",
            "choice = 0 = No limit (\(fastest) Hz)",
        ]
        for (rate, value) in choices(fastest: fastest, steps: steps) {
            lines.append("choice = \(value) = \(rate) fps")
        }
        lines += ["tools = notproton-fex*", "tools = notproton-preview*"]
        return lines.joined(separator: "\n") + "\n"
    }

    @discardableResult
    static func keep() -> String? {
        let shown = display()
        return NotProtonRow.keep(name: "frame rate cap", id: id, file: file,
                                 written: "written for a \(shown?.fastest ?? 0) Hz display") { grouped in
            guard let (fastest, steps) = shown else { return .failure(.init(text: "this Mac's display could not be read")) }
            return .success(text(fastest: fastest, steps: steps, grouped: grouped))
        }
    }
}

/// D3DM_SUPPORT_DXR=0 makes D3DMetal say it has no ray tracing. A game that closes, or crashes
/// as it loads a level, where D3DMetal offers ray tracing it cannot do then starts without it:
/// Phantom Blade Zero with DLSS on (D3DMetal's NVAPI offers opacity micromaps it cannot build),
/// played on Preview 41073. The game's own ray tracing settings go away with it. Forza Horizon 6
/// closed with FHE21 at every start once ray tracing was turned on in its Video settings (#282,
/// M5 Pro); its installer switches the row on (fh6-launch-options.pl). The row names those games
/// (4115450, install-pbz-fix.sh; 2483190, install-fh6-fix.sh) as ones it improves, so NotProton
/// offers it there. It is a row for every game, beside the NVIDIA driver row in Graphics and out
/// of the developer section: any D3DMetal game may need it.
enum RayTracingRow {
    static let id = "NOTPROTON_MGF_DXR_OFF"
    static let file = "mgf-dxr.conf"

    static func text(grouped: Bool) -> String {
        var lines = ["[\(id)]", NotProtonRow.label("Ray tracing off", grouped: grouped)]
        if grouped { lines.append("group = MacGameFix / Graphics") }
        lines += [
            "description = The game sees no ray tracing. For a game that closes when ray tracing is offered or turned on: Phantom Blade Zero with DLSS on, Forza Horizon 6",
        ]
        lines += NotProtonRow.games(improves: ["4115450 With DLSS on, the game crashes while a level loads.",
                                               "2483190 With ray tracing turned on, the game closes with FHE21 at every start."])
        lines += [
            "on = 1",
            "env = D3DM_SUPPORT_DXR=0",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    @discardableResult
    static func keep() -> String? {
        NotProtonRow.keep(name: "ray tracing", id: id, file: file, written: "written") { .success(text(grouped: $0)) }
    }
}

/// D3DMetal answers a game's question for the NVIDIA driver (NvAPI) with a version of its own:
/// 576.02 in D3DMetal 4 (CrossOver Preview 41303), 561.09 in D3DMetal 3 and in CrossOver 26.3's
/// D3DMetal 4. A game that wants a newer one asks for a driver update at every start: EA SPORTS
/// FC 27 1.0.143 wants 610.62. The version is a constant in two instructions, each followed by
/// the driver's branch ("r616_41", "r560_88"), and the row writes 99999 (999.99) over both, in
/// memory: one form per version, each found once in the builds named above. A D3DMetal that
/// reports another version needs a form of its own (NotProton reads four in a patch).
///
/// With the row on, FC 27 started with no dialog and reached its menu (NotProton 41303 under
/// Rosetta, 2026-11-26). Wine's own driver version, in the registry, is not this one. The row
/// names FC 27 (4080220, install-fc27-live-editor.sh) as the game it improves.
enum DriverVersionRow {
    static let id = "NOTPROTON_MGF_NVIDIA_DRIVER"
    static let file = "mgf-nvidia-driver.conf"

    static func text(grouped: Bool) -> String {
        var lines = ["[\(id)]", NotProtonRow.label("NVIDIA driver version", grouped: grouped)]
        if grouped { lines.append("group = MacGameFix / Graphics") }
        lines += [
            "description = The game presents a nag about the NVIDIA driver being out of date.",
        ]
        lines += NotProtonRow.games(improves: ["4080220 The game asks you to update your graphics driver every time it starts."])
        lines += [
            "on = 1",
            "tools = notproton-fex-rosetta*",
            "tools = notproton-preview*",
            "patch = D3DMetal/x86_64: 48 c7 42 04 02=9f e1=86 00=01 00 48 b8 72 36 31 36 5f 34 31 | 48 c7 42 04 2d=9f db=86 00=01 00 48 b8 72 35 36 30 5f 38 38",
            "patch = D3DMetal/x86_64: c7 01 02=9f e1=86 00=01 00 48 b8 72 36 31 36 5f 34 31 | c7 01 2d=9f db=86 00=01 00 48 b8 72 35 36 30 5f 38 38",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    @discardableResult
    static func keep() -> String? {
        // An older NotProton refuses a row with a field it does not know: it gets none.
        guard NotProtonRow.knows("patch") else {
            let path = NotProtonRow.folder.appendingPathComponent(file)
            guard FileManager.default.fileExists(atPath: path.path) else { return nil }
            try? FileManager.default.removeItem(at: path)
            return "NVIDIA driver row: taken out, the NotProton in Steam does not read patch"
        }
        return NotProtonRow.keep(name: "NVIDIA driver", id: id, file: file, written: "written") { .success(text(grouped: $0)) }
    }
}

/// The Metal HUD of a recomp: a native port built on Recomp-Framework, which Steam starts through
/// the NightSight Recomp tool (nsr_proton) on the Windows game it installed. NotProton's own Metal
/// HUD row is not shown for a tool that is not NotProton's, so these two rows take its place there.
/// The panel writes the choice into the game's launch options; NSR's launcher sets MTL_HUD_ENABLED
/// and MTL_HUD_ELEMENTS from NOTPROTON_ENV_*, and the port's runtime (Recomp-Framework
/// runtime/boot.c) reads them, from the launch options saved in Steam when the app is started
/// any other way. A port shows the HUD with every element unless told otherwise, so both rows
/// default to that, and picking the default clears the game's line.
enum RecompHUDRows {
    static let enabledID = "NOTPROTON_ENV_MTL_HUD_ENABLED"
    static let enabledFile = "mgf-recomp-hud.conf"
    static let elementsID = "NOTPROTON_ENV_MTL_HUD_ELEMENTS"
    static let elementsFile = "mgf-recomp-hud-elements.conf"
    /// Every element libMTLHud names that a port's runtime shows by default: keep it equal to
    /// `full` in Recomp-Framework's runtime/boot.c.
    static let every = "device,rosetta,layersize,layerscale,refreshrate,memory,thermal,gamemode,fps,"
        + "frameinterval,gputime,presentdelay,metalcpu,shaders,disk,frameintervalgraph,gputimeline"
    static let tool = "nsr_proton"

    private static func head(_ id: String, _ name: String, grouped: Bool) -> [String] {
        ["[\(id)]", NotProtonRow.label(name, grouped: grouped)] + (grouped ? ["group = MacGameFix / Recomp"] : [])
    }

    static func enabledText(grouped: Bool) -> String {
        (head(enabledID, "Metal HUD", grouped: grouped) + [
            "description = Metal's performance overlay over the game.",
            "type = choice",
            "default = 1",
            "choice = 1 = On",
            "choice = 0 = Off",
            "tools = \(tool)",
        ]).joined(separator: "\n") + "\n"
    }

    static func elementsText(grouped: Bool) -> String {
        (head(elementsID, "Metal HUD contents", grouped: grouped) + [
            "description = What the overlay shows when it is on.",
            "type = choice",
            "default = \(every)",
            "choice = \(every) = Everything",
            "choice = fps,frameinterval,gputime,frameintervalgraph,gputimeline = Frame rate and GPU time",
            "choice = fps = Frame rate only",
            "choice = default = Metal's own set",
            "tools = \(tool)",
        ]).joined(separator: "\n") + "\n"
    }

    static func keep() -> [String?] {
        [NotProtonRow.keep(name: "recomp Metal HUD", id: enabledID, file: enabledFile, written: "written") {
             .success(enabledText(grouped: $0))
         },
         NotProtonRow.keep(name: "recomp Metal HUD contents", id: elementsID, file: elementsFile, written: "written") {
             .success(elementsText(grouped: $0))
         }]
    }
}

/// A recomp's Metal shader cache: KosmicKrisp keeps the Metal binaries it compiled from the game's
/// shaders in the port's data folder (Recomp-Framework runtime/vulkan.c), so only the first start
/// compiles them. Detroit: Become Human's first start took 597 s and its second 8.7 s with it, on
/// 2026-12-08. On by default; Off writes RT_METAL_CACHE=0, which only that runtime reads (also from
/// the saved launch options when the app is opened outside Steam), for when
/// a cached shader is suspected of a wrong picture. It is one of the three kinds of row a recomp
/// gets (the user, 2026-12-09: the Metal HUD, the fans and the shaders). A size cap is not
/// offered: 16 GB by default, and a smaller one would only compile again what it drops. Like the
/// Metal HUD rows, NSR's launcher and the panel name it RT_METAL_CACHE for a tool that is not
/// NotProton's.
enum RecompShaderRow {
    static let id = "NOTPROTON_ENV_RT_METAL_CACHE"
    static let file = "mgf-recomp-shaders.conf"

    static func text(grouped: Bool) -> String {
        (["[\(id)]", NotProtonRow.label("Metal shader cache", grouped: grouped)]
            + (grouped ? ["group = MacGameFix / Recomp"] : []) + [
            "description = Keeps the shaders the game compiled, so only its first start compiles them. Off compiles them at every start.",
            "type = choice",
            "default = 1",
            "choice = 1 = On",
            "choice = 0 = Off",
            "tools = \(RecompHUDRows.tool)",
        ]).joined(separator: "\n") + "\n"
    }

    static func keep() -> String? {
        NotProtonRow.keep(name: "recomp shader cache", id: id, file: file, written: "written") { .success(text(grouped: $0)) }
    }
}
