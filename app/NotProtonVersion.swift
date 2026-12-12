// The NotProton versions MacGameFix was tested with.
//
// MacGameFix's plugins, its rows in a game's launch options and its fixes for games on NotProton
// lean on what NotProton does: the fields a row may carry, how a library or a Windows DLL gets
// into a game, where its runners and its plugins folder are. A new NotProton can change any of
// that, and then a plugin stops working until MacGameFix is updated. Most of it MacGameFix asks
// NotProton itself, field by field (NotProtonRow.knows), and that stays: it is what decides
// whether a plugin is offered. What that cannot tell is a NotProton nobody tried MacGameFix with.
//
// So the signed fixes catalog names the versions (notproton-versions.json):
//
//   oldest   the first NotProton MacGameFix's plugins are for; a plugin is not put into an
//            older one (tooOld, and np_too_old in the installers), which is the one thing here
//            that refuses
//   newest   the last one MacGameFix was tested with: a record, which this app does not read
//            (MacGameFix 2.0.3 and earlier called a later NotProton untested in orange)
//   notes    for a range of versions (from, and to when it has an end), a sentence to show: what
//            a version broke and what to do, written when that is known
//
// and the window says how the installed NotProton stands to that, in Improvements, NotProton
// plugins: the first one or later, older than the first, or the note for it. The first one is a
// minimum: every later NotProton is for the plugins, as one at it, and the window says so plainly,
// not that it was never tried (the user, 2026-12-12: a NotProton at or above the first one is not
// a warning). One known to break something gets a note instead, which the catalog adds without a
// new app. An older one than the first gets no new plugin, and keeps the ones it has.
//
// NotProton's version is what its last install into Steam wrote in its own folder
// (install-build.json), since that is what the plugins run against; its app's
// (CFBundleShortVersionString) only where there is no such record. The app in Applications is not
// always the one that installed: one left there from before, while a newer copy run from elsewhere
// installed, reads older. A player who said NotProton 1.3.1 was installed was told "NotProton
// 1.2.9 is older than 1.3.0" (2026-12-12; what was on that Mac was not seen). A build of one's own
// carries a suffix ("1.2.9.4-plugins.1"): the numbers before it are what is compared.
//
// The table has a schema version, as notproton-rows.json has; a newer one than this app reads is
// not used. A downloaded catalog from before the table existed has none: the app's own stands in.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum NotProtonVersion {
    /// The notproton-versions.json schema this app reads.
    static let schema = 1

    struct Table: Decodable {
        let schema: Int
        let oldest: String
        /// Kept in the catalog for MacGameFix 2.0.3 and earlier, which need it; not read here.
        let newest: String?
        let notes: [Note]?
    }
    struct Note: Decodable {
        let from: String
        let to: String?
        let text: String
    }

    /// How the installed NotProton stands to the versions the catalog names.
    enum Standing: Equatable {
        /// The first one the plugins are for, or later.
        case atLeast(String)
        case older(than: String)
        case noted(String)
    }

    /// The catalog's table, or the app's own where the catalog in use has none; nil when there
    /// is none, or its schema is newer than this app reads.
    static func table(in dir: URL = Catalog.active().dir) -> Table? {
        // MACGAMEFIX_NOTPROTON_VERSIONS stands in for the catalog's in the tests.
        let name = "notproton-versions.json"
        let files = ProcessInfo.processInfo.environment["MACGAMEFIX_NOTPROTON_VERSIONS"].map { [URL(fileURLWithPath: $0)] }
            ?? [dir.appendingPathComponent(name)] + (Bundle.main.resourceURL.map { [$0.appendingPathComponent(name)] } ?? [])
        guard let data = files.lazy.compactMap({ try? Data(contentsOf: $0) }).first,
              let table = try? JSONDecoder().decode(Table.self, from: data), table.schema <= schema else { return nil }
        return table
    }

    /// The installed NotProton's version as it writes it; nil when there is none to read.
    /// MGVF_NOTPROTON_VERSION answers for a test, as it does for the installers
    /// (notproton-plugins.sh), and empty stands for a NotProton that says no version.
    static func installed() -> String? {
        if let forced = ProcessInfo.processInfo.environment["MGVF_NOTPROTON_VERSION"] { return forced.isEmpty ? nil : forced }
        struct Build: Decodable { let version: String }
        if let data = try? Data(contentsOf: Engine.notproton.appendingPathComponent("install-build.json")),
           let build = try? JSONDecoder().decode(Build.self, from: data), !build.version.isEmpty {
            return build.version
        }
        for app in ["/Applications/NotProton.app", Paths.home.appendingPathComponent("Applications/NotProton.app").path] {
            let plist = URL(fileURLWithPath: app).appendingPathComponent("Contents/Info.plist")
            if let version = NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String, !version.isEmpty {
                return version
            }
        }
        return nil
    }

    /// Which NotProton is installed, to tell when it changes: its version and the build its own
    /// installer put in last (install-build.json), "" with none. Another one may read rows with
    /// other limits, such as how many games a row names (np_apps_max in notproton-plugins.sh).
    static func build() -> String {
        struct Build: Decodable { let version: String?; let builtAt: Double? }
        let file = (try? Data(contentsOf: Engine.notproton.appendingPathComponent("install-build.json")))
            .flatMap { try? JSONDecoder().decode(Build.self, from: $0) }
        let parts = [installed() ?? "", file?.version ?? "", file?.builtAt.map { String(Int($0)) } ?? ""]
        return parts.allSatisfy(\.isEmpty) ? "" : parts.joined(separator: " ")
    }

    /// The numbers of a version, without what a build of one's own adds: "1.2.9.4-plugins.1" is 1.2.9.4.
    static func numbers(_ version: String) -> String {
        String(version.prefix { $0.isNumber || $0 == "." })
    }

    static func standing(_ version: String, _ table: Table) -> Standing {
        let v = numbers(version)
        func within(_ note: Note) -> Bool {
            !Catalog.versionLess(v, numbers(note.from)) && !(note.to.map { Catalog.versionLess(numbers($0), v) } ?? false)
        }
        if let note = (table.notes ?? []).first(where: within) { return .noted(note.text) }
        if Catalog.versionLess(v, numbers(table.oldest)) { return .older(than: table.oldest) }
        return .atLeast(table.oldest)
    }

    /// What stops a plugin being put into a NotProton older than the first one the plugins are
    /// for; nil where the installed one is not older, says no version, or there is no table.
    /// Only a first install asks: what is installed already is kept up as before, so an update
    /// of MacGameFix takes nothing away from a game that works. The installers ask the same
    /// (np_too_old in notproton-plugins.sh).
    static func tooOld() -> String? {
        guard let version = installed(), !numbers(version).isEmpty, let table = table(),
              case .older(let oldest) = standing(version, table) else { return nil }
        return "NotProton \(version) is older than \(oldest), the first one MacGameFix's plugins work with. "
            + "Update NotProton, then install. Nothing was changed."
    }

    /// What to say of the installed NotProton, and whether it wants the player's eye; nil where
    /// NotProton is not in Steam, says no version, or the catalog has no table.
    static func line() -> (text: String, warns: Bool)? {
        guard FileManager.default.fileExists(atPath: Engine.notproton.path),
              let version = installed(), !numbers(version).isEmpty, let table = table() else { return nil }
        switch standing(version, table) {
        case .atLeast(let oldest):
            return ("NotProton \(version): these plugins are for NotProton \(oldest) and later.", false)
        case .older(let oldest):
            return ("NotProton \(version) is older than \(oldest), the first one these plugins are for. Update NotProton.", true)
        case .noted(let text):
            return ("NotProton \(version): \(text)", true)
        }
    }
}
