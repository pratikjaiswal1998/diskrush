import Darwin
import Foundation

enum RelatedGroup: Int, Sendable, Comparable, CaseIterable {
    case appData, sharedData, settings, caches, webData, savedState, logs, background
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .appData: "App data"
        case .sharedData: "Shared app data"
        case .settings: "Settings"
        case .caches: "Caches"
        case .webData: "Website data"
        case .savedState: "Saved windows"
        case .logs: "Logs"
        case .background: "Background items"
        }
    }
}

/// A Library folder whose direct children are looked at. Nowhere else is ever searched.
struct RelatedPlace: Sendable, Equatable {
    /// Inside a Library folder.
    let path: String
    let group: RelatedGroup
    /// Also names equal to the app's name, which are only possible matches.
    var byName = false
    /// Also Vendor/Product for a name like "Google Chrome", never the vendor folder.
    var vendorProduct = false
    /// Only exact names of the app's own application groups.
    var groupsOnly = false
    /// The app's application groups as well as its identifier.
    var groupsToo = false

    static let inHome: [RelatedPlace] = [
        RelatedPlace(path: "Application Support", group: .appData, byName: true, vendorProduct: true),
        RelatedPlace(path: "Caches", group: .caches, byName: true, vendorProduct: true),
        RelatedPlace(path: "Containers", group: .appData),
        RelatedPlace(path: "Group Containers", group: .sharedData, groupsOnly: true),
        RelatedPlace(path: "Application Scripts", group: .appData, groupsToo: true),
        RelatedPlace(path: "Preferences", group: .settings),
        RelatedPlace(path: "Preferences/ByHost", group: .settings),
        RelatedPlace(path: "Saved Application State", group: .savedState),
        RelatedPlace(path: "HTTPStorages", group: .webData),
        RelatedPlace(path: "WebKit", group: .webData),
        RelatedPlace(path: "Cookies", group: .webData),
        RelatedPlace(path: "Logs", group: .logs, byName: true),
        RelatedPlace(path: "LaunchAgents", group: .background),
    ]
    static let inSystem: [RelatedPlace] = [
        RelatedPlace(path: "Application Support", group: .appData, byName: true, vendorProduct: true),
        RelatedPlace(path: "Caches", group: .caches, byName: true, vendorProduct: true),
        RelatedPlace(path: "Preferences", group: .settings),
        RelatedPlace(path: "Logs", group: .logs, byName: true),
        RelatedPlace(path: "LaunchAgents", group: .background),
        RelatedPlace(path: "LaunchDaemons", group: .background),
        RelatedPlace(path: "PrivilegedHelperTools", group: .background),
    ]
}

struct RelatedMatch: Sendable, Equatable {
    var ticked: Bool
    /// Why it isn't ticked. Empty when it is.
    var note = ""
    static let certain = RelatedMatch(ticked: true)
}

/// Decides from a name alone whether it belongs to an app. Pure: being wrong here costs a person their data.
struct RelatedMatcher: Sendable {
    private let appName: String
    private let id: String?
    private let names: Set<String>
    let vendorProducts: [(vendor: String, product: String)]
    private let groups: Set<String>
    /// Identifiers of other apps (and of DiskRush) that start with this app's identifier and a dot.
    private let longerIDs: [String]
    private let ownID: String?
    /// Group → name of another installed app that lists it too.
    private let groupUsers: [String: String]
    private let otherCopy: Bool

    init(app: InstalledApp, among apps: [InstalledApp], ownID: String, otherCopy: Bool = false) {
        appName = app.name
        let folded = app.bundleID.map(Self.fold)
        let id = folded.flatMap { Self.isUsable($0) ? $0 : nil }
        self.id = id
        let given = [app.fileName as String?, app.bundleName, app.displayName].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
        let names = Set(given.map(Self.fold).filter { $0.count >= 3 && !$0.contains("/") })
        self.names = names
        vendorProducts = names.sorted().compactMap { name -> (vendor: String, product: String)? in
            guard let space = name.firstIndex(of: " ") else { return nil }
            let vendor = String(name[..<space]), product = String(name[name.index(after: space)...]).trimmingCharacters(in: .whitespaces)
            return vendor.count >= 3 && product.count >= 3 ? (vendor, product) : nil
        }
        // Apple's own groups are never claimed, whatever an ad-hoc signed app lists.
        let ownGroups = Set(app.groups.filter { $0.contains(".") && !Self.fold($0).contains("com.apple.") })
        groups = ownGroups
        let own = Self.fold(ownID)
        self.ownID = Self.isUsable(own) ? own : nil
        let others = apps.filter { ProtectionRules.components($0.path) != ProtectionRules.components(app.path) }
        longerIDs = (others.compactMap { $0.bundleID.map(Self.fold) } + [own]).filter { other in
            id.map { other.count > $0.count && other.hasPrefix($0 + ".") } ?? false
        }
        var users: [String: String] = [:]
        // A second copy of the same app is reported as such, not as another app.
        for other in others where other.bundleID.map(Self.fold) != folded {
            for group in other.groups where ownGroups.contains(group) && users[group] == nil { users[group] = other.name }
        }
        groupUsers = users
        self.otherCopy = otherCopy
    }

    func match(_ name: String, at place: RelatedPlace) -> RelatedMatch? {
        let folded = Self.fold(name), bare = Self.withoutEnding(folded)
        if !place.groupsOnly, let id, Self.claims(bare, id) {
            if let ownID, Self.claims(bare, ownID) { return nil }
            // The longest identifier wins.
            if longerIDs.contains(where: { Self.claims(bare, $0) }) { return nil }
            return otherCopy ? RelatedMatch(ticked: false, note: copyNote) : .certain
        }
        if place.groupsOnly || place.groupsToo, groups.contains(name) {
            let group = Self.withoutGroupPrefix(folded)
            if let ownID, Self.claims(group, ownID) { return nil }
            if longerIDs.contains(where: { Self.claims(group, $0) }) { return nil }
            if otherCopy { return RelatedMatch(ticked: false, note: copyNote) }
            if let user = groupUsers[name] { return RelatedMatch(ticked: false, note: "\(user) uses this too.") }
            // A group is made for sharing, also with apps that aren't known here. Only one named after this app is surely its own.
            return id.map { Self.claims(group, $0) } == true ? .certain : RelatedMatch(ticked: false, note: "Other apps can use this too.")
        }
        if place.byName, names.contains(folded) { return nameOnly }
        return nil
    }

    /// The longer identifiers a name can stand for: with com.a.app, "com.a.app.beta.log.plist" gives com.a.app.beta and com.a.app.beta.log.
    func longerIdentifiers(in name: String) -> [String] {
        let folded = Self.withoutEnding(Self.fold(name))
        guard let id, let bare = [folded, Self.withoutGroupPrefix(folded)].first(where: { $0.hasPrefix(id + ".") }) else { return [] }
        var longer = id
        return bare.dropFirst(id.count + 1).split(separator: ".").map { longer += "." + $0; return longer }
    }

    var nameOnly: RelatedMatch { RelatedMatch(ticked: false, note: otherCopy ? copyNote : "Matched by name only.") }
    private var copyNote: String { "Another copy of \(appName) uses this." }

    static func fold(_ text: String) -> String { text.precomposedStringWithCanonicalMapping.lowercased() }

    /// Equal, or followed by a dot. Never a plain prefix, never "contains".
    private static func claims(_ name: String, _ id: String) -> Bool { name == id || name.hasPrefix(id + ".") }

    /// "team123456.group.com.acme.writer" is com.acme.writer: without a team's ten characters and "group.", in either order.
    private static func withoutGroupPrefix(_ name: String) -> String {
        var rest = name[...], hadTeam = false, hadGroup = false
        while let dot = rest.firstIndex(of: ".") {
            let first = rest[..<dot]
            if !hadGroup, first == "group" { hadGroup = true }
            else if !hadTeam, first.count == 10, first.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) { hadTeam = true }
            else { break }
            rest = rest[rest.index(after: dot)...]
        }
        return String(rest)
    }

    private static let endings = [".plist", ".savedstate", ".binarycookies"]
    private static func withoutEnding(_ name: String) -> String {
        for ending in endings where name.hasSuffix(ending) && name.count > ending.count { return String(name.dropLast(ending.count)) }
        return name
    }

    /// "com.apple" alone would claim every file Apple makes.
    private static let bareFirstParts: Set<String> = [
        "com", "org", "net", "edu", "gov", "io", "co", "de", "uk", "fr", "jp", "cn", "ru", "us", "ca", "au", "nl", "ch", "se",
        "it", "es", "app", "dev", "me", "info", "biz", "tv",
    ]
    static func isUsable(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts.contains(where: \.isEmpty),
              id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else { return false }
        return !(parts.count == 2 && bareFirstParts.contains(String(parts[0])))
    }
}

struct RelatedFile: Sendable, Identifiable, Equatable {
    let path: String
    let group: RelatedGroup
    let key: FileKey
    let facts: ItemFacts
    /// Nil when DiskRush can't look inside.
    var size: Int64? = 0
    /// Suggested for the Trash.
    var ticked: Bool
    /// Why it isn't ticked, and why its size isn't known. Mostly empty.
    var note = ""
    /// Shown with a lock instead of a checkbox, and never moved.
    var needsAdministrator = false
    /// A plain file, not a folder or a link.
    var isFile = false

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    /// With what is there now when it is a plain file: macOS saves settings as a new file under the old name, also while
    /// an app quits. It is the name that belongs to the app. A folder has to be the one that was listed.
    func asItIsNow() -> TrashCandidate {
        var info = stat()
        guard isFile, lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return TrashCandidate(path: path, key: key, facts: facts) }
        return TrashCandidate(path: path, key: FileKey(device: info.st_dev, fileID: info.st_ino), facts: ItemFacts(flags: info.st_flags))
    }
}

struct RelatedReport: Sendable, Equatable {
    var files: [RelatedFile] = []
    /// Some places were left alone because Full Disk Access is off.
    var needsFullDiskAccess = false
    /// macOS refused some places although Full Disk Access is on.
    var isPartlyClosed = false
}

/// Reads the listings of the Library folders in RelatedPlace and asks RelatedMatcher about each name.
struct RelatedFinder: Sendable {
    let home: String
    var library = "/Library"
    let rules: ProtectionRules
    /// What must not be touched, not even listed. `.none` with Full Disk Access.
    var privacy: PrivacyPaths
    var hasFullAccess = false
    var ownID = Bundle.main.bundleIdentifier ?? ""
    /// Why a folder can't be looked into. Tests put in their own.
    var refusal: @Sendable (String) -> Int32? = { AppCatalog.refusal($0) }
    /// Where macOS knows apps with an identifier. Tests put in their own.
    var registered: @Sendable (String) -> [String] = { AppCatalog.registeredCopies(of: $0) }

    static func standard(home: String, rules: ProtectionRules) -> RelatedFinder {
        let hasFullAccess = FullDiskAccess.isGranted
        return RelatedFinder(home: home, rules: rules, privacy: hasFullAccess ? .none : .guarded(home: home), hasFullAccess: hasFullAccess)
    }

    /// Blocks while it reads and counts, so call it off the main thread.
    func find(for app: InstalledApp, among apps: [InstalledApp], otherCopy: Bool) -> RelatedReport {
        var report = RelatedReport()
        guard app.bundleID != nil else { return report }
        let matcher = RelatedMatcher(app: app, among: apps, ownID: ownID, otherCopy: otherCopy)
        var home = home
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        var seen: Set<String> = [], asked: [String: Bool] = [:]
        let here = ProtectionRules.components(app.path)
        /// Not what is inside the app or in a Library folder: those are its own helpers.
        func isAnotherApp(_ id: String) -> Bool {
            if let known = asked[id] { return known }
            let answer = registered(id).contains { path in
                let parts = ProtectionRules.components(path)
                return !parts.starts(with: here) && !parts.contains { ["library", ".trash", ".trashes"].contains($0) }
            }
            asked[id] = answer
            return answer
        }
        func add(_ path: String, _ group: RelatedGroup, _ match: RelatedMatch) {
            guard !privacy.contains(path), seen.insert(path).inserted, let file = item(path, group, match) else { return }
            report.files.append(file)
        }
        for (root, places) in [(home + "/Library", RelatedPlace.inHome), (library, RelatedPlace.inSystem)] {
            for place in places {
                let folder = root + "/" + place.path
                // Not even listed: macOS would ask the person about it on screen.
                if privacy.contains(folder) || AppCatalog.isFolder(folder) && refusal(folder) == EPERM {
                    if hasFullAccess { report.isPartlyClosed = true } else { report.needsFullDiskAccess = true }
                    continue
                }
                let names = AppCatalog.listing(folder)
                for name in names {
                    guard let match = matcher.match(name, at: place) else { continue }
                    // The longest identifier wins, also for an app outside the list, for example on another disk.
                    if matcher.longerIdentifiers(in: name).contains(where: isAnotherApp) { continue }
                    add(folder + "/" + name, place.group, match)
                }
                guard place.vendorProduct else { continue }
                for pair in matcher.vendorProducts {
                    guard let vendor = names.first(where: { RelatedMatcher.fold($0) == pair.vendor }) else { continue }
                    let inVendor = folder + "/" + vendor
                    guard !privacy.contains(inVendor),
                          let product = AppCatalog.listing(inVendor).first(where: { RelatedMatcher.fold($0) == pair.product }) else { continue }
                    add(inVendor + "/" + product, place.group, matcher.nameOnly)
                }
            }
        }
        report.files.sort { $0.group != $1.group ? $0.group < $1.group : $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return report
    }

    private func item(_ path: String, _ group: RelatedGroup, _ match: RelatedMatch) -> RelatedFile? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let facts = ItemFacts(flags: info.st_flags)
        guard rules.verdictOnDisk(path: path, facts: facts).level != .locked else { return nil }
        let admin = Movable.needsAdministrator(path), size = AppCatalog.size(of: path)
        let note = size == nil ? (match.note + " macOS doesn’t let other apps look inside.").trimmingCharacters(in: .whitespaces) : match.note
        return RelatedFile(path: path, group: group, key: FileKey(device: info.st_dev, fileID: info.st_ino), facts: facts,
                           size: size, ticked: match.ticked && !admin,
                           note: admin ? "Needs an administrator." : note, needsAdministrator: admin,
                           isFile: info.st_mode & S_IFMT == S_IFREG)
    }
}
