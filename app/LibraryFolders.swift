// The folders Games searches, as the user chose them and as they are now: a
// Steam library on another disk is the usual case. Foundation alone, so that
// app/test-library-folders.sh can build it on its own.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

enum LibraryFolder {
    /// The folder to search for one the user chose. Add Folder… asks for "a Steam
    /// library, its steamapps/common folder, or a game folder", and a search looks
    /// only at a folder and the folders in it: a library's own folder, or its
    /// steamapps, is two levels or one above the games, and found nothing until
    /// 2026-12-09. Those two become their steamapps/common; any other folder is
    /// searched as it was chosen.
    static func common(for chosen: URL) -> URL {
        let fm = FileManager.default
        func isDirectory(_ url: URL) -> Bool {
            var dir: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
        }
        if chosen.lastPathComponent.lowercased() == "steamapps",
           isDirectory(chosen.appendingPathComponent("common")) {
            return chosen.appendingPathComponent("common")
        }
        let inLibrary = chosen.appendingPathComponent("steamapps/common")
        if isDirectory(inLibrary) { return inLibrary }
        return chosen
    }

    /// What can be said of a searched folder before any game in it is: a disk that
    /// is not there, one macOS will not let this app read, or one it cannot write to.
    /// Every look into a folder here is a `try?`, so before this a disk in any of
    /// those states looked like a library with no game in it.
    enum Status: Equatable, Sendable {
        /// The folder can be read, and written to as far as the disk goes.
        case ok
        /// The disk it is on, /Volumes/<name>, is not mounted.
        case notMounted(volume: String)
        /// The disk is there and the folder is not.
        case missing
        /// The folder is there and listing it is refused (EPERM or EACCES): the folder's own
        /// permissions, or the macOS privacy switch that guards where it is (privacySwitch), which
        /// `privacy` names; nil where no switch does. The error does not say which of the two.
        case noAccess(privacy: String?)
        /// The disk is mounted read-only: NTFS, which macOS reads and does not write,
        /// or a disk mounted so. `format` is its file system, as statfs names it.
        case readOnly(format: String)

        /// In the user's terms, for Folders searched; nil when there is nothing to say.
        var words: String? {
            switch self {
            case .ok:
                return nil
            case .notMounted(let volume):
                return "The disk \u{201C}\(volume)\u{201D} is not connected. Connect it, then Scan again."
            case .missing:
                return "This folder is not there any more."
            case .noAccess(let privacy?):
                return "MacGameFix may not read this folder: its permissions, or macOS's privacy setting "
                    + "(System Settings › Privacy & Security › Files and Folders, \(privacy))."
            case .noAccess(nil):
                return "MacGameFix may not read this folder: check its permissions (Finder › Get Info › Sharing & Permissions)."
            case .readOnly(let format):
                return format == "ntfs"
                    ? "This disk is NTFS, which macOS reads and does not write: a fix that goes beside a game here cannot be installed."
                    : "This disk is read-only: a fix that goes beside a game here cannot be installed."
            }
        }

        /// Whether games in the folder can be found at all.
        var readable: Bool {
            switch self {
            case .ok, .readOnly: return true
            case .notMounted, .missing, .noAccess: return false
            }
        }
    }

    static func status(of folder: URL) -> Status {
        let fm = FileManager.default
        let path = folder.standardizedFileURL.path
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        if parts.count >= 2, parts[0] == "Volumes" {
            let volume = "/Volumes/" + parts[1]
            var dir: ObjCBool = false
            if !fm.fileExists(atPath: volume, isDirectory: &dir) || !dir.boolValue {
                return .notMounted(volume: String(parts[1]))
            }
        }
        // Listing it, not fileExists, tells a folder macOS hides from this app from one
        // that is not there: a refusal of the privacy setting is EPERM from the listing.
        do {
            _ = try fm.contentsOfDirectory(atPath: path)
        } catch let error as NSError {
            let posix = (error.userInfo[NSUnderlyingErrorKey] as? NSError)
                .flatMap { $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil }
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError
                || posix == EPERM || posix == EACCES {
                var fs = statfs()
                let local = statfs(path, &fs) == 0 ? fs.f_flags & UInt32(MNT_LOCAL) != 0 : nil
                return .noAccess(privacy: privacySwitch(for: path, home: userHome, local: local))
            }
            return .missing
        }
        var fs = statfs()
        if statfs(path, &fs) == 0, fs.f_flags & UInt32(MNT_RDONLY) != 0 {
            let format = withUnsafeBytes(of: fs.f_fstypename) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            return .readOnly(format: format)
        }
        return .ok
    }

    /// The user's own home, from the user database: macOS's privacy settings guard that one,
    /// whatever HOME or MACGAMEFIX_HOME says.
    static var userHome: String {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return NSHomeDirectory() }
        return String(cString: dir)
    }

    /// The switch in System Settings › Privacy & Security › Files and Folders that guards a
    /// folder in `home` (userHome); nil where none does. Until 2026-12-14 every refusal named
    /// Removable or Network Volumes, and a library under ~/Documents, which a libraryfolders.vdf
    /// on this Mac lists, has a switch of its own, as ~/Desktop and ~/Downloads do. `local` is the
    /// volume's MNT_LOCAL, nil when statfs could not tell.
    static func privacySwitch(for path: String, home: String, local: Bool?) -> String? {
        let path = path.lowercased(), home = home.lowercased()
        for (folder, name) in [("documents", "Documents Folder"), ("desktop", "Desktop Folder"),
                               ("downloads", "Downloads Folder")] {
            let guarded = home + "/" + folder
            if path == guarded || path.hasPrefix(guarded + "/") { return name }
        }
        guard path.hasPrefix("/volumes/") else { return nil }
        switch local {
        case true?: return "Removable Volumes"
        case false?: return "Network Volumes"
        case nil: return "Removable or Network Volumes"
        }
    }

    /// What is said of a searched folder. A folder not there is said only of one the user added:
    /// the default Steam folder, and the libraries libraryfolders.vdf and the bottles name, are
    /// searched whether they are there or not, and on a Mac with no Steam of macOS the default one
    /// never was. A disk not connected, or a folder not readable, is said of every one.
    static func said(_ status: Status?, added: Bool) -> Status? {
        status == .missing && !added ? nil : status
    }

    /// The Games tab's line for the folders a scan could not search; nil for none.
    static func notice(unsearched: Int) -> String? {
        unsearched == 0 ? nil
            : unsearched == 1 ? "One folder could not be searched: see Settings › Folders searched."
            : "\(unsearched) folders could not be searched: see Settings › Folders searched."
    }

    /// One path as every comparison of folders here makes it.
    static func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() }

    /// Each folder the user added, with the folder it is searched as (common(for:)): one look at
    /// the disk, from which the list, the statuses and the Remove buttons are all made.
    static func mapping(_ added: [URL]) -> [(added: URL, searched: URL)] {
        added.map { ($0, common(for: $0)) }
    }

    /// The folders one scan searched, as one look saw them: the list, each one's status, the
    /// folders the user added by the folder each is searched as, and the Games tab's line. Made
    /// in one pass from one mapping and published as one value (2026-12-14). Until then the
    /// list, the statuses and the added folders were three looks and the line a fourth after
    /// every game was asked, so Settings' statuses and Remove buttons and the Games notice could
    /// disagree during a scan, and a disk mounted between two looks made their keys differ.
    struct Searched: Sendable {
        /// Every folder searched, as Libraries.all lists them.
        var libraries: [URL] = []
        /// Each one's status, by key.
        var status: [String: Status] = [:]
        /// The folders the user added, by the key of the folder each one is searched as: a
        /// library's own folder saved before 2026-12-09 is under its steamapps/common.
        var added: [String: [URL]] = [:]

        init() {}

        /// `mapping` is mapping(_:) of the folders the user added, the one `libraries` was made from.
        init(libraries: [URL], mapping: [(added: URL, searched: URL)]) {
            self.libraries = libraries
            status = Dictionary(libraries.map { (LibraryFolder.key($0), LibraryFolder.status(of: $0)) }) { a, _ in a }
            added = Dictionary(grouping: mapping) { LibraryFolder.key($0.searched) }.mapValues { $0.map(\.added) }
        }

        /// Whether a searched folder is one the user added, as it is searched or as its library.
        func isAdded(_ lib: URL) -> Bool { added[LibraryFolder.key(lib)] != nil }

        /// What is said of a searched folder (said).
        func state(of lib: URL) -> Status? { LibraryFolder.said(status[LibraryFolder.key(lib)], added: isAdded(lib)) }

        /// The folders the user added, less the ones a searched folder's Remove takes away.
        func removing(_ lib: URL, from extra: [URL]) -> [URL] {
            let gone = added[LibraryFolder.key(lib)] ?? [lib]
            return extra.filter { u in !gone.contains { $0.path == u.path } }
        }

        /// The Games tab's line (notice).
        var notice: String? { LibraryFolder.notice(unsearched: libraries.filter { state(of: $0)?.readable == false }.count) }
    }
}
