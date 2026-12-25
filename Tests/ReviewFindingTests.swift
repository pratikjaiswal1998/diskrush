import Darwin
import Foundation
import Testing

/// One test for each defect that the outside code review found and that turned out to be real.
struct ReviewFindingTests {
    private let rules = ProtectionRules(home: "/Users/me", ownBundle: "/Applications/Orbs.app")
    private func candidate(_ path: String) throws -> TrashCandidate {
        TrashCandidate(path: path, key: try #require(TrashService.identity(path)), facts: ItemFacts())
    }

    // 1: a folder kept alive by the hard link table pointed at its freed parent.
    @Test func linkTableSurvivesTrashedFolders() throws {
        let f = try Fixture()
        let one = try f.file("b/sub/drop", 2 * MB); try f.folder("a")
        #expect(link(one, f.at("a/keep")) == 0)
        // Whichever name was counted first, the folder with the other one must work afterwards.
        for (gone, stays) in [("a", "b"), ("b", "a")] {
            let result = try f.scan()
            result.root.child(gone)?.detach()
            for holder in result.links.values { _ = holder.scanPath }
            let left = try #require(result.root.child(stays))
            let fresh = try result.prepareRescan(of: left).run()
            #expect(fresh.root.allocated == Int64(2 * MB))
        }
    }

    // 2: put back followed a folder that had been swapped for a link.
    @Test func putBackDoesNotFollowASwappedFolder() throws {
        let f = try Fixture()
        try f.file("work/item", 1000); try f.folder("elsewhere"); try f.folder("bin")
        let key = try #require(TrashService.identity(f.at("work/item")))
        try FileManager.default.moveItem(atPath: f.at("work/item"), toPath: f.at("bin/item"))
        try FileManager.default.moveItem(atPath: f.at("work"), toPath: f.at("work-old"))
        #expect(symlink(f.at("elsewhere"), f.at("work")) == 0)
        let back = TrashService(rules: rules).putBack([TrashedItem(originalPath: f.at("work/item"), trashURL: URL(filePath: f.at("bin/item")), key: key)])
        if case .success = back[0].result { Issue.record("it was put somewhere else") }
        #expect(!FileManager.default.fileExists(atPath: f.at("elsewhere/item")) && FileManager.default.fileExists(atPath: f.at("bin/item")))
    }

    // 3: protection when the home folder or the app is reached through a link, for root, and with ".." after /tmp.
    @Test func protectionKnowsTheRealHome() throws {
        let f = try Fixture()
        try f.folder("disk/me/Library/Keychains"); try f.folder("disk/Apps/Orbs.app"); try f.folder("Users")
        #expect(symlink(f.at("disk/me"), f.at("Users/me")) == 0 && symlink(f.at("disk/Apps"), f.at("Apps")) == 0)
        let linked = ProtectionRules(home: f.at("Users/me"), ownBundle: f.at("Apps/Orbs.app"))
        for path in ["disk/me", "disk/me/Library", "disk/me/Library/Keychains/x", "Users/me/Library", "disk/Apps/Orbs.app", "Apps/Orbs.app"] {
            #expect(linked.verdict(path: f.at(path)).level == .locked, "\(path)")
        }
        #expect(ProtectionRules(home: "/", ownBundle: "").verdict(path: "/Users/other/file").level == .locked)
        #expect(rules.verdict(path: "/tmp/../tftpboot/x").level == .locked)
        #expect(rules.verdict(path: "/tmp/x").level != .locked)
    }

    // 4: other file systems have no private size.
    @Test func filesOnOtherDisksComeBack() throws {
        let f = try Fixture()
        try f.folder("disk")
        func hdiutil(_ arguments: String...) throws -> Bool {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/hdiutil")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try process.run(); process.waitUntilExit()
            return process.terminationStatus == 0
        }
        try #require(try hdiutil("create", "-size", "20m", "-fs", "HFS+", "-volname", "OrbsTest", f.at("image.dmg")))
        try #require(try hdiutil("attach", f.at("image.dmg"), "-nobrowse", "-mountpoint", f.at("disk")))
        defer { _ = try? hdiutil("detach", f.at("disk"), "-force") }
        try f.file("disk/d/a", 3 * MB)
        sync()
        #expect(Reclaim.bytes(of: [try candidate(f.at("disk/d"))]) == Int64(3 * MB))
        #expect(Reclaim.bytes(of: [try candidate(f.at("disk/d/a"))]) == Int64(3 * MB))
    }

    // 5 and 6: what really comes back.
    @Test func nestedItemsCountOnce() throws {
        let f = try Fixture()
        let a = try f.file("d/a", 4 * MB); try f.folder("e")
        #expect(link(a, f.at("e/b")) == 0)
        sync()
        #expect(Reclaim.bytes(of: [try candidate(f.at("d")), try candidate(a)]) == 0)
    }
    @Test func hardLinkedClonesComeBackTogether() throws {
        let f = try Fixture()
        let a = try f.file("d/a", 4 * MB)
        #expect(clonefile(a, f.at("d/c"), 0) == 0 && link(a, f.at("d/b")) == 0)
        sync()
        #expect(Reclaim.bytes(of: [try candidate(f.at("d"))]) == Int64(4 * MB))
    }
    @Test func changedClonesNeverPromiseTooMuch() throws {
        let f = try Fixture()
        let a = try f.file("d/a", 8 * MB)
        #expect(clonefile(a, f.at("d/b"), 0) == 0)
        let handle = try FileHandle(forUpdating: URL(filePath: a))
        try handle.write(contentsOf: Data((0..<(2 * MB)).map { _ in UInt8.random(in: 0...255) })); try handle.synchronize(); try handle.close()
        sync()
        // 10 MB would come back. macOS no longer says that the two belong together, only that each has
        // 2 MB to itself, so that is all that can be promised.
        #expect(Reclaim.bytes(of: [try candidate(f.at("d"))]) == Int64(4 * MB))
    }

    // 7: both names of a small hard-linked file were taken off the folder's total.
    @Test func smallHardLinksCountOnceInTheList() throws {
        let f = try Fixture()
        let one = try f.file("a/one", 500_000); try f.folder("b")
        #expect(link(one, f.at("a/two")) == 0 && link(one, f.at("b/three")) == 0)
        let result = try f.scan()
        for name in ["a", "b"] {
            let node = try #require(result.root.child(name))
            let files = try SmallFile.list(in: node.scanPath, links: result.links, holder: node)
            #expect(files.reduce(0) { $0 + $1.allocated } == node.smallAllocated)
            #expect(files.count == node.smallCount)
        }
    }

    // 8: very long paths below a link.
    @Test func veryLongPathsBelowALinkOpen() throws {
        let f = try Fixture()
        try f.folder("real"); #expect(symlink(f.at("real"), f.at("link")) == 0)
        var path = f.at("link"), fd = open(f.at("real"), O_RDONLY | O_DIRECTORY)
        let part = String(repeating: "x", count: 200)
        for _ in 0..<7 {
            #expect(mkdirat(fd, part, 0o755) == 0)
            let next = openat(fd, part, O_RDONLY | O_DIRECTORY); close(fd); fd = next
            path += "/" + part
        }
        close(fd)
        let opened = DirectoryOpener.open(path)
        #expect(opened >= 0)
        if opened >= 0 { close(opened) }
    }

    // 9: /usr/local lives on the other half of the startup disk, but it isn't a separate disk.
    @Test func firmlinksAreNotOtherDisks() throws {
        let fd = DirectoryOpener.open("/usr"); defer { close(fd) }
        var local: BulkEntry?
        _ = BulkReader(bufferSize: 65536).read(fd) { if $0.name == "local" { local = $0; local?.nameBytes = UnsafeRawBufferPointer(start: nil, count: 0) } }
        let entry = try #require(local)
        #expect(entry.mountStatus == 0 && entry.flags & StatFlag.firmlink != 0)
        let result = try DiskScanner().scan("/usr")
        #expect(result.root.child("local")?.traits.contains(.mountPoint) == false)
    }

    // 10
    @Test func guardedFoldersAreRecognisedHoweverTheyAreWritten() {
        let guarded = PrivacyPaths.guarded(home: "/Users/me/")
        #expect(guarded.contains("/Users/me/Library/Mail") && guarded.contains("/Users/me/Pictures/Family.PhotosLibrary"))
        #expect(!guarded.contains("/Users/me/Library/Caches"))
    }
    @Test func aTrailingSlashChangesNothing() throws {
        let f = try Fixture()
        try f.file("a/big", 2 * MB)
        let result = try DiskScanner().scan(f.path + "/")
        #expect(result.root.child("a/big")?.scanPath == f.at("a/big"))
    }

    // 12
    @Test func reclaimStopsWhenCancelled() async throws {
        let f = try Fixture()
        let items = [try candidate(try f.file("d/a", 1000))]
        let task = Task { () -> Int64? in
            while !Task.isCancelled { await Task.yield() }
            return Reclaim.bytes(of: items)
        }
        task.cancel()
        #expect(await task.value == nil)
    }

    // 13: letting go of a very deep tree overflowed the stack.
    @Test func veryDeepTreesCanBeReleased() async {
        await Task.detached {
            let root = Node(name: "/", parent: nil, traits: .directory)
            var node = root
            for _ in 0..<200_000 { let child = Node(name: "x", parent: node, traits: .directory); node.children = [child]; node = child }
            #expect(node.parent != nil)
        }.value
    }

    // 14
    @Test func recordsWithUnknownFieldsAreRefused() {
        func record(common: UInt32, volume: UInt32 = 0) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 64)
            func put(_ value: UInt32, _ at: Int) { withUnsafeBytes(of: value) { for (i, b) in $0.enumerated() { bytes[at + i] = b } } }
            put(64, 0); put(common, 4); put(volume, 8); put(8, 24); put(2, 28); bytes[32] = 65
            return bytes
        }
        func parses(_ bytes: [UInt8]) -> Bool { bytes.withUnsafeBytes { BulkReader.parse($0) != nil } }
        #expect(parses(record(common: 0x8000_0001)))
        #expect(!parses(record(common: 0x8000_0005)) && !parses(record(common: 1)) && !parses(record(common: 0x8000_0001, volume: 1)))
    }
}
