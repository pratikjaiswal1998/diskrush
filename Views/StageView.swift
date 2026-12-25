import AppKit
import SwiftUI

/// One orb and its layers. Images are drawn at the orb's final size; motion is transform and opacity only.
@MainActor
private final class Orb {
    let layer = CALayer()
    private let body = CALayer(), contents = CALayer(), label = CALayer(), shine = CAShapeLayer(), ring = CAShapeLayer(), badge = CALayer()
    /// The solid orb this folder was, or will be, inside its parent. Only seen during a zoom.
    let solidFace = CALayer()
    private(set) var item: StageItem
    private(set) var circle: Disc
    /// Little orbs in this orb's own units: centre (0, 0), radius 1, y down. Glass ones show their own contents.
    private(set) var minis: [ItemID: (spot: Disc, isGlass: Bool)] = [:]
    /// Solid stand-ins on the glass little orbs, for when they were too small to show their contents.
    private var faces: [CALayer] = []
    static let miniOpacity: Float = 0.62
    private static let circleLimit = 250
    private static let glassRadius = 14.0
    private var labelText = ""

    init(item: StageItem, circle: Disc, scale: CGFloat) {
        self.item = item
        self.circle = circle
        for part in [body, contents, solidFace, label, shine, ring, badge] { layer.addSublayer(part) }
        solidFace.opacity = 0
        shine.opacity = 0
        shine.fillColor = nil
        shine.strokeColor = OrbArt.color(0xEDE6D8, 0.6)
        shine.lineWidth = 1.6
        ring.fillColor = nil
        ring.strokeColor = OrbArt.color(0x2F6BFF, 1)
        ring.lineWidth = 3
        ring.isHidden = true
        badge.isHidden = true
        update(item: item, circle: circle, scale: scale, force: true)
    }

    func update(item: StageItem, circle: Disc, scale: CGFloat, force: Bool = false) {
        let resized = force || abs(circle.r - self.circle.r) > 0.25
        let text = item.name + item.size.bytes
        let relabel = resized || text != labelText
        let remade = resized || item.isFolder || item.kind != self.item.kind
        self.item = item
        self.circle = circle
        let r = circle.r, box = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
        if resized {
            layer.bounds = box
            for part in [body, contents, solidFace] { part.frame = box }
            shine.path = CGPath(ellipseIn: box.insetBy(dx: 0.9, dy: 0.9), transform: nil)
            ring.path = CGPath(ellipseIn: box.insetBy(dx: -3, dy: -3), transform: nil)
            let side = OrbArt.badgeRadius * 2, at = r * 0.7071
            badge.frame = CGRect(x: r + at - side / 2, y: r + at - side / 2, width: side, height: side)
            badge.contentsScale = scale
        }
        if remade {
            body.contents = OrbArt.image(item.isFolder ? .glass : .solid(item.kind.hex), radius: r, scale: scale)
            solidFace.contents = item.isFolder ? OrbArt.image(.solid(item.kind.hex), radius: r, scale: scale) : nil
            layoutMinis(scale)
        }
        if relabel {
            labelText = text
            let art = OrbArt.label(item.name, item.labelStyle, amount: item.size.bytes, radius: r, onGlass: item.isFolder, scale: scale)
            label.contents = art?.image
            label.bounds = CGRect(origin: .zero, size: art?.size ?? .zero)
            label.position = CGPoint(x: r, y: r)
        }
    }

    private func layoutMinis(_ scale: CGFloat) {
        contents.sublayers = nil
        minis = [:]
        faces = []
        guard item.isFolder else { return }
        let r = circle.r
        var circles = 0
        func dot(_ style: OrbArt.Style, _ spot: Disc, in radius: Double, on parent: CALayer) -> CALayer? {
            let size = spot.r * radius
            guard size >= 1.6, circles < Self.circleLimit else { return nil }
            circles += 1
            let dot = CALayer()
            dot.frame = CGRect(x: radius + spot.x * radius - size, y: radius - spot.y * radius - size, width: size * 2, height: size * 2)
            dot.contents = OrbArt.image(style, radius: size, scale: scale)
            parent.addSublayer(dot)
            return dot
        }
        for (mini, spot) in zip(item.minis, Packing.orb(item.minis.map(\.size))) {
            let radius = spot.r * r
            let isGlass = mini.isFolder && radius >= Self.glassRadius && !mini.inside.isEmpty
            minis[mini.id] = (spot, isGlass)
            guard let orb = dot(isGlass ? .glass : .solid(mini.kind.hex), spot, in: r, on: contents) else { continue }
            guard isGlass else { orb.opacity = Self.miniOpacity; continue }
            for (inner, place) in zip(mini.inside, Packing.orb(mini.inside.map(\.size))) {
                dot(.solid(inner.kind.hex), place, in: radius, on: orb)?.opacity = Self.miniOpacity
            }
            let face = CALayer()
            face.frame = orb.bounds
            face.contents = OrbArt.image(.solid(mini.kind.hex), radius: radius, scale: scale)
            face.opacity = 0
            orb.addSublayer(face)
            faces.append(face)
        }
    }

    func showInside(_ visible: Bool, animated: Bool) {
        // At once: after zooming out they take over from the orbs that just arrived in the same places.
        fade(contents, to: visible ? 1 : 0, 0)
        fade(label, to: visible ? 1 : 0, animated ? 0.16 : 0)
        if visible {
            for face in faces { face.opacity = 0 }
            fade(solidFace, to: 0, animated ? 0.12 : 0)
        }
    }
    /// Folders inside this one were solid dots while this orb was itself a little orb.
    func fadeFaces(from: Float, to: Float, _ duration: Double) { for face in faces { face.opacity = from; fade(face, to: to, duration) } }
    func fadeLabel(from: Float, to: Float, _ duration: Double) { label.opacity = from; fade(label, to: to, duration) }
    func fadeSolidFace(from: Float, to: Float, _ duration: Double) {
        guard item.isFolder else { return }
        solidFace.opacity = from
        fade(solidFace, to: to, duration)
    }
    func set(selected: Bool, hovered: Bool, animated: Bool) {
        ring.isHidden = !selected
        fade(shine, to: hovered ? 1 : 0, animated ? 0.12 : 0)
        let kind: OrbArt.Badge? = selected ? .checked : hovered && item.isSelectable ? .empty : hovered && !item.isRest ? .locked : nil
        badge.isHidden = kind == nil
        if let kind { badge.contents = OrbArt.badge(kind) }
    }
    func badgeContains(_ p: CGPoint) -> Bool {
        guard item.isSelectable else { return false }
        let at = circle.r * 0.7071
        return hypot(p.x - circle.x - at, p.y - circle.y + at) <= OrbArt.badgeRadius + 3
    }
    static var frozenAt: Double?
    private func fade(_ layer: CALayer, to value: Float, _ duration: Double) {
        if let t = Self.frozenAt {
            let share = duration > 0 ? UnitCurve.easeOut.value(at: min(t / duration, 1)) : 1
            layer.opacity += (value - layer.opacity) * Float(share)
            return
        }
        let from = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = value
        layer.removeAnimation(forKey: "fade")
        guard duration > 0, from != value else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "fade")
    }
}

@MainActor
private final class OrbGroup {
    let place: StageContent.Place
    let host = CALayer()
    var orbs: [Orb] = []
    init(place: StageContent.Place) { self.place = place }
    func orb(_ id: ItemID) -> Orb? { orbs.first { $0.item.id == id } }
}

private struct Pose { var x: Double, y: Double, scale: Double, opacity: Double }
private struct Tween { let layer: CALayer; let from: Pose; let to: Pose; var fade = 0.42; var fadeDelay = 0.0 }

final class StageNSView: NSView {
    /// Room for the bars around the orbs. The biggest-files view has a second row at the top.
    private var margins: (side: Double, top: Double, bottom: Double) { (26, current.place == .biggest ? 112 : 70, 78) }

    private unowned let model: AppModel
    /// The side panel floats over this much of the stage. Orbs fly under it, but none rests there.
    var leftInset: Double {
        didSet { if leftInset != oldValue { laidOut = .zero; needsLayout = true } }
    }
    private var token = -1
    private var current = OrbGroup(place: .none)
    private var leaving: [OrbGroup] = []
    /// Orbs fading out of the current group. Kept here, so that an interrupted fade is still cleaned up.
    private var fading: [CALayer] = []
    private var laidOut = CGSize.zero
    private var generation = 0
    private var isMoving = false
    private var arrival: Task<Void, Never>?
    private var elements: [ItemID: OrbElement] = [:]
    private var pinch = 0.0, pinchUsed = false
    private weak var pinched: Orb?
    /// Set while taking pictures: transitions stop this many seconds after their start instead of playing.
    var freezeAt: Double? { didSet { Orb.frozenAt = freezeAt } }
    static let longestMotion = 0.8

    private var emphasis: (hovered: ItemID?, kind: FileKind?, selected: Set<ItemID>) = (nil, nil, [])

    init(model: AppModel, leftInset: Double) {
        self.model = model
        self.leftInset = leftInset
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("Orbs, sized by space on disk")
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private var pixelScale: CGFloat { max(2, window?.backingScaleFactor ?? 2) }
    private var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var middle: CGPoint { CGPoint(x: (leftInset + bounds.width) / 2, y: bounds.midY) }

    // For pictures and the self-test only
    var isSettled: Bool { !isMoving && leaving.isEmpty && fading.isEmpty }
    var shownIDs: [ItemID] { current.orbs.map(\.item.id) }
    /// True when every orb is exactly where the layout wants it, at full size, and nothing else is left over.
    var isInPlace: Bool {
        (layer?.sublayers?.count ?? 0) == 1 && current.host.sublayers?.count == current.orbs.count && current.orbs.allSatisfy {
            let p = pose($0.layer)
            return abs(p.x - $0.circle.x) < 0.5 && abs(p.y - $0.circle.y) < 0.5 && abs(p.scale - 1) < 0.03
        }
    }
    func circle(of id: ItemID) -> Disc? { current.orb(id)?.circle }
    /// For pictures: what an orb looks like this long after a zoom out of it has ended.
    func freezeArrival(of id: ItemID, after seconds: Double) {
        guard let orb = current.orb(id) else { return }
        settleNow()
        quietly {
            orb.showInside(false, animated: false)
            Orb.frozenAt = seconds
            orb.showInside(true, animated: true)
            Orb.frozenAt = freezeAt
        }
    }
    func settleNow() {
        quietly {
            dropLeaving()
            for orb in current.orbs { set(orb.layer, rest(orb)); orb.showInside(true, animated: false); orb.solidFace.opacity = 0 }
        }
    }

    // MARK: Showing content

    func show(_ content: StageContent, selected: Set<ItemID>, hovered: ItemID?, kind: FileKind?) {
        if content.token != token, bounds.width > leftInset + 100 {
            token = content.token
            quietly { change(to: content) }
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
        let next = (hovered: hovered, kind: kind, selected: selected)
        if next != emphasis { emphasis = next; quietly { applyEmphasis(animated: true) } }
    }

    override func layout() {
        super.layout()
        guard bounds.size != laidOut, bounds.width > leftInset + 100 else { return }
        laidOut = bounds.size
        quietly {
            if token != model.stage.token { token = model.stage.token; change(to: model.stage); return }
            dropLeaving()
            place(current.orbs.map(\.item), in: current, animated: false)
        }
    }

    private func quietly(_ work: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        work()
        CATransaction.commit()
    }

    private func circles(_ items: [StageItem]) -> [Disc] {
        let m = margins
        let area = CGSize(width: bounds.width - leftInset - m.side * 2, height: bounds.height - m.top - m.bottom)
        return Packing.stage(items.map(\.size), in: area).map { Disc(x: $0.x + leftInset + m.side, y: $0.y + m.top, r: $0.r) }
    }

    private func change(to content: StageContent) {
        if content.place == current.place { place(content.items, in: current, animated: true); return }
        let old = current
        // Turning around in the middle of a zoom picks up the orbs that are still on their way out.
        let next = leaving.first { $0.place == content.place } ?? OrbGroup(place: content.place)
        let resumed = leaving.contains { $0 === next }
        leaving.removeAll { $0 === next }
        leaving.append(old)
        current = next
        generation += 1

        let spots = circles(content.items)
        let known = Dictionary(uniqueKeysWithValues: next.orbs.map { ($0.item.id, $0) })
        let running = Dictionary(uniqueKeysWithValues: next.orbs.map { ($0.item.id, pose($0.layer)) })
        next.orbs = zip(content.items, spots).map { item, circle in
            if let orb = known[item.id] { orb.update(item: item, circle: circle, scale: pixelScale); return orb }
            return Orb(item: item, circle: circle, scale: pixelScale)
        }
        // A pinch may have been under way.
        for group in [old, next] { group.host.removeAnimation(forKey: "transform"); group.host.transform = CATransform3DIdentity }
        for orb in next.orbs { orb.set(selected: emphasis.selected.contains(orb.item.id), hovered: false, animated: false) }
        next.host.sublayers = next.orbs.map(\.layer)
        next.host.removeFromSuperlayer()

        var tweens: [Tween] = []
        switch content.change {
        case .enter(let id) where !calm:
            if let door = old.orb(id) {
                layer?.addSublayer(next.host)
                tweens = zoom(outer: old, inner: next, door: door, entering: true)
                door.showInside(false, animated: false)
                for orb in next.orbs {
                    // What was already seen as glass arrives as it was; only what was a solid dot changes.
                    if door.minis[orb.item.id]?.isGlass != true { orb.fadeSolidFace(from: 1, to: 0, 0.3) }
                    orb.fadeFaces(from: Orb.miniOpacity, to: 0, 0.3)
                    orb.fadeLabel(from: 0, to: 1, 0.42)
                }
            }
        case .leave(let id) where !calm:
            if let door = next.orb(id) {
                layer?.insertSublayer(next.host, at: 0)
                tweens = zoom(outer: next, inner: old, door: door, entering: false)
                door.showInside(false, animated: false)
                for orb in old.orbs {
                    if door.minis[orb.item.id]?.isGlass != true { orb.fadeSolidFace(from: orb.solidFace.presentation()?.opacity ?? 0, to: 1, 0.3) }
                    orb.fadeFaces(from: 0, to: Orb.miniOpacity, 0.3)
                    orb.fadeLabel(from: 1, to: 0, 0.12)
                }
            }
        default: break
        }
        if tweens.isEmpty {
            layer?.addSublayer(next.host)
            tweens = next.orbs.map { Tween(layer: $0.layer, from: Pose(x: $0.circle.x, y: $0.circle.y, scale: calm ? 1 : 0.94, opacity: 0), to: rest($0), fade: 0.15) }
                + old.orbs.map { var end = pose($0.layer); end.opacity = 0; return Tween(layer: $0.layer, from: pose($0.layer), to: end, fade: 0.15) }
        }
        if resumed {
            tweens = tweens.map { tween in
                guard let orb = next.orbs.first(where: { $0.layer === tween.layer }), let now = running[orb.item.id] else { return tween }
                return Tween(layer: tween.layer, from: now, to: tween.to, fade: tween.fade)
            }
        }
        run(tweens)
        if calm || tweens.allSatisfy({ $0.fade == 0.15 }) { for orb in next.orbs { orb.showInside(true, animated: false) } }
    }

    private func rest(_ orb: Orb) -> Pose { Pose(x: orb.circle.x, y: orb.circle.y, scale: 1, opacity: 1) }

    /// The one zoom, used both ways. "Small" is how things look from outside the folder, "large" from inside.
    private func zoom(outer: OrbGroup, inner: OrbGroup, door: Orb, entering: Bool) -> [Tween] {
        let c = door.circle, m = middle
        let far = hypot(max(m.x, bounds.width - m.x), bounds.height / 2) * 1.1
        let growth = far / c.r
        var tweens: [Tween] = []
        func add(_ layer: CALayer, small: Pose, large: Pose, fade: Double, delayIn: Double = 0, delayOut: Double = 0) {
            // Whatever is on screen starts from where it is now.
            // (By identity: Xcode 26 doesn't let the closure capture the layer itself.)
            let this = ObjectIdentifier(layer)
            let outerSide = outer.orbs.contains { ObjectIdentifier($0.layer) == this }
            let visibleNow = outerSide == entering
            tweens.append(Tween(layer: layer, from: visibleNow ? pose(layer) : (entering ? small : large), to: entering ? large : small,
                                fade: fade, fadeDelay: entering ? delayIn : delayOut))
        }
        for orb in outer.orbs {
            if orb === door {
                add(orb.layer, small: rest(orb), large: Pose(x: m.x, y: m.y, scale: growth, opacity: 0), fade: 0.24, delayIn: 0.16)
            } else {
                let push = min(growth, 3.2)
                add(orb.layer, small: rest(orb),
                    large: Pose(x: m.x + (orb.circle.x - c.x) * push, y: m.y + (orb.circle.y - c.y) * push, scale: 1.35, opacity: 0), fade: 0.22, delayOut: 0.14)
            }
        }
        for orb in inner.orbs {
            var small = Pose(x: c.x, y: c.y, scale: 0.05, opacity: 0)
            if let (spot, isGlass) = door.minis[orb.item.id] ?? (orb.item.isRest ? door.minis.first { if case .rest = $0.key { true } else { false } }?.value : nil) {
                small = Pose(x: c.x + spot.x * c.r, y: c.y + spot.y * c.r, scale: spot.r * c.r / orb.circle.r, opacity: isGlass ? 1 : Double(Orb.miniOpacity))
            } else {
                // Not among the little orbs: it comes from its own direction, within the folder.
                small.x += (orb.circle.x - m.x) / far * c.r * 0.8
                small.y += (orb.circle.y - m.y) / far * c.r * 0.8
            }
            add(orb.layer, small: small, large: rest(orb), fade: 0.24)
        }
        return tweens
    }

    /// Same place, new items or sizes: everything glides to where it belongs.
    private func place(_ items: [StageItem], in group: OrbGroup, animated: Bool) {
        if group.host.superlayer == nil { layer?.addSublayer(group.host) }
        let spots = circles(items)
        var known = Dictionary(uniqueKeysWithValues: group.orbs.map { ($0.item.id, $0) })
        var tweens: [Tween] = []
        let drops = group.place == .scan
        group.orbs = zip(items, spots).map { item, circle in
            if let orb = known.removeValue(forKey: item.id) {
                var from = pose(orb.layer)
                from.scale *= orb.circle.r / circle.r
                orb.update(item: item, circle: circle, scale: pixelScale)
                tweens.append(Tween(layer: orb.layer, from: from, to: rest(orb), fade: 0.12))
                return orb
            }
            let orb = Orb(item: item, circle: circle, scale: pixelScale)
            group.host.addSublayer(orb.layer)
            tweens.append(Tween(layer: orb.layer, from: Pose(x: circle.x, y: circle.y - (drops && !calm ? 90 : 0), scale: calm ? 1 : 0.4, opacity: 0), to: rest(orb), fade: 0.2))
            return orb
        }
        for gone in known.values {
            guard animated else { gone.layer.removeFromSuperlayer(); continue }
            var end = pose(gone.layer)
            end.opacity = 0; end.scale *= calm ? 1 : 0.6
            tweens.append(Tween(layer: gone.layer, from: pose(gone.layer), to: end, fade: 0.15))
        }
        if animated { for gone in known.values { discard(gone.layer) } }
        generation += 1
        if animated {
            run(tweens)
        } else {
            for tween in tweens { set(tween.layer, tween.to); tween.layer.removeAllAnimations() }
            isMoving = false
        }
        applyEmphasis(animated: false)
    }

    /// Removes a faded orb by itself. During a scan one motion follows the other, so there may be no quiet
    /// moment to clean up in for minutes.
    private func discard(_ layer: CALayer) {
        fading.append(layer)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.3))
            layer.removeFromSuperlayer()
            self?.fading.removeAll { $0 === layer }
        }
    }

    private func dropLeaving() {
        for group in leaving { group.host.removeFromSuperlayer() }
        for layer in fading { layer.removeFromSuperlayer() }
        leaving = []; fading = []
    }

    /// Every motion ends here, whatever it interrupted.
    private func arrive() {
        quietly {
            dropLeaving()
            for orb in current.orbs { orb.showInside(true, animated: true); orb.solidFace.opacity = 0 }
            applyEmphasis(animated: true)
        }
        hoverUnderPointer()
    }

    // MARK: Motion. Layer coordinates run upwards, circles run downwards.

    private func pose(_ layer: CALayer) -> Pose {
        let now = layer.presentation() ?? layer
        return Pose(x: now.position.x, y: bounds.height - now.position.y, scale: now.transform.m11, opacity: Double(now.opacity))
    }
    private func set(_ layer: CALayer, _ pose: Pose) {
        layer.position = CGPoint(x: pose.x, y: bounds.height - pose.y)
        layer.transform = CATransform3DMakeScale(pose.scale, pose.scale, 1)
        layer.opacity = Float(pose.opacity)
    }

    private func run(_ tweens: [Tween]) {
        if let t = freezeAt {
            let eased = t >= Self.longestMotion ? 1 : Spring(duration: 0.42, bounce: 0.1).value(target: 1.0, time: t)
            for tween in tweens {
                func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
                let fade = min(max((t - tween.fadeDelay) / tween.fade, 0), 1)
                set(tween.layer, Pose(x: mix(tween.from.x, tween.to.x, eased), y: mix(tween.from.y, tween.to.y, eased),
                                      scale: mix(tween.from.scale, tween.to.scale, eased), opacity: mix(tween.from.opacity, tween.to.opacity, fade)))
            }
            return
        }
        isMoving = true
        let mine = generation
        var longest = 0.0
        for tween in tweens {
            let layer = tween.layer
            layer.removeAllAnimations()
            set(layer, tween.from)
            let start = layer.position, transform = layer.transform, opacity = layer.opacity
            set(layer, tween.to)
            func spring(_ key: String, _ from: Any) {
                let animation = CASpringAnimation(perceptualDuration: 0.42, bounce: calm ? 0 : 0.1)
                animation.keyPath = key
                animation.fromValue = from
                animation.duration = min(animation.settlingDuration, Self.longestMotion)
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 240, preferred: 240)
                longest = max(longest, animation.duration)
                layer.add(animation, forKey: key)
            }
            if start != layer.position { spring("position", NSValue(point: start)) }
            if !CATransform3DEqualToTransform(transform, layer.transform) { spring("transform", NSValue(caTransform3D: transform)) }
            if opacity != layer.opacity {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = opacity
                fade.duration = tween.fade
                fade.beginTime = tween.fadeDelay > 0 ? layer.convertTime(CACurrentMediaTime(), from: nil) + tween.fadeDelay : 0
                fade.fillMode = .backwards
                layer.add(fade, forKey: "opacity")
                longest = max(longest, tween.fade + tween.fadeDelay)
            }
        }
        arrival?.cancel()
        arrival = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(longest))
            guard let self, !Task.isCancelled, self.generation == mine else { return }
            self.isMoving = false
            self.arrive()
        }
    }

    private func applyEmphasis(animated: Bool) {
        for orb in current.orbs {
            let hovered = orb.item.id == emphasis.hovered
            orb.set(selected: emphasis.selected.contains(orb.item.id), hovered: hovered, animated: animated)
            guard !isMoving, current.place != .scan else { continue }
            var opacity = 1.0
            if let kind = emphasis.kind {
                opacity = orb.item.contains(kind) ? 1 : 0.22
            } else if emphasis.hovered != nil, !hovered { opacity = 0.6 }
            glide(orb.layer, to: Pose(x: orb.circle.x, y: orb.circle.y, scale: hovered && !calm ? 1.025 : 1, opacity: opacity), animated ? 0.12 : 0)
            orb.layer.zPosition = hovered ? 1 : 0
        }
    }

    private func glide(_ layer: CALayer, to end: Pose, _ duration: Double) {
        let start = pose(layer)
        layer.removeAllAnimations()
        set(layer, end)
        guard duration > 0, freezeAt == nil else { return }
        for (key, from, moved) in [("transform", NSValue(caTransform3D: CATransform3DMakeScale(start.scale, start.scale, 1)) as Any, start.scale != end.scale),
                                   ("opacity", start.opacity as Any, abs(start.opacity - end.opacity) > 0.001)] where moved {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = from
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: key)
        }
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    private func point(_ event: NSEvent) -> CGPoint { flip(convert(event.locationInWindow, from: nil)) }
    private func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: bounds.height - p.y) }

    private func orb(at p: CGPoint) -> Orb? {
        guard current.place != .scan, p.x >= leftInset else { return nil }
        // The badge pokes out of its orb, so it is asked first, but only on an orb that shows it.
        if let badged = current.orbs.first(where: { ($0.item.id == emphasis.hovered || emphasis.selected.contains($0.item.id)) && $0.badgeContains(p) }) { return badged }
        return Packing.hit(current.orbs.map(\.circle), at: p).map { current.orbs[$0] }
    }
    private func hover(at p: CGPoint) {
        // The panel's rows look after themselves.
        if p.x < leftInset, model.hoverSource == .list { return }
        let orb = orb(at: p)
        model.hoverCircle = orb?.circle
        model.hover(orb?.item.id, from: .stage)
    }
    private func hoverUnderPointer() {
        guard let window, window.isKeyWindow, freezeAt == nil else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(p) { hover(at: flip(p)) }
    }
    override func mouseMoved(with event: NSEvent) { hover(at: point(event)) }
    override func mouseExited(with event: NSEvent) { if model.hoverSource == .stage { model.hover(nil, from: .stage); model.hoverCircle = nil } }
    override func mouseUp(with event: NSEvent) {
        let p = point(event)
        guard let orb = orb(at: p) else {
            if event.clickCount == 2, current.place != .scan, p.x >= leftInset { model.goUp() }
            return
        }
        // The second click of a double-click would otherwise fall through into the next level.
        guard event.clickCount == 1 else { return }
        if orb.badgeContains(p) { model.toggle(orb.item.id) } else { model.open(orb.item.id) }
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let orb = orb(at: point(event)) else { return nil }
        let commands = model.commands(for: orb.item)
        guard !commands.isEmpty else { return nil }
        let menu = NSMenu()
        for command in commands { menu.addItem(ActionItem(command)) }
        return menu
    }

    // MARK: Pinch

    override func magnify(with event: NSEvent) {
        guard current.place != .scan else { return }
        if event.phase == .began {
            pinch = 0; pinchUsed = false
            pinched = orb(at: point(event))
        }
        guard !pinchUsed else { return }
        if event.phase == .ended || event.phase == .cancelled { quietly { springBack() }; return }
        pinch += event.magnification
        if pinch > 0.28, let orb = pinched, orb.item.opensOnClick, model.tab == .folders {
            pinchUsed = true
            quietly { current.host.transform = CATransform3DIdentity }
            model.open(orb.item.id)
            return
        }
        if pinch < -0.22, model.canGoUp { pinchUsed = true; quietly { current.host.transform = CATransform3DIdentity }; model.goUp(); return }
        // It follows the fingers less and less, whether or not there is anywhere to go.
        guard !calm, !isMoving else { return }
        quietly {
            if pinch > 0, let orb = pinched {
                let s = 1 + 0.16 * (1 - exp(-pinch * 3))
                orb.layer.transform = CATransform3DMakeScale(s, s, 1)
            } else if pinch < 0 {
                let s = 1 - 0.07 * (1 - exp(pinch * 4))
                current.host.transform = around(middle, s)
            }
        }
    }
    private func around(_ p: CGPoint, _ s: Double) -> CATransform3D {
        let y = bounds.height - p.y
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(p.x, y, 0), s, s, 1), -p.x, -y, 0)
    }
    private func springBack() {
        for (layer, end) in [(pinched?.layer, CATransform3DIdentity), (current.host, CATransform3DIdentity)] {
            guard let layer, !CATransform3DEqualToTransform(layer.transform, end) else { continue }
            let animation = CASpringAnimation(perceptualDuration: 0.32, bounce: 0.25)
            animation.keyPath = "transform"
            animation.fromValue = NSValue(caTransform3D: layer.transform)
            animation.duration = animation.settlingDuration
            layer.transform = end
            layer.add(animation, forKey: "transform")
        }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        // The same object for the same orb, or VoiceOver loses its place.
        let known = elements
        elements = [:]
        return current.orbs.map { orb in
            let c = orb.circle, element = known[orb.item.id] ?? OrbElement(), chosen = emphasis.selected.contains(orb.item.id)
            elements[orb.item.id] = element
            element.press = { [weak model] in model?.open(orb.item.id) }
            element.setAccessibilityRole(.button)
            element.setAccessibilityParent(self)
            element.setAccessibilityLabel("\(orb.item.name), \(orb.item.size.bytes), \(orb.item.detail)")
            element.setAccessibilityHelp(orb.item.opensOnClick && model.tab == .folders ? "Opens this folder" : !orb.item.isSelectable ? orb.item.verdict.reason
                : !model.canToggle(orb.item) ? "Its folder is selected" : chosen ? "Deselects this item" : "Selects this item")
            element.setAccessibilityValue(chosen ? "Selected" : "")
            element.setAccessibilityCustomActions(!model.canToggle(orb.item) ? [] : [NSAccessibilityCustomAction(name: chosen ? "Deselect" : "Select") { [weak model] in
                MainActor.assumeIsolated { model?.toggle(orb.item.id) }
                return true
            }])
            element.setAccessibilitySelected(chosen)
            element.setAccessibilityFrameInParentSpace(CGRect(x: c.x - c.r, y: bounds.height - c.y - c.r, width: c.r * 2, height: c.r * 2))
            return element
        }
    }
}

private final class OrbElement: NSAccessibilityElement {
    var press: (@MainActor () -> Void)?
    override func accessibilityPerformPress() -> Bool {
        let press = press
        MainActor.assumeIsolated { press?() }
        return true
    }
}

final class ActionItem: NSMenuItem {
    private let run: @MainActor () -> Void
    init(_ command: AppModel.Command) {
        run = command.run
        super.init(title: command.title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() {
        let run = run
        MainActor.assumeIsolated { run() }
    }
}

struct StageView: NSViewRepresentable {
    let model: AppModel
    var leftInset = 0.0
    func makeNSView(context: Context) -> StageNSView { StageNSView(model: model, leftInset: leftInset) }
    func updateNSView(_ view: StageNSView, context: Context) {
        view.leftInset = leftInset
        view.show(model.stage, selected: Set(model.visibleItems.lazy.filter { model.isSelected($0) }.map(\.id)), hovered: model.hovered, kind: model.highlightedKind)
    }
}
