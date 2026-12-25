import CoreGraphics
import Foundation
import Testing

struct PackingTests {
    static let sets: [[Int64]] = {
        var g = SystemRandomNumberGenerator()
        var all: [[Int64]] = [[5], [5, 5], [1000, 1], [9, 9, 9], [0, 0, 0, 0], Array(repeating: 7, count: 40), [1 << 40] + Array(repeating: 1, count: 39)]
        for n in [3, 8, 28, 40] {
            for _ in 0..<5 { all.append((0..<n).map { _ in Int64(pow(10, Double.random(in: 0...11, using: &g))) }.sorted(by: >)) }
        }
        return all
    }()
    static let stages = [CGSize(width: 900, height: 700), CGSize(width: 640, height: 600), CGSize(width: 1800, height: 500)]

    private func expectApart(_ circles: [Disc]) {
        for i in circles.indices { for j in 0..<i {
            #expect(hypot(circles[i].x - circles[j].x, circles[i].y - circles[j].y) >= circles[i].r + circles[j].r - 1e-6)
        } }
    }

    @Test(arguments: sets) func stageHasNoOverlapsAndStaysInside(_ sizes: [Int64]) {
        for stage in Self.stages {
            let circles = Packing.stage(sizes, in: stage)
            #expect(circles.count == sizes.count)
            expectApart(circles)
            for c in circles {
                #expect(c.x - c.r >= -1e-6 && c.x + c.r <= stage.width + 1e-6 && c.y - c.r >= -1e-6 && c.y + c.r <= stage.height + 1e-6)
            }
            #expect(circles == Packing.stage(sizes, in: stage))
        }
    }

    @Test(arguments: sets) func orbContentsStayInside(_ sizes: [Int64]) {
        let circles = Packing.orb(sizes)
        expectApart(circles)
        #expect(circles.allSatisfy { hypot($0.x, $0.y) + $0.r <= 0.94 })
    }

    @Test func areaFollowsSize() {
        let c = Packing.stage([400, 100, 1], in: Self.stages[0])
        #expect(abs(c[0].r / c[1].r - 2) < 1e-9)
        #expect(abs(c[2].r / c[0].r - Packing.floor) < 1e-9)
    }

    @Test func degenerateInput() {
        #expect(Packing.stage([], in: Self.stages[0]).isEmpty)
        #expect(Packing.stage([1], in: .zero).isEmpty)
        #expect(Packing.orb([]).isEmpty)
    }

    /// The best of several runs, in processor time of this thread, so that the other tests running
    /// beside it don't count. Only in an optimised build, like the one people use: without that it takes
    /// 35 times as long. `xcodebuild test -configuration Release -only-testing:Tests/PackingTests`
    #if !DEBUG
    @Test func fastEnough() {
        let sizes = Self.sets.last!
        let best = (0..<5).map { _ in
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            _ = Packing.stage(sizes, in: Self.stages[0])
            return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
        }.min()!
        print("packing 40 orbs takes \(best) ms")
        #expect(best < 50, "\(best) ms")
    }
    #endif

    @Test func hitTesting() {
        let c = [Disc(x: 10, y: 10, r: 5), Disc(x: 30, y: 10, r: 5)]
        #expect(Packing.hit(c, at: CGPoint(x: 31, y: 11)) == 1)
        #expect(Packing.hit(c, at: CGPoint(x: 14, y: 14)) == nil)
    }
}
