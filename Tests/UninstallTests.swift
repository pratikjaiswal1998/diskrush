import Darwin
import Foundation
import Testing

extension Fixture {
    /// A made-up app bundle. Without an identifier it gets no Info.plist at all.
    @discardableResult func app(_ relative: String, id: String?, name: String? = nil) throws -> String {
        let path = try folder(relative)
        try file(relative + "/Contents/MacOS/main", 4096)
        if let id {
            var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0"]
            if let name { info["CFBundleName"] = name }
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: URL(filePath: path + "/Contents/Info.plist"))
        }
        return path
    }
}

/// Only made-up apps in a temp folder. The moving tests use the real Trash, as TrashTests do, and put everything back.
struct UninstallTests {
    private let own = "com.orbs.DiskRush"
    private func rules(_ f: Fixture) -> ProtectionRules { ProtectionRules(home: f.at("home"), ownBundle: f.at("Applications/DiskRush.app")) }
    private func catalog(_ f: Fixture) -> AppCatalog { AppCatalog(folders: [f.at("Applications"), f.at("home/Applications")], rules: rules(f)) }
    private func finder(_ f: Fixture, privacy: PrivacyPaths = .none) -> RelatedFinder {
        RelatedFinder(home: f.at("home"), library: f.at("Library"), rules: rules(f), privacy: privacy, ownID: own)
    }
    private func uninstaller(_ f: Fixture) -> Uninstaller { Uninstaller(trash: TrashService(rules: rules(f))) }
    private func app(_ id: String?, _ file: String = "Writer", name: String? = nil, groups: [String] = []) -> InstalledApp {
        InstalledApp(path: "/Applications/\(file).app", bundleID: id, bundleName: name, groups: groups)
    }
    private func place(_ path: String, system: Bool = false) throws -> RelatedPlace {
        try #require((system ? RelatedPlace.inSystem : RelatedPlace.inHome).first { $0.path == path })
    }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    private let byName = RelatedMatch(ticked: false, note: "Matched by name only.")

    // MARK: Matching

    @Test func matchesTheIdentifierAndNoLookAlikes() throws {
        let m = RelatedMatcher(app: app("com.acme.Writer", name: "Scribe"), among: [], ownID: own)
        let prefs = try place("Preferences"), support = try place("Application Support"), caches = try place("Caches")
        let systemLogs = try place("Logs", system: true), agents = try place("LaunchAgents")
        for name in ["com.acme.Writer", "com.acme.writer.plist", "COM.ACME.WRITER.plist", "com.acme.Writer.helper.plist",
                     "com.acme.Writer.1A2B-3C.plist", "com.acme.Writer.savedState", "com.acme.Writer.binarycookies"] {
            #expect(m.match(name, at: prefs) == RelatedMatch.certain, "\(name)")
        }
        for name in ["com.acme.WriterPro.plist", "com.acme.Writer-old.plist", "com.acme.Writ.plist", "xcom.acme.Writer.plist",
                     "org.acme.Writer.plist", "com.acme", "com.acme.plist", "Writer", "Writer.plist", "My com.acme.Writer"] {
            #expect(m.match(name, at: prefs) == nil, "\(name)")
        }
        // By name: never ticked, and only where names are looked at.
        #expect(m.match("Writer", at: support) == byName)
        #expect(m.match("scribe", at: caches) == byName)
        #expect(m.match("Writer", at: systemLogs) == byName)
        #expect(m.match("Writer Backups", at: support) == nil)
        #expect(m.match("Scribe", at: agents) == nil)
        let short = RelatedMatcher(app: app("com.acme.Ed", "Ed"), among: [], ownID: own)
        #expect(short.match("Ed", at: support) == nil)
    }

    @Test func unusableIdentifiersMatchNothing() throws {
        let prefs = try place("Preferences")
        for id in ["", "nodot", "com.apple", "COM.Apple", "org.mozilla", "com..x", ".", "com.acme.", "com.ac me.x"] {
            let m = RelatedMatcher(app: app(id, "Thing"), among: [], ownID: own)
            #expect(m.match("com.apple.Safari.plist", at: prefs) == nil, "\(id)")
            #expect(m.match(id + ".plist", at: prefs) == nil, "\(id)")
        }
        // DiskRush's own files are never offered for another app.
        let tools = RelatedMatcher(app: app("com.orbs.Tools"), among: [], ownID: "com.orbs.Tools.DiskRush")
        #expect(tools.match("com.orbs.Tools.DiskRush.plist", at: prefs) == nil)
        #expect(tools.match("com.orbs.Tools.plist", at: prefs) == RelatedMatch.certain)
    }

    @Test func longestIdentifierWins() throws {
        let prefs = try place("Preferences")
        let plain = app("com.a.app", "App"), beta = app("com.a.app.beta", "App Beta")
        let m = RelatedMatcher(app: plain, among: [plain, beta], ownID: own)
        #expect(m.match("com.a.app.beta.plist", at: prefs) == nil)
        #expect(m.match("com.a.app.beta.helper.plist", at: prefs) == nil)
        #expect(m.match("com.a.app.plist", at: prefs) == RelatedMatch.certain)
        #expect(m.match("com.a.app.helper.plist", at: prefs) == RelatedMatch.certain)
        let b = RelatedMatcher(app: beta, among: [plain, beta], ownID: own)
        #expect(b.match("com.a.app.beta.plist", at: prefs) == RelatedMatch.certain)
        #expect(b.match("com.a.app.plist", at: prefs) == nil)
    }

    @Test func groupsOnlyByExactNameAndSharedOnesUnticked() throws {
        let writer = app("com.acme.Writer", groups: ["TEAM123456.com.acme.Writer", "group.com.acme.Writer.shared", "TEAM123456.group.com.acme.writer", "group.TEAM123456.com.acme.Writer",
                                                       "TEAM123456.Office", "TEAM123456.com.acme.WriterPro", "TEAM.com.acme.shared", "group.com.apple.notes"])
        let reader = app("com.acme.Reader", "Reader", groups: ["TEAM.com.acme.shared"])
        let m = RelatedMatcher(app: writer, among: [writer, reader], ownID: own)
        let containers = try place("Group Containers"), scripts = try place("Application Scripts"), prefs = try place("Preferences")
        let open = RelatedMatch(ticked: false, note: "Other apps can use this too.")
        for name in ["TEAM123456.com.acme.Writer", "group.com.acme.Writer.shared", "TEAM123456.group.com.acme.writer", "group.TEAM123456.com.acme.Writer"] {
            #expect(m.match(name, at: containers) == RelatedMatch.certain && m.match(name, at: scripts) == RelatedMatch.certain, "\(name)")
            #expect(m.match(name, at: prefs) == nil, "\(name)")
        }
        // Not named after the app, so nobody knows who else keeps things there.
        for name in ["TEAM123456.Office", "TEAM123456.com.acme.WriterPro"] {
            #expect(m.match(name, at: containers) == open && m.match(name, at: scripts) == open, "\(name)")
        }
        #expect(m.match("TEAM.com.acme.shared", at: containers) == RelatedMatch(ticked: false, note: "Reader uses this too."))
        for name in ["team123456.com.acme.writer", "TEAM123456.com.acme.Writer.x", "TEAM123456.com.acme", "group.com.apple.notes", "com.acme.Writer"] {
            #expect(m.match(name, at: containers) == nil, "\(name)")
        }
        #expect(m.match("com.acme.Writer", at: scripts) == RelatedMatch.certain)
        // The longest identifier wins here too, and the stricter notes come first.
        #expect(m.longerIdentifiers(in: "TEAM123456.group.com.acme.Writer.beta") == ["com.acme.writer.beta"])
        let beta = app("com.acme.Writer.beta", "Writer Beta")
        let both = RelatedMatcher(app: app("com.acme.Writer", groups: ["group.com.acme.Writer.beta", "group.com.acme.Writer"]), among: [beta], ownID: own)
        #expect(both.match("group.com.acme.Writer.beta", at: containers) == nil)
        #expect(both.match("group.com.acme.Writer", at: containers) == RelatedMatch.certain)
        // An identifier that starts with ten characters isn't taken for one with a team in front.
        let ten = RelatedMatcher(app: app("abcdefghij.writer"), among: [], ownID: own)
        #expect(ten.longerIdentifiers(in: "abcdefghij.writer.beta.plist") == ["abcdefghij.writer.beta"])
    }

    @Test func saysWhyAPlaceIsClosed() throws {
        let f = try Fixture()
        try f.app("Applications/Writer.app", id: "com.acme.Writer")
        try f.folder("home/Library/Containers/com.acme.Writer")
        let apps = catalog(f).apps(), writer = try #require(apps.first), closed = f.at("home/Library/Containers")
        var finder = finder(f)
        finder.refusal = { $0 == closed ? EPERM : nil }
        let without = finder.find(for: writer, among: apps, otherCopy: false)
        #expect(without.needsFullDiskAccess && !without.isPartlyClosed && without.files.isEmpty)
        finder.hasFullAccess = true
        let with = finder.find(for: writer, among: apps, otherCopy: false)
        #expect(!with.needsFullDiskAccess && with.isPartlyClosed)
    }

    @Test func secondCopyTicksNothing() throws {
        let note = "Another copy of Writer uses this."
        let m = RelatedMatcher(app: app("com.acme.Writer", groups: ["TEAM.com.acme.own"]), among: [], ownID: own, otherCopy: true)
        let prefs = try place("Preferences"), containers = try place("Group Containers"), caches = try place("Caches")
        #expect(m.match("com.acme.Writer.plist", at: prefs) == RelatedMatch(ticked: false, note: note))
        #expect(m.match("TEAM.com.acme.own", at: containers) == RelatedMatch(ticked: false, note: note))
        #expect(m.match("Writer", at: caches) == RelatedMatch(ticked: false, note: note))

        let a = app("com.acme.Writer"), b = InstalledApp(path: "/Applications/Old/Writer.app", bundleID: "COM.acme.writer")
        #expect(AppCatalog.hasOtherCopy(a, among: [a, b], registered: []))
        #expect(!AppCatalog.hasOtherCopy(a, among: [a], registered: ["/Users/x/.Trash/Writer.app", "/System/Volumes/Data/Applications/Writer.app/"]))
        #expect(AppCatalog.hasOtherCopy(a, among: [a], registered: ["/Volumes/Backup/Writer.app"]))
        #expect(!AppCatalog.hasOtherCopy(app(nil), among: [app(nil), b], registered: []))
    }

    // MARK: Listing and finding

    @Test func listingRules() throws {
        let f = try Fixture()
        try f.app("Applications/Writer.app", id: "com.acme.Writer", name: "Writer Pro")
        try f.app("Applications/Utilities/Tool.app", id: "com.acme.Tool")
        try f.app("Applications/Acme/Suite.app", id: "com.acme.Suite")
        try f.app("Applications/Writer.app/Contents/Helpers/Inner.app", id: "com.acme.Inner")
        try f.app("Applications/Acme/Deeper/TooDeep.app", id: "com.acme.Deep")
        try f.app("Applications/DiskRush.app", id: own)
        try f.app("Applications/Broken.app", id: nil)
        try f.app("home/Applications/Mine.app", id: "com.me.Mine")
        try f.file("Applications/NotAnApp.app", 10)
        try FileManager.default.createSymbolicLink(atPath: f.at("Applications/Link.app"), withDestinationPath: f.at("Applications/Writer.app"))
        try FileManager.default.createSymbolicLink(atPath: f.at("Applications/Linked"), withDestinationPath: f.at("Applications/Acme"))
        try f.file("home/Library/Preferences/com.acme.Writer.plist", 100)

        let apps = catalog(f).apps()
        #expect(apps.map(\.name) == ["Broken", "Mine", "Suite", "Tool", "Writer"])
        let writer = try #require(apps.first { $0.name == "Writer" })
        #expect(writer.bundleID == "com.acme.Writer" && writer.bundleName == "Writer Pro" && writer.version == "1.0")
        #expect(!writer.needsAdministrator)
        #expect((AppCatalog.size(of: writer.path) ?? 0) >= 4096)
        let broken = try #require(apps.first { $0.name == "Broken" })
        #expect(broken.bundleID == nil)
        #expect(finder(f).find(for: broken, among: apps, otherCopy: false).files.isEmpty)
    }

    @Test func findsOnlyInLibraryFolders() throws {
        let f = try Fixture(), lib = "home/Library/"
        try f.app("Applications/Google Chrome.app", id: "com.google.Chrome")
        let prefs = try f.file(lib + "Preferences/com.google.Chrome.plist", 100)
        try f.file(lib + "Preferences/com.google.ChromeHelper.plist", 100)
        try f.file(lib + "Preferences/ByHost/com.google.Chrome.ABC.plist", 100)
        try f.file(lib + "Application Support/Google/Chrome/Default/x", 100)
        try f.file(lib + "Application Support/Google/Other/x", 100)
        try f.file(lib + "Caches/com.google.Chrome/x", 5000)
        try f.folder(lib + "Saved Application State/com.google.Chrome.savedState")
        try f.folder(lib + "Containers/com.google.Chrome")
        try f.folder(lib + "Group Containers/EQHXZ8M8AV.group.com.google")
        let logs = try f.folder(lib + "Logs/com.google.Chrome")
        #expect(chmod(logs, 0o555) == 0)
        try f.file("home/Documents/com.google.Chrome.plist", 100)
        try f.file("home/com.google.Chrome.plist", 100)
        let system = try f.file("Library/Preferences/com.google.Chrome.plist", 100)

        let apps = catalog(f).apps()
        var chrome = try #require(apps.first)
        chrome.groups = ["EQHXZ8M8AV.group.com.google"]
        let report = finder(f).find(for: chrome, among: apps, otherCopy: false)
        let byPath = Dictionary(uniqueKeysWithValues: report.files.map { ($0.path, $0) })
        let ticked: Set<String> = [
            prefs, system, f.at(lib + "Preferences/ByHost/com.google.Chrome.ABC.plist"), f.at(lib + "Caches/com.google.Chrome"),
            f.at(lib + "Saved Application State/com.google.Chrome.savedState"), f.at(lib + "Containers/com.google.Chrome"),
        ]
        let group = f.at(lib + "Group Containers/EQHXZ8M8AV.group.com.google")
        let support = f.at(lib + "Application Support/Google/Chrome")
        #expect(Set(report.files.filter(\.ticked).map(\.path)) == ticked)
        #expect(Set(byPath.keys) == ticked.union([support, logs, group]))
        #expect(byPath[support]?.note == "Matched by name only." && byPath[group]?.note == "Other apps can use this too.")
        #expect(byPath[logs]?.needsAdministrator == true && byPath[logs]?.note == "Needs an administrator.")
        #expect((byPath[f.at(lib + "Caches/com.google.Chrome")]?.size ?? 0) >= 5000)
        #expect(!report.needsFullDiskAccess)

        // Without Full Disk Access the guarded places aren't even listed.
        let guarded = finder(f, privacy: .guarded(home: f.at("home"))).find(for: chrome, among: apps, otherCopy: false)
        #expect(guarded.needsFullDiskAccess)
        #expect(!guarded.files.contains { $0.path.contains("Containers") })
        #expect(guarded.files.contains { $0.path == prefs })
    }

    /// What macOS 27 does with the data of browsers, a folder's own permissions do here.
    @Test func saysWhatItCantLookInto() throws {
        let f = try Fixture(), lib = "home/Library/"
        try f.app("Applications/Browser.app", id: "com.acme.Browser")
        let data = try f.folder(lib + "Application Support/Browser"), cache = try f.folder(lib + "Caches/com.acme.Browser")
        let empty = try f.folder(lib + "WebKit/com.acme.Browser")
        for folder in [data, cache] { #expect(chmod(folder, 0o300) == 0) }
        defer { for folder in [data, cache] { _ = chmod(folder, 0o700) } }
        let apps = catalog(f).apps()
        let found = finder(f).find(for: try #require(apps.first), among: apps, otherCopy: false).files
        let byPath = Dictionary(uniqueKeysWithValues: found.map { ($0.path, $0) }), closed = "macOS doesn’t let other apps look inside."
        #expect(Set(byPath.keys) == [data, cache, empty])
        #expect(byPath[data]?.size == nil && byPath[data]?.note == "Matched by name only. " + closed && byPath[data]?.ticked == false)
        #expect(byPath[cache]?.size == nil && byPath[cache]?.note == closed && byPath[cache]?.ticked == true)
        #expect(byPath[empty]?.size != nil && byPath[empty]?.note == "")
    }

    @Test func leavesFilesOfAppsOutsideTheList() throws {
        let f = try Fixture(), prefs = "home/Library/Preferences/"
        let path = try f.app("Applications/Browser.app", id: "com.acme.Browser")
        let own = try f.file(prefs + "com.acme.Browser.plist", 100), helper = try f.file(prefs + "com.acme.Browser.helper.plist", 100)
        let updater = try f.file(prefs + "com.acme.Browser.updater.plist", 100), unknown = try f.file(prefs + "com.acme.Browser.1A2B.plist", 100)
        try f.file(prefs + "com.acme.Browser.canary.plist", 100)
        try f.file(prefs + "com.acme.Browser.canary.helper.plist", 100)
        let apps = catalog(f).apps(), browser = try #require(apps.first), library = f.at("home/Library")
        var finder = finder(f)
        // What macOS knows: one on another disk, a helper inside the app, and an updater the app put into a Library folder.
        finder.registered = { id in
            ["com.acme.browser.canary": ["/Volumes/Other/Browser Canary.app/"], "com.acme.browser.helper": [path + "/Contents/Helpers/Helper.app/"],
             "com.acme.browser.updater": [library + "/Application Support/Acme/Updater.app"]][id] ?? []
        }
        let found = finder.find(for: browser, among: apps, otherCopy: false).files
        #expect(Set(found.filter(\.ticked).map(\.path)) == [own, helper, updater, unknown])
        #expect(found.count == 4)
    }

    // MARK: Moving

    @Test func trashAndPutBack() throws {
        let f = try Fixture(), u = uninstaller(f)
        let path = try f.app("Applications/Writer.app", id: "com.acme.Writer")
        let pref = try f.file("home/Library/Preferences/com.acme.Writer.plist", 100)
        let cache = try f.file("home/Library/Caches/com.acme.Writer/x", 5000)
        let apps = catalog(f).apps(), writer = try #require(apps.first)
        let files = finder(f).find(for: writer, among: apps, otherCopy: false).files
        #expect(files.count == 2)
        // The cache is left unticked by the person.
        let result = u.uninstall(writer, files: files.filter { $0.ticked && $0.group != .caches })
        #expect(result.appMoved && result.appFailure == nil && result.leftovers.isEmpty && result.trashed.count == 2)
        #expect(!exists(path) && !exists(pref) && exists(cache))
        #expect(u.putBack(result.trashed).isEmpty)
        #expect(exists(path + "/Contents/MacOS/main") && exists(pref))
    }

    @Test func appFailsSoNothingElseMoves() throws {
        let f = try Fixture(), u = uninstaller(f)
        let path = try f.app("Applications/Writer.app", id: "com.acme.Writer")
        let pref = try f.file("home/Library/Preferences/com.acme.Writer.plist", 100)
        let apps = catalog(f).apps(), writer = try #require(apps.first)
        let files = finder(f).find(for: writer, among: apps, otherCopy: false).files
        // Swapped for something else since it was listed.
        #expect(rename(path, f.at("Writer-old.app")) == 0)
        try f.app("Applications/Writer.app", id: "com.acme.Writer")
        let result = u.uninstall(writer, files: files)
        #expect(result.appFailure == .changed && !result.appMoved)
        #expect(result.files.isEmpty && result.trashed.isEmpty && result.leftovers.count == 1)
        #expect(exists(path) && exists(pref))
    }

    @Test func relatedFilesOnceTheAppIsGone() throws {
        let f = try Fixture(), u = uninstaller(f)
        let path = try f.app("Applications/Writer.app", id: "com.acme.Writer")
        let pref = try f.file("home/Library/Preferences/com.acme.Writer.plist", 100)
        let apps = catalog(f).apps(), writer = try #require(apps.first)
        let files = finder(f).find(for: writer, among: apps, otherCopy: false).files
        // As if Finder had moved it with an administrator.
        #expect(rename(path, f.at("Writer-moved.app")) == 0)
        let result = u.moveFiles(files.filter(\.ticked))
        #expect(result.app == nil && result.trashed.count == 1 && !exists(pref))
        #expect(u.putBack(result.trashed).isEmpty && exists(pref))
    }
}
