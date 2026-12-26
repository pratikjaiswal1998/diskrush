import AppKit
import Darwin
import Foundation
import Security

/// An app bundle as it was found, with what its Info.plist and signature say.
struct InstalledApp: Sendable, Identifiable, Equatable {
    let path: String
    /// Nil when the Info.plist couldn't be read. Such an app gets no related files.
    var bundleID: String?
    var bundleName: String?
    var displayName: String?
    var version: String?
    /// From the app's own com.apple.security.application-groups entitlement.
    var groups: [String] = []
    var key = FileKey(device: 0, fileID: 0)
    var facts = ItemFacts()
    /// Belongs to root, as App Store apps do: only Finder, with an administrator, can move it.
    var needsAdministrator = false

    var id: String { path }
    var fileName: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    var name: String { fileName }
    var candidate: TrashCandidate { TrashCandidate(path: path, key: key, facts: facts) }
}

/// Finds the apps in the given folders and one level below them (Utilities, vendor folders).
struct AppCatalog: Sendable {
    let folders: [String]
    let rules: ProtectionRules

    static func folders(home: String) -> [String] { ["/Applications", home + "/Applications"] }

    /// Blocks while it reads, so call it off the main thread. Sorted by name.
    func apps() -> [InstalledApp] {
        var bundles: [String] = [], seen: Set<[String]> = []
        for folder in folders {
            for name in Self.listing(folder) where !name.hasPrefix(".") {
                let path = folder + "/" + name
                guard Self.isFolder(path) else { continue }
                if Self.isApp(name) { bundles.append(path); continue }
                // Never into an app: only plain folders are looked into.
                for inner in Self.listing(path) where Self.isApp(inner) && Self.isFolder(path + "/" + inner) {
                    bundles.append(path + "/" + inner)
                }
            }
        }
        let list = bundles.filter { seen.insert(ProtectionRules.components($0)).inserted }
        let found = Guarded<[InstalledApp?]>(Array(repeating: nil, count: list.count))
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let app = read(list[i])
            found.withLock { $0[i] = app }
        }
        return found.value.compactMap { $0 }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Nil for what isn't a real folder, and for what the rules lock (macOS's own apps, DiskRush itself).
    func read(_ path: String) -> InstalledApp? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        let facts = ItemFacts(flags: info.st_flags)
        guard rules.verdictOnDisk(path: path, facts: facts).level != .locked else { return nil }
        var app = InstalledApp(path: path, key: FileKey(device: info.st_dev, fileID: info.st_ino), facts: facts,
                               needsAdministrator: Movable.needsAdministrator(path))
        if let plist = Self.infoPlist(path) {
            app.bundleID = (plist["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            app.bundleName = plist["CFBundleName"] as? String
            app.displayName = plist["CFBundleDisplayName"] as? String
            app.version = plist["CFBundleShortVersionString"] as? String ?? plist["CFBundleVersion"] as? String
            app.groups = Self.appGroups(path)
        }
        return app
    }

    /// The bundle that is there now, when it is the same app: one that updated itself since it was listed is a new bundle.
    func asItIsNow(_ app: InstalledApp) -> InstalledApp {
        guard let now = read(app.path), let id = now.bundleID, RelatedMatcher.fold(id) == app.bundleID.map(RelatedMatcher.fold) else { return app }
        return now
    }

    /// Another copy with the same identifier, in the list or known to macOS, and not in a Trash.
    /// `registered` nil asks LaunchServices, which can be slow: call it off the main thread.
    static func hasOtherCopy(_ app: InstalledApp, among apps: [InstalledApp], registered: [String]? = nil) -> Bool {
        guard let id = app.bundleID, !id.isEmpty else { return false }
        let folded = RelatedMatcher.fold(id), here = ProtectionRules.components(app.path)
        if apps.contains(where: { ProtectionRules.components($0.path) != here && $0.bundleID.map(RelatedMatcher.fold) == folded }) { return true }
        return (registered ?? registeredCopies(of: id)).contains { path in
            let parts = ProtectionRules.components(path)
            return parts != here && !parts.contains(".trash") && !parts.contains(".trashes")
        }
    }

    static func registeredCopies(of bundleID: String) -> [String] {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
            .map { $0.path(percentEncoded: false) }
            .filter { TrashService.identity($0) != nil }
    }

    /// Bytes on disk, each hard-linked file once. Nil when it is gone, can't be looked into, or `stop` says so.
    static func size(of path: String, stop: () -> Bool = { false }) -> Int64? {
        // Counting must never download a file that is only in iCloud.
        guard ScanPolicy.apply() else { return nil }
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        guard info.st_mode & S_IFMT == S_IFDIR else { return Int64(info.st_blocks) * 512 }
        guard refusal(path) == nil, let walker = FileManager.default.enumerator(atPath: path) else { return nil }
        var total = Int64(info.st_blocks) * 512, links: Set<FileKey> = []
        while let relative = walker.nextObject() as? String {
            if stop() { return nil }
            guard lstat(path + "/" + relative, &info) == 0 else { continue }
            if info.st_nlink > 1, info.st_mode & S_IFMT != S_IFDIR,
               !links.insert(FileKey(device: info.st_dev, fileID: info.st_ino)).inserted { continue }
            total += Int64(info.st_blocks) * 512
        }
        return total
    }

    static func appGroups(_ path: String) -> [String] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &code) == errSecSuccess, let code else { return [] }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: UInt32(kSecCSSigningInformation)), &info) == errSecSuccess,
              let signing = info as? [String: Any],
              let entitlements = signing[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    /// Why a folder can't be looked into, nil when it can. EPERM is macOS itself: since version 27 it keeps apps out of the
    /// data of some others, such as browsers, and doesn't ask. A folder's own permissions give EACCES.
    static func refusal(_ folder: String) -> Int32? {
        guard let opened = opendir(folder) else { return errno }
        closedir(opened)
        return nil
    }

    /// The names in a folder that is really there; a link to a folder counts as nothing.
    static func listing(_ folder: String) -> [String] {
        guard isFolder(folder) else { return [] }
        return (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    }

    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    private static func isApp(_ name: String) -> Bool { name.lowercased().hasSuffix(".app") && name.count > 4 }

    private static func infoPlist(_ app: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: app + "/Contents/Info.plist") else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}

/// Whether this user can move an item without an administrator. Asked beforehand, so that the screen can be honest.
enum Movable {
    private static let fixed = UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND) | UInt32(SF_IMMUTABLE) | UInt32(SF_APPEND)

    private static let groups: Set<gid_t> = {
        var list = [gid_t](repeating: 0, count: Int(NGROUPS_MAX))
        let count = getgroups(Int32(list.count), &list)
        return Set(list.prefix(Int(max(0, count)))).union([getegid()])
    }()

    /// From owner, group and mode. Not access(W_OK): for other apps that also says no while macOS's App Management is
    /// off, and then nearly every app would seem to need an administrator.
    private static func mayWrite(_ info: stat) -> Bool {
        if info.st_uid == getuid() { return info.st_mode & S_IWUSR != 0 }
        if groups.contains(info.st_gid) { return info.st_mode & S_IWGRP != 0 }
        return info.st_mode & S_IWOTH != 0
    }

    static func needsAdministrator(_ path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        var item = stat(), above = stat()
        // Gone: TrashService gives the answer for that.
        guard lstat(path, &item) == 0, stat(parent, &above) == 0 else { return false }
        // The list of groups ends at 16. For the folder macOS can be asked too, as App Management is only about apps.
        if !mayWrite(above) && access(parent, W_OK) != 0 || (item.st_flags | above.st_flags) & fixed != 0 { return true }
        // Moving a folder to another folder rewrites its "..", which needs write access to the folder itself.
        if item.st_mode & S_IFMT == S_IFDIR, !mayWrite(item) { return true }
        // In a folder like /Library/Caches only the owner may move an item.
        let me = getuid()
        return above.st_mode & S_ISVTX != 0 && item.st_uid != me && above.st_uid != me
    }
}
