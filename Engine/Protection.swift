import Darwin
import Foundation

enum ProtectionLevel: Int, Comparable, Sendable {
    case normal, caution, locked
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

struct Verdict: Equatable, Sendable {
    var level: ProtectionLevel
    /// One plain sentence for the review screen.
    var reason: String = ""
    static let normal = Verdict(level: .normal)
    static func caution(_ why: String) -> Verdict { Verdict(level: .caution, reason: why) }
    static func locked(_ why: String) -> Verdict { Verdict(level: .locked, reason: why) }
}

/// What is known about an item besides its path.
struct ItemFacts: Sendable, Equatable {
    var flags: UInt32 = 0
    var isSynthetic = false
    var isMountPoint = false
    var containsLocked = false
    var containsRepository = false
    var isUnreadable = false
    var isDataless = false
}

extension Node {
    var facts: ItemFacts {
        ItemFacts(flags: flags, isSynthetic: isSynthetic, isMountPoint: traits.contains(.mountPoint),
                  containsLocked: traits.contains(.containsLocked), containsRepository: traits.contains(.containsRepository),
                  isUnreadable: traits.contains(.unreadable), isDataless: traits.contains(.dataless))
    }
}

/// Decides what may go to the Trash. `verdict(path:facts:)` is pure. `verdictOnDisk` first resolves the
/// path on the real disk, and is what must be asked right before anything is moved.
struct ProtectionRules: Sendable {
    /// The home folder as given and, when a link leads to it, where it really is. Same for the app.
    private let homes: [[String]]
    /// Paths that must survive, along with everything that contains them.
    private let ownBundles: [[String]]

    init(home: String, ownBundle: String) {
        func both(_ path: String) -> [[String]] {
            let given = Self.components(path), real = Self.realPath(path).map(Self.components) ?? given
            return (given == real ? [given] : [given, real]).filter { !$0.isEmpty }
        }
        homes = both(home)
        ownBundles = both(ownBundle)
    }

    private static let homeFolders: Set<String> = [
        "desktop", "documents", "downloads", "library", "movies", "music", "pictures", "public", "applications", ".trash",
    ]

    /// Lowercased parts without ".", "..", doubled slashes, the Data volume prefix or the /tmp, /var and
    /// /etc shortcuts. Treating names as case-insensitive can only lock too much, never too little.
    static func components(_ path: String) -> [String] {
        var parts: [String] = []
        for piece in path.precomposedStringWithCanonicalMapping.lowercased().split(separator: "/") {
            switch piece {
            case ".": continue
            case "..": _ = parts.popLast()
            // Expanded right away, because a ".." after it starts from the real place.
            case "tmp" where parts.isEmpty, "var" where parts.isEmpty, "etc" where parts.isEmpty: parts += ["private", String(piece)]
            default: parts.append(String(piece))
            }
        }
        while parts.starts(with: ["system", "volumes", "data"]) { parts.removeFirst(3) }
        if let first = parts.first, ["tmp", "var", "etc"].contains(first) { parts.insert("private", at: 0) }
        return parts
    }

    func verdict(path: String, facts: ItemFacts = ItemFacts()) -> Verdict {
        if facts.isSynthetic { return .locked("This is a total, not a file you can move.") }
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { return .locked("\(AppInfo.name) can’t tell where this item is.") }
        let parts = Self.components(path)
        if let locked = lockedByPath(parts) { return .locked(locked) }
        if facts.flags & StatFlag.systemLocked != 0 { return .locked("macOS protects this item.") }
        if facts.isMountPoint { return .locked("This is a separate disk.") }
        if facts.containsLocked { return .locked("Something inside is protected by macOS.") }
        return cautionByPath(parts, facts)
    }

    /// Every group of rules is asked; one of them being fine with a path never skips the others.
    private func lockedByPath(_ p: [String]) -> String? {
        lockedByPlace(p) ?? lockedInHome(p) ?? lockedInPhotoLibrary(p)
    }

    private func lockedByPlace(_ p: [String]) -> String? {
        let system = "This is part of macOS."
        guard p.count > 1 else { return "This is a top-level folder of your Mac." }
        // The app, its contents, and any folder it sits in.
        if ownBundles.contains(where: { p.starts(with: $0) || $0.starts(with: p) }) { return "\(AppInfo.name) itself is in here." }
        if homes.contains(where: { $0.starts(with: p) }) { return "This is your home folder, or contains it." }

        switch p[0] {
        case "system", "bin", "sbin", "dev", "cores": return system
        case "usr": return p[1] == "local" && p.count > 2 ? nil : system
        case "private":
            // Only the temporary folders and logs are open; the rest is the system's own state.
            let open = [["private", "tmp"], ["private", "var", "tmp"], ["private", "var", "folders"], ["private", "var", "log"]]
            return open.contains { p.count > $0.count && p.starts(with: $0) } ? nil : system
        case "library":
            if p[1] == "apple" { return system }
            return p.count == 2 ? "Apps and macOS expect this folder to be here." : nil
        case "volumes": return p.count == 2 ? "This is a whole disk." : nil
        case "users":
            if homes.contains(where: { p.starts(with: $0) }) { return nil }
            if p[1] == "shared" { return p.count == 2 ? "Everyone on this Mac uses this folder." : nil }
            return "This belongs to another user of this Mac."
        default: return nil
        }
    }

    private func lockedInHome(_ p: [String]) -> String? {
        guard let home = homes.first(where: { p.count > $0.count && p.starts(with: $0) }) else { return nil }
        let inside = Array(p.dropFirst(home.count))
        if inside.count == 1, Self.homeFolders.contains(inside[0]) { return "This is one of your main folders." }
        if inside[0] == ".trash" { return "This is already in the Trash." }
        if inside[0] == "library" {
            if inside.count == 2 { return "Apps expect this folder to be here." }
            if inside[1] == "keychains" { return "Your passwords are kept here." }
            if inside.count == 3, inside[1] == "mobile documents" || inside[1] == "cloudstorage" { return "This is a whole cloud drive." }
        }
        return nil
    }

    private func lockedInPhotoLibrary(_ p: [String]) -> String? {
        p.dropLast().contains { $0.hasSuffix(".photoslibrary") } ? "Removing parts of a photo library can break it. Use Photos instead." : nil
    }

    private func cautionByPath(_ p: [String], _ facts: ItemFacts) -> Verdict {
        if p.contains(where: { $0.hasSuffix(".photoslibrary") }) { return .caution("This is a photo library. Your photos and albums are inside it.") }
        if facts.isDataless { return .caution("This is stored in the cloud. Moving it to the Trash removes it there too.") }
        if facts.isUnreadable { return .caution("\(AppInfo.name) couldn’t look inside this folder.") }
        if p[0] == "applications", p.last!.hasSuffix(".app") { return .caution("This removes the app from your Mac.") }
        if p.dropLast().contains(where: { $0.hasSuffix(".app") }) { return .caution("This is part of an app, which may stop working without it.") }
        if facts.containsRepository || p.contains(".git") { return .caution("There is a code project with its history in here.") }
        if p[0] == "library" { return .caution("Apps on this Mac may need this.") }
        if p[0] == "opt" || p[0] == "usr" { return .caution("Command-line tools may need this.") }
        if p[0] == "private" { return .caution("macOS or an open app may be using this.") }
        if let home = homes.first(where: { p.count > $0.count && p.starts(with: $0) }) {
            let first = p[home.count]
            if first == "library" { return .caution("An app may keep its data or settings here.") }
            if first.hasPrefix(".") { return .caution("This is a hidden folder where tools keep settings.") }
        }
        return .normal
    }

    /// The path with every symlink above the item resolved, but not the item itself: a symlink is judged,
    /// and moved, as the link it is. Nil when the parent folder is gone.
    static func resolvedPath(_ path: String) -> String? {
        let url = path as NSString
        let name = url.lastPathComponent
        guard path.hasPrefix("/"), name != "..", name != ".", name != "/", let parent = realPath(url.deletingLastPathComponent) else { return nil }
        return parent == "/" ? "/" + name : parent + "/" + name
    }

    static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// The strictest answer for the path as given, with its parents resolved, and for what a link points to.
    func verdictOnDisk(path: String, facts: ItemFacts) -> Verdict {
        guard let resolved = Self.resolvedPath(path) else { return .locked("\(AppInfo.name) can’t tell where this item is.") }
        return verdictOnDisk(path: path, resolved: resolved, facts: facts)
    }

    /// For a path that was resolved already, so that the place that is judged is the place that is used.
    func verdictOnDisk(path: String, resolved: String, facts: ItemFacts) -> Verdict {
        var live = facts
        var info = stat()
        if lstat(resolved, &info) == 0 { live.flags |= info.st_flags }
        var candidates = [path, resolved]
        if let target = Self.realPath(resolved) { candidates.append(target) }
        return candidates.map { verdict(path: $0, facts: live) }.max { $0.level < $1.level }!
    }
}
