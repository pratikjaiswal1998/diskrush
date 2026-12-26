import XCTest

@MainActor
final class AppsModelTests: XCTestCase {
    private func model(_ demo: AppsDemo) -> AppsModel {
        let rules = ProtectionRules(home: "/Users/demo", ownBundle: "/Applications/DiskRush.app")
        let model = AppsModel(home: "/Users/demo", folders: [], rules: rules, demo: demo)
        model.open()
        return model
    }
    private func app(_ name: String, _ id: String, _ number: UInt64) -> InstalledApp {
        InstalledApp(path: "/Applications/\(name).app", bundleID: id, version: "1.0", key: FileKey(device: 1, fileID: number))
    }
    private func file(_ path: String, _ size: Int64, ticked: Bool = true, admin: Bool = false) -> RelatedFile {
        RelatedFile(path: path, group: .caches, key: FileKey(device: 1, fileID: 100 + UInt64(size)), facts: ItemFacts(), size: size,
                    ticked: ticked && !admin, note: admin ? "Needs an administrator." : ticked ? "" : "Matched by name only.", needsAdministrator: admin)
    }
    private func until(_ done: () -> Bool) async {
        var waited = 0
        while !done(), waited < 1000 { waited += 1; try? await Task.sleep(for: .milliseconds(10)) }
    }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    /// The real thing over a temp folder, with its first app chosen.
    private func onDisk(_ f: Fixture, home: String = "home") async -> AppsModel {
        let rules = ProtectionRules(home: f.at(home), ownBundle: "/Applications/DiskRush.app")
        let apps = AppsModel(home: f.at(home), folders: [f.at("Applications")], rules: rules)
        apps.open()
        await until { !apps.installed.isEmpty }
        apps.choose(apps.installed.first)
        await until { apps.phase == .ready && apps.appSize != nil }
        return apps
    }
    /// One ticked file, one only matched by name, one that needs an administrator.
    private func example() -> (InstalledApp, AppsDemo) {
        let thing = app("Thing", "com.example.thing", 1)
        let files = [file("/Users/demo/Library/Caches/com.example.thing", 300),
                     file("/Users/demo/Library/Application Support/Thing", 50, ticked: false),
                     file("/Library/PrivilegedHelperTools/com.example.thing.helper", 7, admin: true)]
        return (thing, AppsDemo(installed: [thing], sizes: [thing.path: 1000], related: [thing.path: RelatedReport(files: files)]))
    }

    func testTicksAndTotals() async {
        let (thing, demo) = example()
        let apps = model(demo)
        apps.choose(thing)
        await until { apps.phase == .ready }
        XCTAssertEqual(apps.tickedSize, 300)
        XCTAssertEqual(apps.total, 1300)
        apps.toggle(apps.files[1])
        XCTAssertEqual(apps.total, 1350)
        apps.toggle(apps.files[2])
        XCTAssertEqual(apps.total, 1350, "what needs an administrator can't be ticked")
    }

    func testOneClickLeavesOnlyTheAppAndTheNextBringsTheTicksBack() async {
        let (thing, demo) = example()
        let apps = model(demo)
        apps.choose(thing)
        await until { apps.phase == .ready }
        XCTAssertEqual(apps.ticks, .partly)
        apps.toggleAll()
        XCTAssertEqual(apps.ticks, .off)
        XCTAssertEqual(apps.total, 1000)
        apps.toggleAll()
        XCTAssertEqual(apps.tickedSize, 300)
    }

    func testALateAnswerNeverShowsUnderTheAppChosenNow() async {
        let slow = app("Slow", "com.example.slow", 1), fast = app("Fast", "com.example.fast", 2)
        let apps = model(AppsDemo(installed: [slow, fast]))
        apps.lookup = { app, _ in
            if app.bundleID == "com.example.slow" { _ = await Waiting.elsewhere { usleep(300_000) } }
            return RelatedReport(files: [RelatedFile(path: "/Users/demo/Library/Caches/" + (app.bundleID ?? ""), group: .caches,
                                                     key: FileKey(device: 1, fileID: 5), facts: ItemFacts(), size: 1, ticked: true)])
        }
        apps.choose(slow)
        apps.choose(fast)
        await until { apps.phase == .ready }
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(apps.chosen?.id, fast.id)
        XCTAssertEqual(apps.files.map(\.path), ["/Users/demo/Library/Caches/com.example.fast"])
    }

    func testDemoTouchesNothingOnDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AppsModelTests-\(UUID().uuidString)")
        let cache = folder.appending(path: "com.example.thing")
        try FileManager.default.createDirectory(at: folder.appending(path: "Thing.app/Contents"), withIntermediateDirectories: true)
        try Data("cache".utf8).write(to: cache)
        defer { try? FileManager.default.removeItem(at: folder) }
        let thing = InstalledApp(path: folder.appending(path: "Thing.app").path(percentEncoded: false), bundleID: "com.example.thing", key: FileKey(device: 1, fileID: 1))
        let cachePath = cache.path(percentEncoded: false)
        let apps = model(AppsDemo(installed: [thing], sizes: [thing.path: 10], related: [thing.path: RelatedReport(files: [file(cachePath, 1)])]))
        apps.choose(thing)
        await until { apps.phase == .ready }
        apps.uninstall()
        await until { apps.phase == .done }
        XCTAssertEqual(apps.done?.trashed.count, 2)
        XCTAssertEqual(apps.done?.size, 11)
        XCTAssertTrue(FileManager.default.fileExists(atPath: thing.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cachePath))
        XCTAssertFalse(apps.changedDisk, "a demo never asks for a new scan")
        apps.putBack()
        await until { apps.phase == .ready }
        XCTAssertEqual(apps.installed.map(\.id), [thing.id])
    }

    /// The real thing, with a made-up app in a temp folder: list, choose, uninstall, put back.
    func testUninstallAndPutBackOnDisk() async throws {
        let f = try Fixture()
        let path = try f.app("Applications/Thing.app", id: "com.example.orbs.thing")
        let pref = try f.file("home/Library/Preferences/com.example.orbs.thing.plist", 5000)
        let cache = try f.file("home/Library/Caches/com.example.orbs.thing/x", 5000)
        let other = try f.file("home/Library/Caches/com.example.orbs.thing2/x", 5000)
        let apps = await onDisk(f)
        XCTAssertEqual(apps.files.filter(\.ticked).count, 2)
        apps.uninstall()
        XCTAssertTrue(apps.isBusy)
        await until { apps.phase == .done }
        XCTAssertFalse(exists(path) || exists(pref) || exists(cache))
        XCTAssertTrue(exists(other) && apps.changedDisk && apps.installed.isEmpty)
        apps.putBack()
        await until { apps.phase == .ready }
        XCTAssertTrue(exists(path) && exists(pref) && exists(cache))
        XCTAssertFalse(apps.changedDisk)
        XCTAssertEqual(apps.chosen?.path, path)
    }

    func testAnUpdateIsNotGoneButAnAppInTheTrashIs() async throws {
        let f = try Fixture()
        let path = try f.app("Applications/Thing.app", id: "com.example.orbs.thing")
        let pref = try f.file("home/Library/Preferences/com.example.orbs.thing.plist", 5000)
        let apps = await onDisk(f)
        XCTAssertEqual(rename(path, f.at("old")), 0)
        try f.app("Applications/Thing.app", id: "com.example.orbs.thing")
        apps.appBecameActive()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(apps.isGone)
        XCTAssertEqual(rename(path, f.at("gone")), 0)
        apps.appBecameActive()
        await until { apps.isGone }
        XCTAssertTrue(apps.isGone && apps.files.count == 1)
        // Back from the Trash, and DiskRush hasn't noticed yet: it still needs its files.
        XCTAssertEqual(rename(f.at("gone"), path), 0)
        apps.moveRelatedFiles()
        await until { !apps.isGone && apps.phase == .ready }
        XCTAssertTrue(exists(pref) && apps.done == nil)
        XCTAssertEqual(apps.installed.map(\.path), [path])
        XCTAssertEqual(apps.chosen?.path, path)
    }

    func testAnAppThatWentInFinderIsNoticedWhenChosen() async throws {
        let f = try Fixture()
        try f.app("Applications/Alpha.app", id: "com.example.orbs.alpha")
        let beta = try f.app("Applications/Beta.app", id: "com.example.orbs.beta")
        let pref = try f.file("home/Library/Preferences/com.example.orbs.beta.plist", 5000)
        let apps = await onDisk(f)
        XCTAssertEqual(rename(beta, f.at("gone")), 0)
        apps.choose(apps.installed.first { $0.name == "Beta" })
        await until { apps.isGone && apps.phase == .ready }
        XCTAssertTrue(apps.isGone)
        apps.moveRelatedFiles()
        await until { apps.phase == .done }
        XCTAssertFalse(exists(pref))
        apps.putBack()
        await until { apps.phase == .ready }
        XCTAssertTrue(exists(pref) && apps.isGone)
    }

    /// Between being picked and being uninstalled an open app saves its settings, which makes a new file each time, and some
    /// even update themselves.
    func testWhatChangedMeanwhileStillGoes() async throws {
        let f = try Fixture()
        let path = try f.app("Applications/Thing.app", id: "com.example.orbs.thing")
        let pref = try f.file("home/Library/Preferences/com.example.orbs.thing.plist", 5000)
        let cache = try f.file("home/Library/Caches/com.example.orbs.thing/x", 5000)
        let apps = await onDisk(f)
        try Data(repeating: 7, count: 6000).write(to: URL(filePath: pref), options: .atomic)
        XCTAssertEqual(rename((cache as NSString).deletingLastPathComponent, f.at("cleared")), 0)
        XCTAssertEqual(rename(path, f.at("old")), 0)
        try f.app("Applications/Thing.app", id: "com.example.orbs.thing")
        apps.uninstall()
        await until { apps.phase == .done }
        XCTAssertFalse(exists(path) || exists(pref))
        XCTAssertEqual(apps.done?.leftovers, [], "a cache that is gone already didn't stay")
        apps.putBack()
        await until { apps.phase == .ready }
        XCTAssertTrue(exists(path) && exists(pref) && apps.problem == nil)
    }

    func testAnotherAppInItsPlaceStays() async throws {
        let f = try Fixture()
        let path = try f.app("Applications/Thing.app", id: "com.example.orbs.thing")
        let pref = try f.file("home/Library/Preferences/com.example.orbs.thing.plist", 5000)
        let apps = await onDisk(f)
        XCTAssertEqual(rename(path, f.at("old")), 0)
        try f.app("Applications/Thing.app", id: "com.example.orbs.other")
        apps.uninstall()
        await until { apps.phase == .done }
        XCTAssertTrue(exists(path) && exists(pref) && apps.done?.trashed.isEmpty == true)
    }

    func testTheSizeIsRightWhenALinkLeadsToTheHomeFolder() async throws {
        let f = try Fixture()
        try f.app("Applications/Thing.app", id: "com.example.orbs.thing")
        try f.file("home/Library/Caches/com.example.orbs.thing/x", 500_000)
        try FileManager.default.createSymbolicLink(atPath: f.at("linked"), withDestinationPath: f.at("home"))
        let apps = await onDisk(f, home: "linked"), total = apps.total
        XCTAssertGreaterThan(total, 500_000)
        apps.uninstall()
        await until { apps.phase == .done }
        XCTAssertEqual(apps.done?.size, total)
        apps.putBack()
        await until { apps.phase == .ready }
    }
}
