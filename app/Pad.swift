// The DualSense options, per game: the Game Feel tab's side of the Wine modules.
//
// The modules (engine/) read their options from two plain files this writes, so
// what reads them never needs more than key=value lines: pad.conf for every game,
// and pad.d/<Steam app id>.conf for one game, whose lines win. What the user chose
// is kept in pad.json, beside the presets the app ships (pad-presets.json, options
// measured on a title) and what the modules saw each game do, which they write to
// their log and this reads back. A game's options are its own over its preset over
// every game's.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// One set of options. nil leaves an option to what comes under it.
struct PadOptions: Codable, Equatable, Hashable {
    /// A DualSense on Bluetooth shown to games as the same pad on a cable.
    var bluetoothAsCable: Bool?
    /// The Edge's motor power claimed at full, as Sony's library claims it for a
    /// standard DualSense and never for an Edge.
    var fullMotorPower: Bool?
    /// The Edge shown to the game as a standard DualSense.
    var edgeAsDualSense: Bool?
    /// The DualSense or Edge shown to the game as a USB DualShock 4, its reports
    /// translated both ways, for a game whose Sony code knows only the PS4 pad.
    /// A game's own alone: a game whose library knows the DualSense would lose its
    /// haptics and adaptive triggers, so it is never every game's.
    var asDualShock4: Bool?
    /// Shown as a DualShock 4, XInput's rumble on the motors as well: for a game
    /// that shows PlayStation buttons through the DualShock 4 but rumbles only
    /// through XInput. The game's own too: every game's xinput=rumble does not
    /// reach a pad shown as a DualShock 4, which the modules then keep a single
    /// device, as Mortal Kombat 11 was measured.
    var ds4XInputRumble: Bool?
    /// The haptics multiplied, with a soft limit, per pad and per connection: a
    /// pad does not feel the same stream alike on a cable and over Bluetooth.
    var hapticsGainCable: Double?
    var edgeHapticsGainCable: Double?
    var hapticsGainBluetooth: Double?
    var edgeHapticsGainBluetooth: Double?
    /// What XInput gets of the pad: "off"; "rumble", its motors for a game that
    /// reads the pad itself but rumbles through XInput; "pad", the pad itself as
    /// an XInput controller, for a game that reads nothing else.
    var xinput: String?
    /// Over Bluetooth, the game's motor values played on the haptic actuators,
    /// for a game that rumbles and plays no haptics of its own.
    var rumbleHaptics: Bool?
    /// A trigger effect for a game that sets none of its own: "off", or an
    /// effect with an optional strength, "weapon@6" (PadTrigger).
    var triggerR2: String?
    var triggerL2: String?
    /// A second effect for while the other trigger is pressed; "off" keeps the first.
    var triggerR2WithL2: String?
    var triggerL2WithR2: String?
    /// The chosen effect in place of the game's own, on the game's timing: on
    /// while the game's is on, off while it is off. A game that sets none of its
    /// own keeps the chosen one throughout, as without this.
    var triggerR2Replace: Bool?
    var triggerL2Replace: Bool?
    /// How often a Bluetooth pad's input reaches the game: "250", a cable's rate,
    /// or "max", every report the pad sends. A pad whose link is kept awake sends
    /// some 600 a second, and Wine, which carries each to the game on its own,
    /// fell behind with them in Phantom Blade Zero (2026-12-17): the controls
    /// lagged more and more. A pad left to sleep sends about 64, which neither
    /// changes. NotProton's DualSense controllers plugin reads it; a button
    /// change goes at once either way.
    var bluetoothInputRate: String?

    /// What the user starts with: everything the modules do turned on, and the
    /// haptics at the game's own strength on both pads. A game that wants more gets
    /// it from its suggested settings (Spider-Man 2 doubles the Edge's).
    static let firstRun = PadOptions(bluetoothAsCable: true, fullMotorPower: true, edgeAsDualSense: false,
                                     hapticsGainCable: 1, edgeHapticsGainCable: 1,
                                     hapticsGainBluetooth: 1, edgeHapticsGainBluetooth: 1,
                                     xinput: "rumble", rumbleHaptics: false, triggerR2: "off", triggerL2: "off",
                                     triggerR2WithL2: "off", triggerL2WithR2: "off",
                                     triggerR2Replace: false, triggerL2Replace: false, bluetoothInputRate: "250")

    /// These over `base`: each option this one sets, else base's.
    func over(_ base: PadOptions) -> PadOptions {
        PadOptions(bluetoothAsCable: bluetoothAsCable ?? base.bluetoothAsCable,
                   fullMotorPower: fullMotorPower ?? base.fullMotorPower,
                   edgeAsDualSense: edgeAsDualSense ?? base.edgeAsDualSense,
                   asDualShock4: asDualShock4 ?? base.asDualShock4,
                   ds4XInputRumble: ds4XInputRumble ?? base.ds4XInputRumble,
                   hapticsGainCable: hapticsGainCable ?? base.hapticsGainCable,
                   edgeHapticsGainCable: edgeHapticsGainCable ?? base.edgeHapticsGainCable,
                   hapticsGainBluetooth: hapticsGainBluetooth ?? base.hapticsGainBluetooth,
                   edgeHapticsGainBluetooth: edgeHapticsGainBluetooth ?? base.edgeHapticsGainBluetooth,
                   xinput: xinput ?? base.xinput,
                   rumbleHaptics: rumbleHaptics ?? base.rumbleHaptics,
                   triggerR2: triggerR2 ?? base.triggerR2,
                   triggerL2: triggerL2 ?? base.triggerL2,
                   triggerR2WithL2: triggerR2WithL2 ?? base.triggerR2WithL2,
                   triggerL2WithR2: triggerL2WithR2 ?? base.triggerL2WithR2,
                   triggerR2Replace: triggerR2Replace ?? base.triggerR2Replace,
                   triggerL2Replace: triggerL2Replace ?? base.triggerL2Replace,
                   bluetoothInputRate: bluetoothInputRate ?? base.bluetoothInputRate)
    }

    var isEmpty: Bool { self == PadOptions() }

    /// The options of these that differ from `base`.
    func differences(from base: PadOptions) -> PadOptions {
        PadOptions(bluetoothAsCable: bluetoothAsCable == base.bluetoothAsCable ? nil : bluetoothAsCable,
                   fullMotorPower: fullMotorPower == base.fullMotorPower ? nil : fullMotorPower,
                   edgeAsDualSense: edgeAsDualSense == base.edgeAsDualSense ? nil : edgeAsDualSense,
                   asDualShock4: asDualShock4 == base.asDualShock4 ? nil : asDualShock4,
                   ds4XInputRumble: ds4XInputRumble == base.ds4XInputRumble ? nil : ds4XInputRumble,
                   hapticsGainCable: hapticsGainCable == base.hapticsGainCable ? nil : hapticsGainCable,
                   edgeHapticsGainCable: edgeHapticsGainCable == base.edgeHapticsGainCable ? nil : edgeHapticsGainCable,
                   hapticsGainBluetooth: hapticsGainBluetooth == base.hapticsGainBluetooth ? nil : hapticsGainBluetooth,
                   edgeHapticsGainBluetooth: edgeHapticsGainBluetooth == base.edgeHapticsGainBluetooth
                       ? nil : edgeHapticsGainBluetooth,
                   xinput: xinput == base.xinput ? nil : xinput,
                   rumbleHaptics: rumbleHaptics == base.rumbleHaptics ? nil : rumbleHaptics,
                   triggerR2: triggerR2 == base.triggerR2 ? nil : triggerR2,
                   triggerL2: triggerL2 == base.triggerL2 ? nil : triggerL2,
                   triggerR2WithL2: triggerR2WithL2 == base.triggerR2WithL2 ? nil : triggerR2WithL2,
                   triggerL2WithR2: triggerL2WithR2 == base.triggerL2WithR2 ? nil : triggerL2WithR2,
                   triggerR2Replace: triggerR2Replace == base.triggerR2Replace ? nil : triggerR2Replace,
                   triggerL2Replace: triggerL2Replace == base.triggerL2Replace ? nil : triggerL2Replace,
                   bluetoothInputRate: bluetoothInputRate == base.bluetoothInputRate ? nil : bluetoothInputRate)
    }

    /// The lines the modules read, as engine/README.md lists them. Numbers with a
    /// point whatever the language: the modules read them that way. A pad shown as
    /// a DualShock 4 is written with bluetooth=wired whatever the Bluetooth row says:
    /// the modules show the DualShock 4 only for a pad on a cable or shown as wired,
    /// and a Bluetooth pad left as it is would stay a DualSense. Its XInput line is
    /// always written, rumble or off (ds4XInputRumble): the modules take XInput's
    /// rumble for such a pad only from the game's own file, and never make it an
    /// XInput controller. Its edge line is always edge=edge: winebus.so lets pad_as
    /// win over edge=dualsense, but winecoreaudio.so reads edge alone (0012), and
    /// every game's edge=dualsense would name the audio device of a pad shown as a
    /// DualShock 4 a DualSense's. The game's own file is read first, and its first
    /// line with a key wins.
    var lines: [String] {
        var out: [String] = []
        if asDualShock4 == true {
            out.append("bluetooth=wired")
        } else if let v = bluetoothAsCable {
            out.append("bluetooth=" + (v ? "wired" : "off"))
        }
        if let v = fullMotorPower { out.append("motor_power=" + (v ? "full" : "game")) }
        if asDualShock4 == true {
            out.append("edge=edge")
        } else if let v = edgeAsDualSense {
            out.append("edge=" + (v ? "dualsense" : "edge"))
        }
        if let v = asDualShock4 { out.append("pad_as=" + (v ? "dualshock4" : "self")) }
        if let v = hapticsGainCable { out.append("haptics_gain_cable=" + PadOptions.number(v)) }
        if let v = edgeHapticsGainCable { out.append("edge_haptics_gain_cable=" + PadOptions.number(v)) }
        if let v = hapticsGainBluetooth { out.append("haptics_gain_bluetooth=" + PadOptions.number(v)) }
        if let v = edgeHapticsGainBluetooth { out.append("edge_haptics_gain_bluetooth=" + PadOptions.number(v)) }
        if asDualShock4 == true {
            out.append("xinput=" + (ds4XInputRumble == true ? "rumble" : "off"))
        } else if let v = xinput, PadOptions.xinputModes.contains(v) {
            out.append("xinput=" + v)
        }
        if let v = rumbleHaptics { out.append("rumble=" + (v ? "haptics" : "motors")) }
        if let v = triggerR2, PadTrigger(v) != nil { out.append("trigger_r2=" + v) }
        if let v = triggerL2, PadTrigger(v) != nil { out.append("trigger_l2=" + v) }
        if let v = triggerR2WithL2, PadTrigger(v) != nil { out.append("trigger_r2_with_l2=" + v) }
        if let v = triggerL2WithR2, PadTrigger(v) != nil { out.append("trigger_l2_with_r2=" + v) }
        if let v = triggerR2Replace { out.append("trigger_r2_replace=" + (v ? "on" : "off")) }
        if let v = triggerL2Replace { out.append("trigger_l2_replace=" + (v ? "on" : "off")) }
        if let v = bluetoothInputRate, PadOptions.inputRates.contains(v) { out.append("input_rate=" + v) }
        return out
    }

    static let xinputModes = ["off", "rumble", "pad"]
    static let inputRates = ["250", "max"]

    static func number(_ v: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }

    /// In words, for the list: what these options change.
    var summary: [String] {
        var out: [String] = []
        // Shown as a DualShock 4, Bluetooth is a cable and the Edge's identity does not apply: the words would say
        // otherwise.
        let ds4 = asDualShock4 == true
        if let v = bluetoothAsCable, !ds4 { out.append(v ? "Bluetooth as a cable" : "Bluetooth as it is") }
        if let v = fullMotorPower { out.append(v ? "full motor power" : "the game's motor power") }
        if ds4 { out.append("shown as a DualShock 4") } else if asDualShock4 == false { out.append("shown as itself") }
        if let v = edgeAsDualSense, !ds4 { out.append(v ? "Edge shown as a DualSense" : "Edge shown as an Edge") }
        if let v = hapticsGainCable { out.append("DualSense haptics \(PadOptions.times(v)) on a cable") }
        if let v = edgeHapticsGainCable { out.append("Edge haptics \(PadOptions.times(v)) on a cable") }
        if let v = hapticsGainBluetooth { out.append("DualSense haptics \(PadOptions.times(v)) over Bluetooth") }
        if let v = edgeHapticsGainBluetooth { out.append("Edge haptics \(PadOptions.times(v)) over Bluetooth") }
        // Shown as a DualShock 4, XInput carries the game's rumble or nothing (ds4XInputRumble).
        if ds4 {
            out.append(ds4XInputRumble == true ? "XInput's rumble" : "no XInput")
        } else if let v = xinput {
            out.append(v == "pad" ? "an XInput controller" : v == "rumble" ? "XInput's rumble" : "no XInput")
        }
        if let v = rumbleHaptics { out.append(v ? "rumble on the actuators" : "rumble on the motors") }
        if let v = triggerR2, let t = PadTrigger(v) { out.append("R2 \(t.words)") }
        if let v = triggerL2, let t = PadTrigger(v) { out.append("L2 \(t.words)") }
        if let v = triggerR2WithL2, let t = PadTrigger(v), t.effect != "off" { out.append("R2 \(t.words) while L2 is pressed") }
        if let v = triggerL2WithR2, let t = PadTrigger(v), t.effect != "off" { out.append("L2 \(t.words) while R2 is pressed") }
        if let v = triggerR2Replace { out.append(v ? "R2's effect in place of the game's" : "R2's effect only where the game sets none") }
        if let v = triggerL2Replace { out.append(v ? "L2's effect in place of the game's" : "L2's effect only where the game sets none") }
        if let v = bluetoothInputRate {
            out.append(v == "max" ? "Bluetooth input as often as the pad sends it" : "Bluetooth input 250 times a second")
        }
        return out
    }

    static func times(_ v: Double) -> String {
        (v.rounded() == v ? String(Int(v)) : String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), v)) + "×"
    }
}

extension PadOptions {
    private enum CodingKeys: String, CodingKey {
        case bluetoothAsCable, fullMotorPower, edgeAsDualSense, asDualShock4, ds4XInputRumble
        case hapticsGainCable, edgeHapticsGainCable, hapticsGainBluetooth, edgeHapticsGainBluetooth
        case xinput, rumbleHaptics, triggerR2, triggerL2, triggerR2WithL2, triggerL2WithR2
        case triggerR2Replace, triggerL2Replace, bluetoothInputRate
        /// Before the three modes: XInput's rumble on or off.
        case xinputRumble
        /// Before the two connections had their own: one gain per pad, for both.
        case hapticsGain, edgeHapticsGain
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let gain = try c.decodeIfPresent(Double.self, forKey: .hapticsGain)
        let edgeGain = try c.decodeIfPresent(Double.self, forKey: .edgeHapticsGain)
        self.init(bluetoothAsCable: try c.decodeIfPresent(Bool.self, forKey: .bluetoothAsCable),
                  fullMotorPower: try c.decodeIfPresent(Bool.self, forKey: .fullMotorPower),
                  edgeAsDualSense: try c.decodeIfPresent(Bool.self, forKey: .edgeAsDualSense),
                  asDualShock4: try c.decodeIfPresent(Bool.self, forKey: .asDualShock4),
                  ds4XInputRumble: try c.decodeIfPresent(Bool.self, forKey: .ds4XInputRumble),
                  hapticsGainCable: try c.decodeIfPresent(Double.self, forKey: .hapticsGainCable) ?? gain,
                  edgeHapticsGainCable: try c.decodeIfPresent(Double.self, forKey: .edgeHapticsGainCable) ?? edgeGain,
                  hapticsGainBluetooth: try c.decodeIfPresent(Double.self, forKey: .hapticsGainBluetooth) ?? gain,
                  edgeHapticsGainBluetooth: try c.decodeIfPresent(Double.self, forKey: .edgeHapticsGainBluetooth)
                      ?? edgeGain,
                  xinput: try c.decodeIfPresent(String.self, forKey: .xinput)
                      ?? (try c.decodeIfPresent(Bool.self, forKey: .xinputRumble)).map { $0 ? "rumble" : "off" },
                  rumbleHaptics: try c.decodeIfPresent(Bool.self, forKey: .rumbleHaptics),
                  triggerR2: try c.decodeIfPresent(String.self, forKey: .triggerR2),
                  triggerL2: try c.decodeIfPresent(String.self, forKey: .triggerL2),
                  triggerR2WithL2: try c.decodeIfPresent(String.self, forKey: .triggerR2WithL2),
                  triggerL2WithR2: try c.decodeIfPresent(String.self, forKey: .triggerL2WithR2),
                  triggerR2Replace: try c.decodeIfPresent(Bool.self, forKey: .triggerR2Replace),
                  triggerL2Replace: try c.decodeIfPresent(Bool.self, forKey: .triggerL2Replace),
                  bluetoothInputRate: try c.decodeIfPresent(String.self, forKey: .bluetoothInputRate))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(bluetoothAsCable, forKey: .bluetoothAsCable)
        try c.encodeIfPresent(fullMotorPower, forKey: .fullMotorPower)
        try c.encodeIfPresent(edgeAsDualSense, forKey: .edgeAsDualSense)
        try c.encodeIfPresent(asDualShock4, forKey: .asDualShock4)
        try c.encodeIfPresent(ds4XInputRumble, forKey: .ds4XInputRumble)
        try c.encodeIfPresent(hapticsGainCable, forKey: .hapticsGainCable)
        try c.encodeIfPresent(edgeHapticsGainCable, forKey: .edgeHapticsGainCable)
        try c.encodeIfPresent(hapticsGainBluetooth, forKey: .hapticsGainBluetooth)
        try c.encodeIfPresent(edgeHapticsGainBluetooth, forKey: .edgeHapticsGainBluetooth)
        try c.encodeIfPresent(xinput, forKey: .xinput)
        try c.encodeIfPresent(rumbleHaptics, forKey: .rumbleHaptics)
        try c.encodeIfPresent(triggerR2, forKey: .triggerR2)
        try c.encodeIfPresent(triggerL2, forKey: .triggerL2)
        try c.encodeIfPresent(triggerR2WithL2, forKey: .triggerR2WithL2)
        try c.encodeIfPresent(triggerL2WithR2, forKey: .triggerL2WithR2)
        try c.encodeIfPresent(triggerR2Replace, forKey: .triggerR2Replace)
        try c.encodeIfPresent(triggerL2Replace, forKey: .triggerL2Replace)
        try c.encodeIfPresent(bluetoothInputRate, forKey: .bluetoothInputRate)
    }
}

/// A trigger effect as the modules read it: "off", or an effect with an
/// optional strength from 1 to 8, "weapon@6". The effects are the layouts
/// NotProton's controller bridge wrote (engine/patches 0006 says each).
struct PadTrigger: Equatable {
    static let effects = ["off", "resist", "weapon", "slope", "vibrate", "rumble", "recoil"]
    var effect: String
    /// 0 for the effect's own default.
    var strength: Int

    init(effect: String, strength: Int = 0) {
        self.effect = effect
        self.strength = effect == "off" ? 0 : strength
    }

    init?(_ spec: String) {
        let parts = spec.split(separator: "@", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 2, PadTrigger.effects.contains(parts[0]) else { return nil }
        var strength = 0
        if parts.count == 2 {
            guard parts[0] != "off", let n = Int(parts[1]), (1...8).contains(n) else { return nil }
            strength = n
        }
        self.init(effect: parts[0], strength: strength)
    }

    var spec: String { strength > 0 ? "\(effect)@\(strength)" : effect }

    var words: String {
        switch effect {
        case "off": return "free"
        case "rumble": return "rumbles with the motor" + (strength > 0 ? " up to \(strength)" : "")
        case "recoil": return "kicks back with the motor" + (strength > 0 ? " up to \(strength)" : "")
        default: return effect + (strength > 0 ? " at \(strength)" : "")
        }
    }
}

/// What the modules saw a game do, from their log.
enum PadSeen: String, Codable, CaseIterable, Comparable {
    case haptics, motors, xinput, triggers, power, bluetooth

    var label: String {
        switch self {
        case .haptics: return "haptics as audio"
        case .motors: return "rumble motors"
        case .xinput: return "rumble through XInput"
        case .triggers: return "trigger effects"
        case .power: return "sets the motor power"
        case .bluetooth: return "played over Bluetooth"
        }
    }

    static func < (a: PadSeen, b: PadSeen) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }

    /// The kind a log line says, if it says one.
    static func of(_ text: String) -> PadSeen? {
        if text.contains("observed: the game plays haptics on the Bluetooth") { return .haptics }
        if text.contains("observed: the game opens the wired") { return .haptics }
        if text.contains("observed: the game rumbles") && text.contains("through XInput") { return .xinput }
        if text.contains("observed: the game rumbles") { return .motors }
        if text.contains("observed: the game sets trigger effects") { return .triggers }
        if text.contains("observed: the game sets its own") { return .triggers }
        if text.contains("observed: the game claims the") { return .power }
        if text.contains("is shown as wired") { return .bluetooth }
        return nil
    }
}

/// A preset the app ships: options measured on a title.
struct PadPreset: Codable, Equatable {
    let title: String
    let options: PadOptions
    let measured: String
}

enum PadPresets {
    static func load(from bundle: URL? = Bundle.main.resourceURL) -> [String: PadPreset] {
        struct File: Codable { let games: [String: PadPreset] }
        guard let url = bundle?.appendingPathComponent("pad-presets.json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [:] }
        return file.games
    }
}

/// One game the user has, or once had, options or observations for.
struct PadGame: Codable, Equatable {
    var name: String
    /// The user's own, over the preset.
    var options = PadOptions()
    /// When each thing was last seen.
    var seen: [PadSeen: Date] = [:]
    /// Whether Steam's store lists the game as supporting the DualSense
    /// (category 57); nil until asked. See PadStore.rule.
    var dualSense: Bool?
    /// The store was asked and knows no such app, so it is not asked again.
    var storeUnknown = false
    /// The modules' diagnostics for this game alone, for a report.
    var diagnose = false

    init(name: String) { self.name = name }

    var isEmpty: Bool { options.isEmpty && seen.isEmpty && dualSense == nil && !storeUnknown && !diagnose }

    private enum CodingKeys: String, CodingKey { case name, options, seen, dualSense, storeUnknown, diagnose }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        options = try c.decodeIfPresent(PadOptions.self, forKey: .options) ?? PadOptions()
        let raw = try c.decodeIfPresent([String: Date].self, forKey: .seen) ?? [:]
        seen = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in PadSeen(rawValue: k).map { ($0, v) } })
        dualSense = try c.decodeIfPresent(Bool.self, forKey: .dualSense)
        storeUnknown = try c.decodeIfPresent(Bool.self, forKey: .storeUnknown) ?? false
        diagnose = try c.decodeIfPresent(Bool.self, forKey: .diagnose) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        if !options.isEmpty { try c.encode(options, forKey: .options) }
        if !seen.isEmpty {
            try c.encode(Dictionary(uniqueKeysWithValues: seen.map { ($0.key.rawValue, $0.value) }), forKey: .seen)
        }
        try c.encodeIfPresent(dualSense, forKey: .dualSense)
        if storeUnknown { try c.encode(true, forKey: .storeUnknown) }
        if diagnose { try c.encode(true, forKey: .diagnose) }
    }
}

/// What Steam's store says of a game, from its public endpoint, or from a folder
/// of saved answers (<app id>.json) when MACGAMEFIX_STORE_DIR names one, for the
/// tests.
enum SteamStore {
    enum Answer { case yes, no, unknownApp }

    /// Whether the store lists the game as supporting the DualSense (category
    /// 57), or knows no such app; nil when it does not answer.
    static func dualSense(_ appid: String) async -> Answer? {
        guard appid.allSatisfy(\.isNumber) else { return .unknownApp }
        let data: Data
        if let dir = ProcessInfo.processInfo.environment["MACGAMEFIX_STORE_DIR"] {
            guard let d = try? Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent("\(appid).json"))
            else { return .unknownApp }
            data = d
        } else {
            guard let url = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(appid)&filters=categories")
            else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            guard let (d, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            data = d
        }
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entry = top[appid] as? [String: Any] else { return nil }
        guard entry["success"] as? Bool == true else { return .unknownApp }
        let categories = ((entry["data"] as? [String: Any])?["categories"] as? [[String: Any]]) ?? []
        return categories.contains { ($0["id"] as? Int) == 57 } ? .yes : .no
    }
}

/// A Steam game on this Mac, or a game outside Steam the user added to it.
struct InstalledGame: Hashable, Identifiable {
    let appid: String
    let name: String
    /// Added to Steam as a non-Steam game: appid is the game id Steam gives it.
    var nonSteam = false
    var id: String { appid }
}

enum SteamGames {
    /// Steamworks' redistributables and such, which are not games.
    static let notGames: Set<String> = ["228980"]

    /// Every app the Steam libraries hold, by its appmanifest, and every game
    /// outside Steam the user added to it, by name.
    static func installed(extra: [URL] = []) -> [InstalledGame] {
        var found: [String: InstalledGame] = [:]
        for game in SteamShortcuts.all() { found[game.appid] = game }
        for common in Libraries.all(extra: extra) {
            let steamapps = common.deletingLastPathComponent()
            let files = (try? FileManager.default.contentsOfDirectory(at: steamapps, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.lastPathComponent.hasPrefix("appmanifest_") && file.pathExtension == "acf" {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let fields = manifest(text)
                guard let appid = fields["appid"], let name = fields["name"], !notGames.contains(appid) else { continue }
                found[appid] = InstalledGame(appid: appid, name: name)
            }
        }
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// How a report or an issue names a game: its Steam app id, or what it is
    /// when it is a game outside Steam.
    static func label(_ appid: String) -> String {
        SteamShortcuts.isGameID(appid) ? "a non-Steam game added to Steam, game id \(appid)" : "Steam app \(appid)"
    }

    /// The top-level "key" "value" pairs of an appmanifest.
    static func manifest(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
            guard parts.count >= 5 else { continue }
            let key = String(parts[1]).lowercased()
            if fields[key] == nil { fields[key] = String(parts[3]) }
        }
        return fields
    }
}

/// The games outside Steam the user added to Steam ("Add a Non-Steam Game"), from
/// each account's config/shortcuts.vdf. Steam starts one with SteamGameId set to
/// the shortcut's game id, (app id << 32) | 0x02000000, and that is the id the
/// modules log and read pad.d/<id>.conf by (measured 2026-11-13: FC 27, app id
/// 4227251710, logged as game=18155907846443630592).
enum SteamShortcuts {
    static func all() -> [InstalledGame] {
        let userdata = Paths.home.appendingPathComponent("Library/Application Support/Steam/userdata")
        var found: [String: InstalledGame] = [:]
        for user in ((try? FileManager.default.contentsOfDirectory(atPath: userdata.path)) ?? []).sorted() {
            let file = userdata.appendingPathComponent(user).appendingPathComponent("config/shortcuts.vdf")
            guard let data = try? Data(contentsOf: file) else { continue }
            for game in games(in: data) where found[game.appid] == nil { found[game.appid] = game }
        }
        return Array(found.values)
    }

    static func gameID(_ appid: UInt32) -> String { String((UInt64(appid) << 32) | 0x0200_0000) }

    /// Whether an id is a shortcut's game id rather than a Steam app id.
    static func isGameID(_ id: String) -> Bool {
        guard let n = UInt64(id), n > UInt64(UInt32.max) else { return false }
        return n & 0xFFFF_FFFF == 0x0200_0000
    }

    /// Each shortcut of a binary shortcuts.vdf with an app id and a name.
    static func games(in data: Data) -> [InstalledGame] {
        let bytes = [UInt8](data)
        var i = 0
        func cstring() -> String? {
            guard let end = bytes[i...].firstIndex(of: 0) else { return nil }
            let s = String(decoding: bytes[i..<end], as: UTF8.self)
            i = end + 1
            return s
        }
        // A map's fields, by key in lower case; a nested map's own fields are
        // gathered in maps, by its key, for the shortcuts under "shortcuts".
        func map(depth: Int) -> (fields: [String: Any], maps: [[String: Any]])? {
            var fields: [String: Any] = [:], maps: [[String: Any]] = []
            while i < bytes.count {
                let type = bytes[i]; i += 1
                if type == 0x08 { return (fields, maps) }
                guard let key = cstring()?.lowercased() else { return nil }
                switch type {
                case 0x00:
                    guard depth < 8, let inner = map(depth: depth + 1) else { return nil }
                    maps.append(inner.fields)
                    if key == "shortcuts" { return (fields, inner.maps) }
                case 0x01:
                    guard let value = cstring() else { return nil }
                    fields[key] = value
                case 0x02:
                    guard i + 4 <= bytes.count else { return nil }
                    fields[key] = UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
                    i += 4
                default:
                    return nil
                }
            }
            return (fields, maps)
        }
        guard let top = map(depth: 0) else { return [] }
        return top.maps.compactMap { entry in
            guard let appid = entry["appid"] as? UInt32, appid != 0,
                  let name = (entry["appname"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty
            else { return nil }
            return InstalledGame(appid: gameID(appid), name: name, nonSteam: true)
        }
    }
}

/// A game outside Steam added to Steam, as its "Add a Non-Steam Game" does: an entry in each
/// account's shortcuts.vdf. For a native port whose own installer does not add it (NightSight's
/// installers do, BioShock Infinite's build does not), so the port is started from Steam's
/// library with the overlay and its playtime.
///
/// The entry has the fields Steam writes, in the order it writes them, as the one NightSight's
/// DOOM installer left on a Mac (read on 2026-11-28): the app's path in quotes as Exe, its folder
/// in quotes as StartDir, an icon, and a tag. The file is binary: a map "shortcuts" of maps
/// "0", "1", ...; the new entry's bytes go in before the two bytes that end that map and the
/// file, and nothing else in the file is touched. A file that does not read as that is refused.
/// Steam rewrites the file when it quits, so nothing is written while it runs, and the file as
/// it was is kept once beside it (shortcuts.vdf.mgf-backup).
extension SteamShortcuts {
    struct Failure: Error { let text: String }

    /// Each Steam account's shortcuts.vdf, there or not.
    static var files: [URL] {
        let userdata = Paths.home.appendingPathComponent("Library/Application Support/Steam/userdata")
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: userdata.path)) ?? []).sorted()
            .filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
            .map { userdata.appendingPathComponent($0).appendingPathComponent("config") }
            .filter { fm.fileExists(atPath: $0.path) }
            .map { $0.appendingPathComponent("shortcuts.vdf") }
    }

    /// How a shortcuts.vdf is laid out: how many shortcuts, each one's Exe without its quotes and
    /// its app id, and where the byte that ends the "shortcuts" map is. nil when it does not read
    /// as one.
    static func layout(_ bytes: [UInt8]) -> (count: Int, exes: [String], ids: [String: UInt32], end: Int)? {
        var i = 0
        func cstring() -> String? {
            guard i < bytes.count, let end = bytes[i...].firstIndex(of: 0) else { return nil }
            let s = String(decoding: bytes[i..<end], as: UTF8.self)
            i = end + 1
            return s
        }
        // One map's fields to its end; the Exe and the app id of the map itself, when it has them.
        func skip(depth: Int) -> (ok: Bool, exe: String?, appid: UInt32?) {
            var exe: String?, appid: UInt32?
            while i < bytes.count {
                let type = bytes[i]; i += 1
                if type == 0x08 { return (true, exe, appid) }
                guard let key = cstring() else { return (false, nil, nil) }
                switch type {
                case 0x00:
                    guard depth < 8, skip(depth: depth + 1).ok else { return (false, nil, nil) }
                case 0x01:
                    guard let value = cstring() else { return (false, nil, nil) }
                    if key.lowercased() == "exe" { exe = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
                case 0x02:
                    guard i + 4 <= bytes.count else { return (false, nil, nil) }
                    if key.lowercased() == "appid" {
                        appid = UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
                    }
                    i += 4
                default:
                    return (false, nil, nil)
                }
            }
            return (false, nil, nil)
        }
        guard bytes.first == 0x00 else { return nil }
        i = 1
        guard cstring()?.lowercased() == "shortcuts" else { return nil }
        var exes: [String] = [], ids: [String: UInt32] = [:], count = 0
        while i < bytes.count {
            let type = bytes[i]
            if type == 0x08 {
                // The map's end, then the file's, and nothing after.
                guard i + 2 == bytes.count, bytes[i + 1] == 0x08 else { return nil }
                return (count, exes, ids, i)
            }
            guard type == 0x00 else { return nil }
            i += 1
            guard cstring() != nil else { return nil }
            let entry = skip(depth: 1)
            guard entry.ok else { return nil }
            count += 1
            if let exe = entry.exe {
                exes.append(exe)
                if let appid = entry.appid, appid != 0, ids[exe] == nil { ids[exe] = appid }
            }
        }
        return nil
    }

    /// The address that starts the application through Steam, where some account's library has it
    /// as a non-Steam game: Steam's own way to run one, with its overlay and its playtime.
    static func run(app: URL) -> URL? {
        for file in files {
            guard let data = try? Data(contentsOf: file), let found = layout([UInt8](data)),
                  let appid = found.ids[app.path] else { continue }
            return URL(string: "steam://rungameid/\(gameID(appid))")
        }
        return nil
    }

    /// Whether some account's Steam library has the application as a non-Steam game.
    static func has(app: URL) -> Bool {
        files.contains { file in
            guard let data = try? Data(contentsOf: file), let found = layout([UInt8](data)) else { return false }
            return found.exes.contains(app.path)
        }
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }

    /// One shortcut's bytes: the map "<index>" with the fields Steam writes.
    static func entry(index: Int, name: String, app: URL, icon: String, tag: String) -> [UInt8] {
        var out: [UInt8] = []
        func text(_ s: String) { out += Array(s.utf8) + [0] }
        func string(_ key: String, _ value: String) { out.append(0x01); text(key); text(value) }
        func number(_ key: String, _ value: UInt32) {
            out.append(0x02); text(key)
            out += [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 24 & 0xFF)]
        }
        let exe = "\"\(app.path)\""
        out.append(0x00); text(String(index))
        // The id Steam gives a shortcut it adds: the CRC-32 of its Exe and its name, with the top bit set.
        number("appid", crc32(Array((exe + name).utf8)) | 0x8000_0000)
        string("AppName", name)
        string("Exe", exe)
        string("StartDir", "\"\(app.deletingLastPathComponent().path)\"")
        string("icon", icon)
        string("ShortcutPath", "")
        string("LaunchOptions", "")
        number("IsHidden", 0)
        number("AllowDesktopConfig", 1)
        number("AllowOverlay", 1)
        number("OpenVR", 0)
        number("Devkit", 0)
        string("DevkitGameID", "")
        number("DevkitOverrideAppID", 0)
        number("LastPlayTime", 0)
        string("FlatpakAppID", "")
        out.append(0x00); text("tags"); string("0", tag); out.append(0x08)
        out.append(0x08)
        return out
    }

    /// The application's own icon file, for the shortcut; "" when it names none.
    static func icon(of app: URL) -> String {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              var name = info["CFBundleIconFile"] as? String, !name.isEmpty else { return "" }
        if (name as NSString).pathExtension.isEmpty { name += ".icns" }
        let file = app.appendingPathComponent("Contents/Resources").appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: file.path) ? file.path : ""
    }

    /// The application added to every Steam account's library that does not have it. How many
    /// accounts it was added to (0 when all had it), or why nothing was written.
    static func add(name: String, app: URL, tag: String = "MacGameFix") -> Result<Int, Failure> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: app.path) else { return .failure(Failure(text: "\(app.lastPathComponent) is not there.")) }
        guard !files.isEmpty else { return .failure(Failure(text: "Steam has no account on this Mac yet: start Steam and sign in once.")) }
        if NotProtonHost.open().contains("Steam") {
            return .failure(Failure(text: "Steam is open. Quit it, then add the game: Steam writes its list of non-Steam games when it quits. Nothing was changed."))
        }
        // Every file read and checked before any is written.
        var writes: [(file: URL, bytes: [UInt8], had: Bool)] = []
        for file in files {
            if let data = try? Data(contentsOf: file) {
                let bytes = [UInt8](data)
                guard let found = layout(bytes) else {
                    return .failure(Failure(text: "\(file.path) does not read as Steam's list of non-Steam games. Nothing was changed."))
                }
                if found.exes.contains(app.path) { continue }
                let new = entry(index: found.count, name: name, app: app, icon: icon(of: app), tag: tag)
                writes.append((file, Array(bytes[..<found.end]) + new + Array(bytes[found.end...]), true))
            } else {
                let head: [UInt8] = [0x00] + Array("shortcuts".utf8) + [0x00]
                writes.append((file, head + entry(index: 0, name: name, app: app, icon: icon(of: app), tag: tag) + [0x08, 0x08], false))
            }
        }
        for write in writes {
            let backup = write.file.appendingPathExtension("mgf-backup")
            if write.had && !fm.fileExists(atPath: backup.path) { try? fm.copyItem(at: write.file, to: backup) }
            do { try Data(write.bytes).write(to: write.file, options: .atomic) }
            catch { return .failure(Failure(text: "\(write.file.path): \(error.localizedDescription)")) }
        }
        return .success(writes.count)
    }
}

/// Everything the Game Feel tab keeps, in pad.json.
struct PadStore: Codable, Equatable {
    var defaults = PadOptions.firstRun
    /// The modules add what a game writes to the pad, and a level meter, to their log.
    var diagnostics = false
    var games: [String: PadGame] = [:]
    /// How far the modules' log has been read, and which log that was.
    var logRead: UInt64 = 0
    var logInode: UInt64 = 0

    static var file: URL { Paths.support.appendingPathComponent("pad.json") }
    static var config: URL { Paths.support.appendingPathComponent("pad.conf") }
    static var perGame: URL { Paths.support.appendingPathComponent("pad.d") }
    /// The modules' log, beside the pads' sockets.
    static var log: URL {
        if let path = ProcessInfo.processInfo.environment["MACGAMEFIX_PAD_LOG"] { return URL(fileURLWithPath: path) }
        return URL(fileURLWithPath: "/tmp/macgamefix-\(getuid())/pad.log")
    }

    static var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaults = try c.decodeIfPresent(PadOptions.self, forKey: .defaults)?.over(.firstRun) ?? .firstRun
        // A game's own alone (PadOptions.asDualShock4), even if pad.json was edited by hand.
        defaults.asDualShock4 = nil
        defaults.ds4XInputRumble = nil
        diagnostics = try c.decodeIfPresent(Bool.self, forKey: .diagnostics) ?? false
        games = try c.decodeIfPresent([String: PadGame].self, forKey: .games) ?? [:]
        logRead = try c.decodeIfPresent(UInt64.self, forKey: .logRead) ?? 0
        logInode = try c.decodeIfPresent(UInt64.self, forKey: .logInode) ?? 0
    }

    static func load() -> PadStore {
        guard let data = try? Data(contentsOf: file),
              let store = try? JSONDecoder().decode(PadStore.self, from: data) else { return PadStore() }
        return store
    }

    func save() {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) { try? data.write(to: PadStore.file, options: .atomic) }
    }

    /// What a game gets without options of its own: its preset, over what the
    /// store says of it, over every game's. A game the store does not list as
    /// supporting the DualSense reads XInput, and gets the pad as an XInput
    /// controller; one it does list speaks Sony and keeps every game's (XInput's
    /// rumble on the motors). A preset is a measured exception.
    func base(_ appid: String, presets: [String: PadPreset]) -> PadOptions {
        (presets[appid]?.options ?? PadOptions()).over(PadStore.rule(games[appid]?.dualSense)).over(defaults)
    }

    static func rule(_ dualSense: Bool?) -> PadOptions {
        dualSense == false ? PadOptions(xinput: "pad") : PadOptions()
    }

    /// What a game gets: its own options over its base.
    func effective(_ appid: String, presets: [String: PadPreset]) -> PadOptions {
        (games[appid]?.options ?? PadOptions()).over(base(appid, presets: presets))
    }

    /// Asks the store about each installed game it has not answered for yet.
    /// Returns whether anything was learned.
    mutating func learnStore(_ installed: [InstalledGame]) async -> Bool {
        var learned = false
        // A game outside Steam has no store page to ask.
        for game in installed where !game.nonSteam && games[game.appid]?.dualSense == nil && games[game.appid]?.storeUnknown != true {
            // No answer: the network is down or the store is busy; ask again next time.
            guard let answer = await SteamStore.dualSense(game.appid) else { break }
            var entry = games[game.appid] ?? PadGame(name: game.name)
            if answer == .unknownApp { entry.storeUnknown = true } else { entry.dualSense = answer == .yes }
            games[game.appid] = entry
            learned = true
        }
        return learned
    }

    /// pad.conf for every game, and pad.d/<app id>.conf for each game whose
    /// options differ from every game's; a file no game needs any more goes.
    func writeConfig(presets: [String: PadPreset]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: PadStore.perGame, withIntermediateDirectories: true)
        let header = "# Written by MacGameFix (Game Feel); read by its Wine modules. Edit it there.\n"
        let common = defaults.lines + (diagnostics ? ["diagnostics=on"] : [])
        try? (header + common.joined(separator: "\n") + "\n").write(to: PadStore.config, atomically: true, encoding: .utf8)
        var wanted: Set<String> = []
        for appid in Set(games.keys).union(presets.keys) {
            let own = effective(appid, presets: presets).differences(from: defaults)
            let diagnose = games[appid]?.diagnose == true && !diagnostics
            guard !own.isEmpty || diagnose else { continue }
            let name = games[appid]?.name ?? presets[appid]?.title ?? appid
            let text = header + "# \(name)\n" + (own.lines + (diagnose ? ["diagnostics=on"] : [])).joined(separator: "\n") + "\n"
            try? text.write(to: PadStore.perGame.appendingPathComponent("\(appid).conf"), atomically: true, encoding: .utf8)
            wanted.insert("\(appid).conf")
        }
        for file in (try? fm.contentsOfDirectory(atPath: PadStore.perGame.path)) ?? []
        where file.hasSuffix(".conf") && !wanted.contains(file) {
            try? fm.removeItem(at: PadStore.perGame.appendingPathComponent(file))
        }
    }

    /// Reads what the modules logged since the last read: which game did what.
    /// Returns whether anything new was learned. Lines name the game as
    /// game=<app id>; a line without one says nothing about a game.
    @discardableResult
    mutating func absorbLog(names lookup: () -> [String: String] = { [:] }, now: Date = Date()) -> Bool {
        let path = PadStore.log.path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        // A new log (after a restart, /tmp is emptied) or a shorter one starts over.
        if inode != logInode || size < logRead { logRead = 0; logInode = inode }
        guard size > logRead else { return false }
        try? handle.seek(toOffset: logRead)
        let data = handle.readDataToEndOfFile()
        // Only whole lines; the rest is read next time.
        guard let last = data.lastIndex(of: 0x0A) else { return false }
        logRead += UInt64(last + 1)
        var learned = false
        var names: [String: String]?
        for line in String(decoding: data[..<last], as: UTF8.self).split(separator: "\n") {
            guard let range = line.range(of: " game="), let kind = PadSeen.of(String(line)) else { continue }
            let appid = String(line[range.upperBound...].prefix { $0.isNumber })
            guard !appid.isEmpty else { continue }
            if games[appid] == nil || games[appid]?.name == appid, names == nil { names = lookup() }
            var game = games[appid] ?? PadGame(name: names?[appid] ?? appid)
            if game.name == appid, let name = names?[appid] { game.name = name }
            game.seen[kind] = now
            games[appid] = game
            learned = true
        }
        return learned
    }

    /// What can be shared: each game the user set apart or the modules saw, by
    /// app id and name, with the options it plays with and what it was seen to do.
    /// Nothing of this Mac's paths or accounts.
    func export(presets: [String: PadPreset], now: Date = Date()) -> Data {
        struct Entry: Codable {
            let appid: String
            let name: String
            let options: PadOptions
            let seen: [PadSeen]
            let preset: String?
        }
        struct File: Codable {
            let format: String
            let version: Int
            let exported: Date
            let every: PadOptions
            let games: [Entry]
        }
        let entries = games.keys.sorted().compactMap { appid -> Entry? in
            guard let game = games[appid] else { return nil }
            let own = effective(appid, presets: presets).differences(from: defaults)
            guard !own.isEmpty || !game.seen.isEmpty else { return nil }
            return Entry(appid: appid, name: game.name, options: own, seen: game.seen.keys.sorted(),
                         preset: presets[appid]?.measured)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(File(format: "macgamefix-pad", version: 1, exported: now, every: defaults,
                                         games: entries))) ?? Data()
    }
}

// MARK: - A report for an issue

extension PadStore {
    /// One game's report, for an issue: MacGameFix and macOS, the game and what
    /// the store says of it, the Wine modules in each CrossOver by name, the
    /// settings it gets, and what the modules logged for it. The home folder is
    /// written ~, and nothing names another game.
    func report(appid: String, name: String, presets: [String: PadPreset],
                engines: [(name: String, build: String, state: String)], now: Date = Date()) -> String {
        func shell(_ args: [String]) -> String {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: args[0])
            p.arguments = Array(args.dropFirst())
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return "" }
            p.waitUntilExit()
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let stamp = ISO8601DateFormatter().string(from: now)
        var out = "# MacGameFix report: \(name)\n\n"
        out += "- Made: \(stamp)\n"
        out += "- MacGameFix \(Catalog.appVersion); macOS \(ProcessInfo.processInfo.operatingSystemVersionString); "
            + "\(shell(["/usr/sbin/sysctl", "-n", "hw.model"]))\n"
        out += "- Game: \(name), \(SteamGames.label(appid))\n"
        switch games[appid]?.dualSense {
        case true?: out += "- Steam store: lists the DualSense (category 57)\n"
        case false?: out += "- Steam store: does not list the DualSense\n"
        case nil: out += "- Steam store: not asked\n"
        }
        let seen = (games[appid]?.seen.keys.sorted() ?? []).map(\.label)
        if !seen.isEmpty { out += "- Seen: " + seen.joined(separator: ", ") + "\n" }
        out += "\n## Wine modules\n\n"
        out += engines.isEmpty ? "None found.\n" : engines.map { "- \($0.name) (\($0.build)): \($0.state)" }.joined(separator: "\n") + "\n"
        out += "\n## Settings\n\nEvery game:\n\n```\n" + defaults.lines.joined(separator: "\n") + "\n```\n\n"
        let own = effective(appid, presets: presets).differences(from: defaults).lines
        out += "This game's own, suggested or by the store's rule:\n\n```\n"
            + (own.isEmpty ? "(none)" : own.joined(separator: "\n")) + "\n```\n"
        let log = (try? String(contentsOf: PadStore.log, encoding: .utf8)) ?? ""
        var lines = log.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            .filter { $0.contains(" game=\(appid) ") }
        var note = ""
        if lines.isEmpty {
            // A CrossOver bottle gives the modules no game id: the latest lines without one.
            lines = log.split(separator: "\n").map(String.init).filter { $0.contains(" game=- ") }
            note = "No line names this game (a CrossOver bottle gives none): the latest lines without a game.\n\n"
        }
        out += "\n## The modules' log\n\n" + note + "```\n" + lines.suffix(600).joined(separator: "\n") + "\n```\n"
        for home in [Paths.home.path, NSHomeDirectory()] where home.count > 1 {
            out = out.replacingOccurrences(of: home, with: "~")
        }
        return out
    }
}

// MARK: - A new issue, filled in

enum Issue {
    /// A new issue on GitHub with one of the repository's forms, the given fields
    /// filled in by their ids.
    static func new(template: String, _ fields: KeyValuePairs<String, String>) -> URL? {
        new(template: template, fields: fields.map { ($0.key, $0.value) })
    }

    /// The same, from fields gathered as they are known, so one left unset is not sent.
    static func new(template: String, fields: [(String, String)]) -> URL? {
        var issue = URLComponents(string: "https://github.com/MathiasKowoll/MacGameFix/issues/new")!
        issue.queryItems = [URLQueryItem(name: "template", value: template)]
            + fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents leaves a plus as it is, and GitHub reads it as a space ("1.5+2.5").
        issue.percentEncodedQuery = issue.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return issue.url
    }
}

extension PadStore {
    /// The settings form for a game, with the game and every option it gets, as
    /// the modules read them.
    func shareIssue(appid: String, name: String, presets: [String: PadPreset]) -> URL? {
        Issue.new(template: "game-feel-settings.yml",
                  ["title": "[Settings] \(name)",
                   "game": "\(name) (\(SteamGames.label(appid)))",
                   "settings": effective(appid, presets: presets).lines.joined(separator: "\n")])
    }

    /// The form for a game that vibrates, one test of the list of games played for
    /// vibration: the game, the pad, the connection and the identity its latest session
    /// had, what the modules saw it do, the library its folder shows (padLibrary), and every
    /// option it gets.
    func vibratesIssue(appid: String, name: String, presets: [String: PadPreset], library: String?,
                       log: String) -> URL? {
        let session = PadSession(appid: appid, log: log)
        let seen = (games[appid]?.seen.keys.sorted() ?? []).map(\.label)
        let title = (["[Vibrates] \(name)"]
                     + [session.controller, session.connection, session.shownAs.map { "shown as a \($0)" }]
                        .compactMap { $0 })
            .joined(separator: " · ")
        return Issue.new(template: "vibration-works.yml",
                         ["title": title,
                          "game": "\(name) (\(SteamGames.label(appid)))",
                          "controller": session.controller ?? "",
                          "connection": session.connection ?? "",
                          "shown-as": session.shownAs ?? "",
                          "seen": seen.joined(separator: "\n"),
                          "library": library ?? "",
                          "settings": effective(appid, presets: presets).lines.joined(separator: "\n")])
    }
}

/// The pad, the connection and the identity a game's latest session had, from the
/// modules' log: the lines of the last process that named the game. Each is nil unless
/// that session saw exactly one, so a report with two pads or two connections leaves them
/// to the player.
struct PadSession {
    var controller: String?
    var connection: String?
    /// What the game was shown instead of the pad, as the list of games played for
    /// vibration names it: "DualShock 4" or "DualSense", from the modules' "DualSense Edge
    /// (shown as a DualShock 4)" (0013) or "... (shown as a DualSense)" (0004, 0005). It is
    /// one pad's, so nil with the controller too; nil for a pad shown as itself.
    var shownAs: String?

    init(appid: String, log: String) {
        let lines = log.split(separator: "\n").map(String.init).filter { $0.contains(" game=\(appid) ") }
        func pid(_ line: String) -> Substring? { line.split(separator: " ").dropFirst().first }
        guard let last = lines.last.flatMap(pid) else { return }
        var pads = Set<String>(), links = Set<String>(), shown = Set<String>()
        for line in lines where pid(line) == last {
            if line.contains("DualSense Edge") { pads.insert("DualSense Edge") } else if line.contains("DualSense") { pads.insert("DualSense") }
            if line.contains("the Bluetooth DualSense") { links.insert("Bluetooth") }
            if line.contains("the wired DualSense") { links.insert("Cable") }
            if line.contains("(shown as a DualShock 4)") { shown.insert("DualShock 4") }
            if line.contains("(shown as a DualSense)") { shown.insert("DualSense") }
        }
        if pads.count == 1 { controller = pads.first }
        if links.count == 1 { connection = links.first }
        if shown.count == 1, pads.count == 1 { shownAs = shown.first }
    }
}

// MARK: - Which game an exe is, in a CrossOver bottle

/// In a CrossOver bottle nothing tells a game's process its Steam app id: Wine
/// gives a process the Unix environment of its parent, and Steam's variables
/// stay in the Windows one. CrossOver runs each process as a link named after
/// its exe, though, so the modules look that name up here: "<exe in lower
/// case>=<app id>" for each exe in a Steam library's game folder, four folders
/// deep, that one game alone has. An exe two games share (a crash reporter, an
/// engine's launcher) is left out, and so is a folder no appmanifest names.
enum PadExes {
    static var file: URL { Paths.support.appendingPathComponent("pad-exes.conf") }
    private static let header = "# Written by MacGameFix; read by its Wine modules in a CrossOver bottle.\n"

    /// Each game of these libraries, by its appmanifest: its app id and its folder.
    static func games(in libraries: [URL]) -> [(appid: String, folder: URL)] {
        let fm = FileManager.default
        var out: [(appid: String, folder: URL)] = []
        for common in libraries {
            let steamapps = common.deletingLastPathComponent()
            for file in (try? fm.contentsOfDirectory(at: steamapps, includingPropertiesForKeys: nil)) ?? []
            where file.lastPathComponent.hasPrefix("appmanifest_") && file.pathExtension == "acf" {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let fields = SteamGames.manifest(text)
                guard let appid = fields["appid"], let dir = fields["installdir"], !dir.isEmpty,
                      !SteamGames.notGames.contains(appid) else { continue }
                let folder = common.appendingPathComponent(dir)
                if fm.fileExists(atPath: folder.path) { out.append((appid, folder)) }
            }
        }
        return out.sorted { ($0.appid, $0.folder.path) < ($1.appid, $1.folder.path) }
    }

    static func map(_ games: [(appid: String, folder: URL)]) -> [String: String] {
        let fm = FileManager.default
        var owner: [String: String] = [:]
        var shared = Set<String>()
        for game in games {
            guard let walk = fm.enumerator(at: game.folder, includingPropertiesForKeys: nil,
                                           options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walk {
                if walk.level > 4 { walk.skipDescendants(); continue }
                let key = url.lastPathComponent.lowercased()
                guard key.hasSuffix(".exe") else { continue }
                if let other = owner[key], other != game.appid { shared.insert(key) } else { owner[key] = game.appid }
            }
        }
        for key in shared { owner[key] = nil }
        return owner
    }

    /// Writes the file when the games are not the ones it was written for, or
    /// after half an hour, since an update can bring a new exe; whether it changed.
    @discardableResult
    static func keep(libraries: [URL] = Libraries.all(extra: []), now: Date = Date()) -> Bool {
        let fm = FileManager.default
        let games = games(in: libraries)
        // FNV-1a, which is the same in every launch (Swift's Hasher is not).
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in games.map({ "\($0.appid)\t\($0.folder.path)\n" }).joined().utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        let stamp = "# games: \(games.count), \(String(hash, radix: 16))\n"
        let current = try? String(contentsOf: file, encoding: .utf8)
        let written = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if let current, current.hasPrefix(header + stamp), let written, now.timeIntervalSince(written) < 1800 {
            return false
        }
        let text = header + stamp + map(games).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)\n" }.joined()
        if text == current {
            try? fm.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
            return false
        }
        try? fm.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        try? text.write(to: file, atomically: true, encoding: .utf8)
        return true
    }
}
