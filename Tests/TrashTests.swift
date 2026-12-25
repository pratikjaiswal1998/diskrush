import Darwin
import Foundation
import Testing

/// These really move files to the Trash, but only dummies made here, and put them back.
struct TrashTests {
    private func service(_ f: Fixture) -> TrashService {
        TrashService(rules: ProtectionRules(home: f.at("home"), ownBundle: "/Applications/Orbs.app"))
    }
    private func candidate(_ path: String, _ facts: ItemFacts = ItemFacts()) throws -> TrashCandidate {
        TrashCandidate(path: path, key: try #require(TrashService.identity(path)), facts: facts)
    }

    @Test func trashAndPutBack() throws {
        let f = try Fixture(), s = service(f)
        let file = try f.file("home/stuff/orbs-dummy-\(UUID().uuidString).bin", 5000)
        try f.file("home/pile-\(UUID().uuidString)/inner.bin", 5000)
        let folder = try #require(try FileManager.default.contentsOfDirectory(atPath: f.at("home")).first { $0.hasPrefix("pile") })
        let outcomes = s.moveToTrash([try candidate(file), try candidate(f.at("home/" + folder))])
        let moved = try outcomes.map { try $0.result.get() }
        #expect(moved.count == 2 && !FileManager.default.fileExists(atPath: file))
        let back = s.putBack(moved)
        for item in back { #expect(throws: Never.self) { try item.result.get() } }
        #expect(FileManager.default.fileExists(atPath: file))
        #expect(FileManager.default.fileExists(atPath: f.at("home/\(folder)/inner.bin")))
    }

    @Test func putBackNeverReplaces() throws {
        let f = try Fixture(), s = service(f)
        let file = try f.file("home/stuff/orbs-dummy-\(UUID().uuidString).bin", 5000)
        let moved = try s.moveToTrash([try candidate(file)]).map { try $0.result.get() }
        try Data("new".utf8).write(to: URL(filePath: file))
        #expect(throws: TrashFailure.nameTaken) { try s.putBack(moved)[0].result.get() }
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "new")
        #expect(rename(file, file + ".new") == 0)
        #expect(throws: Never.self) { try s.putBack(moved)[0].result.get() }
    }

    @Test func refusesChangedMissingAndLocked() throws {
        let f = try Fixture(), s = service(f)
        let a = try f.file("home/stuff/a", 100), old = try candidate(a)
        #expect(rename(a, a + ".old") == 0)
        #expect(throws: TrashFailure.missing) { try s.moveToTrash([old])[0].result.get() }
        try f.file("home/stuff/a", 100)
        #expect(throws: TrashFailure.changed) { try s.moveToTrash([old])[0].result.get() }
        try f.file("home/Documents/x", 100)
        let locked = [try candidate(f.at("home/Documents")), try candidate(a, ItemFacts(containsLocked: true))]
        for outcome in s.moveToTrash(locked) {
            guard case .failure(.protected) = outcome.result else { Issue.record("\(outcome) was not refused"); continue }
        }
        #expect(FileManager.default.fileExists(atPath: f.at("home/Documents/x")) && FileManager.default.fileExists(atPath: a))
    }

    @Test func nestedItemsAreDropped() {
        func c(_ p: String) -> TrashCandidate { TrashCandidate(path: p, key: FileKey(device: 0, fileID: 0), facts: ItemFacts()) }
        let kept = TrashService.withoutNested([c("/a/b/c"), c("/a/b"), c("/a/bc"), c("/a/b/"), c("/x")]).map(\.path)
        #expect(Set(kept) == ["/a/b", "/a/bc", "/x"])
    }

    @Test func noDeletingCallsInTheApp() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for folder in ["App", "Engine", "Layout", "Views", "Theme"] {
            let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
            for case let url as URL in files ?? .init() where url.pathExtension == "swift" {
                let text = try String(contentsOf: url, encoding: .utf8)
                for call in ["removeItem", "unlink(", "unlinkat(", "rmdir(", "removefile(", "remove(atPath"] {
                    #expect(!text.contains(call), "\(url.lastPathComponent) uses \(call)")
                }
            }
        }
    }
}
