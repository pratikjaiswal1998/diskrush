import Darwin
import Foundation
import Testing

struct ScannerTests {
    @Test func totalsMatchDu() throws {
        let f = try Fixture()
        try f.file("a/big.mov", 3 * MB)
        try f.file("a/small.txt", 5000)
        try f.file("b/ünïcödé 🎬/映画 👩‍👩‍👧.mp4", 2 * MB)
        try f.file("Thing.app/Contents/MacOS/Thing", 2 * MB)
        try f.folder("empty")
        try f.file((0..<60).map { "deep\($0)" }.joined(separator: "/") + "/end.bin", 9000)
        try f.file("links/one", 2 * MB)
        #expect(link(f.at("links/one"), f.at("a/two")) == 0)
        #expect(link(f.at("links/one"), f.at("b/three")) == 0)
        #expect(symlink(f.path, f.at("a/loop")) == 0)
        #expect(symlink("/", f.at("rootlink")) == 0)
        let sparse = open(f.at("sparse.img"), O_CREAT | O_RDWR, 0o644)
        #expect(ftruncate(sparse, 5 << 30) == 0)
        close(sparse)

        let result = try f.scan()
        #expect(result.root.allocated == (try f.du()))
        #expect(result.root.children.reduce(result.root.smallAllocated) { $0 + $1.allocated } == result.root.allocated)
        #expect(result.root.logical >= 5 << 30)
        #expect(result.root.child("empty")?.allocated == 0)
        #expect(result.root.child("b/ünïcödé 🎬/映画 👩‍👩‍👧.mp4") != nil)
        #expect(result.root.children.map(\.allocated) == result.root.children.map(\.allocated).sorted(by: >))
        #expect(result.links.count == 1)
        #expect(result.progress.bytes == result.root.allocated)
        #expect((0..<9).reduce(Int64(0)) { $0 + result.root.kindBytes[$1] } == result.root.allocated)
    }

    @Test func pathLongerThanPathMax() throws {
        let f = try Fixture()
        let part = String(repeating: "x", count: 200)
        var fd = open(f.path, O_RDONLY)
        for _ in 0..<8 {
            #expect(mkdirat(fd, part, 0o755) == 0)
            let next = openat(fd, part, O_RDONLY)
            close(fd); fd = next
        }
        let out = openat(fd, "file.bin", O_CREAT | O_WRONLY, 0o644)
        let data = [UInt8](repeating: 7, count: 2 * MB)
        #expect(write(out, data, data.count) == data.count)
        close(out); close(fd)
        #expect(try f.scan().root.allocated >= Int64(2 * MB))
    }

    @Test func unreadableFolderIsCounted() throws {
        let f = try Fixture()
        try f.file("secret/x", 2 * MB)
        #expect(chmod(f.at("secret"), 0) == 0)
        let result = try f.scan()
        #expect(result.progress.unreadable == 1)
        #expect(result.root.child("secret")?.traits.contains(.unreadable) == true)
    }

    @Test func packagesAreOneItemButKeepTheirContents() throws {
        let f = try Fixture()
        try f.file("My.app/Contents/Resources/movie.mov", 2 * MB)
        try f.file("My.app/Contents/Frameworks/In.framework/In", 2 * MB)
        try f.file("Lib.photoslibrary/originals/1.heic", 3 * MB)
        let result = try f.scan()
        let app = try #require(result.root.child("My.app"))
        #expect(app.isPackage && app.dominantKind == .app)
        #expect(app.child("Contents/Resources/movie.mov") != nil)
        #expect(result.root.child("Lib.photoslibrary")?.dominantKind == .photo)
        let biggest = BiggestQuery(minimumSize: Int64(MB)).run(on: result.root)
        #expect(biggest.map(\.name).sorted() == ["Lib.photoslibrary", "My.app"])
        #expect(Set(result.progress.finds.map(\.node.name)) == ["My.app", "Lib.photoslibrary"])
        #expect(result.progress.finds.first { $0.node === app }?.size == app.allocated)
    }

    @Test func kinds() throws {
        let f = try Fixture()
        try f.file("web/node_modules/lib/clip.mp4", 2 * MB)
        try f.file("Library/Developer/Xcode/thing.zip", 2 * MB)
        try f.file("models/weights.bin", 51 * MB)
        try f.file("other/weights.bin", 51 * MB)
        try f.file("x/llama.GGUF", 51 * MB)
        try f.file("x/song.m4a", 2 * MB)
        let root = try f.scan().root
        #expect(root.child("web")?.dominantKind == .developer)
        #expect(root.child("Library/Developer/Xcode/thing.zip")?.dominantKind == .developer)
        #expect(root.child("models/weights.bin")?.dominantKind == .aiModel)
        #expect(root.child("other/weights.bin")?.dominantKind == .other)
        #expect(root.child("x/llama.GGUF")?.dominantKind == .aiModel)
        #expect(root.child("x/song.m4a")?.dominantKind == .audio)
    }

    @Test func biggestQueryFilters() throws {
        let f = try Fixture()
        try f.file("old.mov", 3 * MB); try f.file("new.mov", 4 * MB); try f.file("pic.jpg", 2 * MB)
        var times = [timeval(tv_sec: 1_000_000_000, tv_usec: 0), timeval(tv_sec: 1_000_000_000, tv_usec: 0)]
        #expect(utimes(f.at("old.mov"), &times) == 0)
        let root = try f.scan().root
        var q = BiggestQuery(minimumSize: Int64(MB))
        #expect(q.run(on: root).map(\.name) == ["new.mov", "old.mov", "pic.jpg"])
        q.kinds = [.video]; q.notModifiedSince = Date(timeIntervalSince1970: 1_500_000_000)
        #expect(q.run(on: root).map(\.name) == ["old.mov"])
        q = BiggestQuery(limit: 1, minimumSize: Int64(MB)); q.nameContains = "PIC"
        #expect(q.run(on: root).map(\.name) == ["pic.jpg"])
    }

    @Test func skippedPathsAreUnreadable() throws {
        let f = try Fixture()
        try f.file("Library/Containers/a", 2 * MB); try f.file("keep/a", 2 * MB); try f.file("P.photoslibrary/a", 2 * MB)
        var options = ScanOptions(); options.skip = .guarded(home: f.path)
        let result = try DiskScanner(options: options).scan(f.path)
        #expect(result.progress.unreadable == 2)
        #expect(result.root.allocated == result.root.child("keep")?.allocated)
    }

    @Test func rescanPicksUpChangesAndKeepsHardLinksSingle() throws {
        let f = try Fixture()
        try f.file("a/one", 2 * MB); try f.file("b/x.mov", 2 * MB)
        #expect(link(f.at("a/one"), f.at("b/two")) == 0)
        var result = try f.scan()
        try f.file("b/sub/new.mov", 5 * MB)
        let b = try #require(result.root.child("b"))
        result.apply(try result.prepareRescan(of: b).run(), to: b)
        #expect(result.root.allocated == (try f.du()))
        #expect(b.child("sub/new.mov")?.parent?.parent === b)
        #expect(b.child("sub/new.mov")?.scanPath == f.at("b/sub/new.mov"))
        let again = try result.prepareRescan(of: b).run()
        result.apply(again, to: b)
        #expect(result.root.allocated == (try f.du()))
        #expect(result.links.count == 1)
    }

    @Test func detachAndAttachUpdateTotals() throws {
        let f = try Fixture()
        try f.file("a/b/big.mov", 4 * MB); try f.file("a/keep.mov", 2 * MB); try f.folder("trash")
        let root = try f.scan().root
        let total = root.allocated
        let item = try #require(root.child("a/b/big.mov")), home = try #require(item.parent)
        item.detach()
        #expect(root.allocated == total - item.allocated && root.child("a")?.fileCount == 1)
        home.attach(item)
        #expect(root.allocated == total && root.kindBytes[0] == total)
    }

    @Test func smallFilesOnDemand() throws {
        let f = try Fixture()
        try f.file("s.txt", 9000); try f.file("t.jpg", 90000); try f.file("big.mov", 2 * MB); try f.folder("d")
        let root = try f.scan().root
        let list = try SmallFile.list(in: f.path)
        #expect(list.map(\.name) == ["t.jpg", "s.txt"])
        #expect(list.reduce(0) { $0 + $1.allocated } == root.smallAllocated && root.smallCount == 2)
        #expect(list.first?.kind == .photo)
    }

    @Test func cancelStops() throws {
        let scanner = DiskScanner()
        scanner.cancel()
        #expect(throws: ScanError.cancelled) { try scanner.scan("/usr/share") }
    }

    /// Timed from the moment it is asked for until the scan has really stopped.
    @Test func cancelWhileRunning() throws {
        var options = ScanOptions()
        options.workers = 1 // so that it can't finish first
        let scanner = DiskScanner(options: options)
        let asked = Guarded<ContinuousClock.Instant?>(nil)
        #expect(throws: ScanError.cancelled) {
            try scanner.scan("/System/Library") { _ in
                guard asked.value == nil else { return }
                asked.value = .now
                scanner.cancel()
            }
        }
        #expect(try ContinuousClock.now - #require(asked.value) < .seconds(5))
    }

    @Test func endingTheStreamEndsTheScan() async {
        for await event in DiskScanner.events(folder: "/System/Library") { if case .progress = event { break } }
    }

    @Test func chosenLinkIsFollowedOnce() throws {
        let f = try Fixture()
        try f.file("real/a.bin", 2 * MB)
        try f.file("other/b.bin", 3 * MB)
        #expect(symlink("real", f.at("link")) == 0)
        #expect(symlink(f.at("other"), f.at("real/inside")) == 0)
        #expect(symlink("nowhere", f.at("broken")) == 0)
        #expect(symlink("/", f.at("disk")) == 0)
        let real = try #require(ProtectionRules.realPath(f.at("real")))
        #expect(DiskScanner.chosenFolder(f.at("link")) == real)
        #expect(DiskScanner.chosenFolder(f.at("link") + "/") == real)
        #expect(DiskScanner.chosenFolder(f.at("real")) == f.at("real"))
        #expect(DiskScanner.chosenFolder(f.at("broken")) == f.at("broken"))
        #expect(DiskScanner.chosenFolder(f.at("disk")) == "/")
        // The link inside stays a link, and a scan by itself still refuses one.
        let result = try DiskScanner().scan(DiskScanner.chosenFolder(f.at("link")))
        #expect(result.root.name == real && result.root.allocated == 2 * MB)
        #expect(throws: ScanError.self) { try DiskScanner().scan(f.at("link")) }
    }

    @Test func missingFolderFails() {
        #expect(throws: ScanError.notReadable(ENOENT)) { try DiskScanner().scan("/nope/nothing") }
    }

    @Test func syntheticItemsMakeTheDiskAddUp() {
        let root = Node(name: PathMapper.dataVolume, parent: nil, traits: .directory)
        let users = Node(name: "Users", parent: root, traits: .directory)
        users.smallAllocated = 600; root.children = [users]; root.resumTree()
        let usage = VolumeUsage(containerTotal: 5000, containerFree: 3000, volumeUsed: 1500)
        DiskScanner.setSynthetic(in: root, usage: usage)
        #expect(root.allocated == 2000)
        DiskScanner.setSynthetic(in: root, usage: usage)
        #expect(root.allocated == 2000 && root.children.count == 3)
        DiskScanner.setSynthetic(in: root, usage: VolumeUsage(containerTotal: 5000, containerFree: 4000, volumeUsed: 500))
        #expect(root.child(DiskScanner.hiddenName)?.allocated == 0)
    }

    @Test func malformedRecordsAreRejected() {
        for size in [0, 10, 24, 30] {
            let bytes = [UInt8](repeating: 0xFF, count: size)
            #expect(bytes.withUnsafeBytes { BulkReader.parse($0) == nil })
        }
    }

    @Test func pathMapping() {
        let m = PathMapper(firmlinks: ["/Users", "/usr/local"])
        #expect(m.display("/System/Volumes/Data/Users/x") == "/Users/x")
        #expect(m.display("/System/Volumes/Data") == "/")
        #expect(m.display("/System/Volumes/Data/.Spotlight-V100") == "/System/Volumes/Data/.Spotlight-V100")
        #expect(m.display("/System/Volumes/Data/Usersx") == "/System/Volumes/Data/Usersx")
        #expect(m.display("/System/Volumes/Database/Users") == "/System/Volumes/Database/Users")
        #expect(m.display("/Users/x") == "/Users/x")
    }
}
