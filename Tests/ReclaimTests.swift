import Darwin
import Foundation
import Testing

struct ReclaimTests {
    private func reclaim(_ paths: [String]) throws -> Int64 {
        sync()
        let items = paths.compactMap { path in TrashService.identity(path).map { TrashCandidate(path: path, key: $0, facts: ItemFacts()) } }
        #expect(items.count == paths.count)
        return try #require(Reclaim.bytes(of: items))
    }

    @Test func plainFilesComeBackInFull() throws {
        let f = try Fixture()
        try f.file("d/a", 3 * MB); try f.file("d/sub/b", 2 * MB)
        #expect(try reclaim([f.at("d")]) == Int64(5 * MB))
        #expect(try reclaim([f.at("d/a")]) == Int64(3 * MB))
    }

    @Test func clonesComeBackOnlyTogether() throws {
        let f = try Fixture()
        let a = try f.file("d/a", 4 * MB)
        #expect(clonefile(a, f.at("d/b"), 0) == 0)
        #expect(try reclaim([a]) < Int64(MB))
        #expect(try reclaim([a, f.at("d/b")]) == Int64(4 * MB))
        #expect(try reclaim([f.at("d")]) == Int64(4 * MB))
    }

    @Test func hardLinksComeBackWithTheLastName() throws {
        let f = try Fixture()
        let a = try f.file("d/a", 4 * MB)
        try f.folder("e")
        #expect(link(a, f.at("e/b")) == 0)
        #expect(try reclaim([f.at("d")]) == 0)
        #expect(try reclaim([f.at("d"), f.at("e")]) == Int64(4 * MB))
    }
}
