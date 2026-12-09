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
        /// The folder is there and macOS refuses to list it: the privacy setting for
        /// removable or network volumes, or the folder's own permissions.
        case noAccess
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
            case .noAccess:
                return "macOS does not let MacGameFix read this folder. Allow it in System Settings › "
                    + "Privacy & Security › Files and Folders (Removable Volumes or Network Volumes), "
                    + "or Full Disk Access, then Scan again."
            case .readOnly(let format):
                return format == "ntfs"
                    ? "This disk is NTFS, which macOS can read but not write: games here are listed, and no fix can be installed into them. An APFS or exFAT disk can be written."
                    : "This disk is read-only: games here are listed, and no fix can be installed into them."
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
                return .noAccess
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

    /// One path as every comparison of folders here makes it.
    static func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() }
}
