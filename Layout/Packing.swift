import CoreGraphics
import Foundation

struct Disc: Equatable, Sendable {
    var x: Double
    var y: Double
    var r: Double
    var center: CGPoint { CGPoint(x: x, y: y) }
    func contains(_ p: CGPoint) -> Bool { let dx = p.x - x, dy = p.y - y; return dx * dx + dy * dy <= r * r }
}

/// Packs circles whose area stands for a size. Pure geometry: the same input always gives the same layout.
enum Packing {
    /// The smallest circle's radius as a share of the biggest one's, so that it can still be seen and clicked.
    static let floor = 0.115
    private static let startAngles = 24

    static func radii(_ sizes: [Int64]) -> [Double] {
        let largest = Double(max(sizes.max() ?? 0, 1))
        return sizes.map { max((Double(max($0, 0)) / largest).squareRoot(), floor) }
    }

    /// Fills a rectangle. Disc i belongs to sizes[i]; give sizes largest first.
    /// Every circle takes the free spot touching two others that keeps the group closest to the stage's
    /// shape. That is tried from 24 starting angles, and the layout that can be drawn largest wins.
    static func stage(_ sizes: [Int64], in size: CGSize, gap: Double = 5, largestShare: Double = 0.44) -> [Disc] {
        guard !sizes.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let radii = radii(sizes)
        let w = Double(size.width), h = Double(size.height)
        // About 72% of a stage ends up covered, which gives the scale, and so the gap in packing units.
        let expected = (0.72 * w * h / (.pi * radii.reduce(0) { $0 + $1 * $1 })).squareRoot()
        let pad = gap / expected
        var best: (scale: Double, circles: [Disc], box: Box)?
        for step in 0..<startAngles {
            let (circles, box) = cluster(radii, w, h, pad: pad, angle: 2 * .pi * Double(step) / Double(startAngles))
            let scale = min(w / box.width, h / box.height)
            if scale > (best?.scale ?? 0) * 1.000001 { best = (scale, circles, box) }
        }
        guard let best else { return [] }
        // One or two items would otherwise fill the whole stage.
        let scale = min(best.scale, min(w, h) * largestShare)
        return best.circles.map {
            Disc(x: ($0.x - best.box.midX) * scale + w / 2, y: ($0.y - best.box.midY) * scale + h / 2, r: $0.r * scale)
        }
    }

    private struct Box {
        var minX: Double, maxX: Double, minY: Double, maxY: Double
        var width: Double { maxX - minX }
        var height: Double { maxY - minY }
        var midX: Double { (minX + maxX) / 2 }
        var midY: Double { (minY + maxY) / 2 }
        func including(_ x: Double, _ y: Double, _ r: Double) -> Box {
            Box(minX: min(minX, x - r), maxX: max(maxX, x + r), minY: min(minY, y - r), maxY: max(maxY, y + r))
        }
    }

    private static func cluster(_ radii: [Double], _ w: Double, _ h: Double, pad: Double, angle: Double) -> ([Disc], Box) {
        var placed: [Disc] = []
        placed.reserveCapacity(radii.count)
        var box = Box(minX: 0, maxX: 0, minY: 0, maxY: 0)
        for plain in radii {
            let r = plain + pad / 2
            guard let first = placed.first else {
                placed.append(Disc(x: 0, y: 0, r: r))
                box = Box(minX: -r, maxX: r, minY: -r, maxY: r)
                continue
            }
            var best: (x: Double, y: Double, cost: Double, box: Box)?
            func consider(_ x: Double, _ y: Double) {
                let grown = box.including(x, y, r)
                let need = max(grown.width / w, grown.height / h)
                let mx = (x - grown.midX) / w, my = (y - grown.midY) / h
                let cost = need * 1000 + (mx * mx + my * my).squareRoot() * 60
                if let best, cost >= best.cost - 1e-9 { return }
                if isFree(x, y, r, placed) { best = (x, y, cost, grown) }
            }
            if placed.count == 1 {
                consider((first.r + r) * cos(angle), (first.r + r) * sin(angle))
            } else {
                forTangentSpots(r, placed, consider)
            }
            // There is always room beside the group, should every touching spot be ruled out by rounding.
            let spot = best ?? (box.maxX + r, box.midY, 0, box.including(box.maxX + r, box.midY, r))
            placed.append(Disc(x: spot.x, y: spot.y, r: r))
            box = spot.box
        }
        return (zip(placed, radii).map { Disc(x: $0.x, y: $0.y, r: $1) }, box)
    }

    private static func isFree(_ x: Double, _ y: Double, _ r: Double, _ placed: [Disc]) -> Bool {
        for q in placed {
            let dx = q.x - x, dy = q.y - y, need = q.r + r - 1e-6
            if dx * dx + dy * dy < need * need { return false }
        }
        return true
    }

    /// Calls `body` with each centre where a circle of radius r touches two placed ones.
    private static func forTangentSpots(_ r: Double, _ placed: [Disc], _ body: (Double, Double) -> Void) {
        for i in 0..<placed.count {
            let a = placed[i], ra = a.r + r
            for j in (i + 1)..<max(placed.count, i + 1) {
                let b = placed[j], rb = b.r + r
                let dx = b.x - a.x, dy = b.y - a.y, d2 = dx * dx + dy * dy
                if d2 > (ra + rb) * (ra + rb) || d2 < 1e-12 { continue }
                let d = d2.squareRoot(), t = (ra * ra - rb * rb + d2) / (2 * d), h2 = ra * ra - t * t
                if h2 < 0 { continue }
                let h = h2.squareRoot()
                for side in [1.0, -1.0] { body(a.x + (t * dx - side * h * dy) / d, a.y + (t * dy + side * h * dx) / d) }
            }
        }
    }

    /// The most little orbs shown inside a folder.
    static let orbLimit = 18

    /// Fills a unit circle around (0, 0): the contents seen inside a folder's orb.
    static func orb(_ sizes: [Int64], fill: Double = 0.93) -> [Disc] {
        guard !sizes.isEmpty else { return [] }
        let radii = radii(sizes), pad = 0.06
        var placed: [Disc] = []
        for plain in radii {
            let r = plain + pad / 2
            guard let first = placed.first else { placed.append(Disc(x: 0, y: 0, r: r)); continue }
            if placed.count == 1 { placed.append(Disc(x: first.r + r, y: 0, r: r)); continue }
            var best: (x: Double, y: Double, cost: Double)?
            forTangentSpots(r, placed) { x, y in
                let cost = x * x + y * y
                if let best, cost >= best.cost { return }
                if isFree(x, y, r, placed) { best = (x, y, cost) }
            }
            let spot = best ?? ((placed.map { $0.x + $0.r }.max() ?? 0) + r, 0, 0)
            placed.append(Disc(x: spot.x, y: spot.y, r: r))
        }
        let circles = zip(placed, radii).map { Disc(x: $0.x, y: $0.y, r: $1) }
        // The enclosing circle: step toward the farthest rim, a little less each time.
        var cx = 0.0, cy = 0.0, step = 0.5
        func farthest() -> (reach: Double, circle: Disc) {
            var far = (reach: -1.0, circle: circles[0])
            for c in circles {
                let reach = ((c.x - cx) * (c.x - cx) + (c.y - cy) * (c.y - cy)).squareRoot() + c.r
                if reach > far.reach { far = (reach, c) }
            }
            return far
        }
        for _ in 0..<400 {
            let c = farthest().circle
            cx += (c.x - cx) * step; cy += (c.y - cy) * step
            step *= 0.97
        }
        // A lone item stays clearly smaller than its folder, or the two would look the same.
        let scale = min(fill / farthest().reach, 0.8)
        return circles.map { Disc(x: ($0.x - cx) * scale, y: ($0.y - cy) * scale, r: $0.r * scale) }
    }

    /// The topmost circle under a point.
    static func hit(_ circles: [Disc], at point: CGPoint) -> Int? { circles.lastIndex { $0.contains(point) } }
}
