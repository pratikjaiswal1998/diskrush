import AppKit
import SwiftUI

/// Draws orbs into images once, at their final size. Everything that moves afterwards is a transform.
/// Images use Core Graphics' upward y axis.
@MainActor
enum OrbArt {
    enum Style: Hashable {
        case solid(UInt32)
        case glass
        /// Denser stops, for the app icon.
        case dense(UInt32)
    }
    private struct Key: Hashable { let style: Style; let pixels: Int; let scale: CGFloat }
    private static var cache: [Key: CGImage] = [:]
    private static var cachedPixels = 0

    static func color(_ hex: UInt32, _ alpha: CGFloat) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    static func image(_ style: Style, radius: CGFloat, scale: CGFloat) -> CGImage? {
        var pixels = max(2, Int((radius * 2 * scale).rounded(.up)))
        // Little orbs come in every size. Sharing an image between near sizes saves drawing hundreds.
        // Big ones go up in steps of 8%, and the layer shrinks them the rest of the way.
        if pixels < 160 { pixels = (pixels + 7) / 8 * 8 }
        else { pixels = Int((160 * pow(1.08, (log(Double(pixels) / 160) / log(1.08)).rounded(.up))).rounded(.up)) }
        let key = Key(style: style, pixels: pixels, scale: scale)
        if let known = cache[key] { return known }
        guard let context = bitmap(pixels, pixels) else { return nil }
        let radius = CGFloat(pixels) / 2 / scale
        context.scaleBy(x: scale, y: scale)
        draw(style, center: CGPoint(x: radius, y: radius), radius: radius, in: context)
        guard let image = context.makeImage() else { return nil }
        if cachedPixels > 40_000_000 { cache.removeAll(); cachedPixels = 0 }
        cache[key] = image
        cachedPixels += pixels * pixels
        return image
    }

    /// In the byte order that the screen uses, so that Core Animation takes the image as it is.
    static func bitmap(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    static func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    }

    static func draw(_ style: Style, center c: CGPoint, radius r: CGFloat, in context: CGContext) {
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        let sand: UInt32 = 0xD8CBB3, white: UInt32 = 0xFFFFFF
        let body: [(CGFloat, CGColor)], rim: [(CGFloat, CGColor)]
        var width = min(max(0.03 * r, 1), 1.6)
        switch style {
        case .solid(let hex):
            body = [(0, color(hex, 0.95)), (0.55, color(hex, 0.62)), (1, color(hex, 0.34))]
            rim = [(0, color(white, 0.75)), (0.35, color(hex, 0.9)), (1, color(hex, 0.35))]
        case .dense(let hex):
            body = [(0, color(hex, 1)), (0.55, color(hex, 0.86)), (1, color(hex, 0.55))]
            rim = [(0, color(white, 0.75)), (0.35, color(hex, 0.9)), (1, color(hex, 0.35))]
            width = max(0.03 * r, 4)
        case .glass:
            body = [(0, color(sand, 0.20)), (0.7, color(sand, 0.09)), (1, color(sand, 0.05))]
            rim = [(0, color(0xEDE6D8, 0.55)), (0.35, color(sand, 0.18)), (1, color(sand, 0.10))]
        }
        context.saveGState()
        context.addEllipse(in: circle)
        context.clip()
        context.drawRadialGradient(gradient(body), startCenter: CGPoint(x: c.x - 0.35 * r, y: c.y + 0.45 * r), startRadius: 0.05 * r,
                                   endCenter: c, endRadius: r, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        if r > 16 {
            context.saveGState()
            context.translateBy(x: c.x - 0.30 * r, y: c.y + 0.58 * r)
            context.rotate(by: 0.5)
            context.scaleBy(x: 0.36 * r, y: 0.16 * r)
            let strength: CGFloat = style == .glass ? 0.16 : 0.34
            context.drawRadialGradient(gradient([(0, color(white, strength)), (1, color(white, 0))]),
                                       startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
            context.restoreGState()
        }
        context.restoreGState()
        context.saveGState()
        context.setLineWidth(width)
        context.addEllipse(in: circle.insetBy(dx: width / 2, dy: width / 2))
        context.replacePathWithStrokedPath()
        context.clip()
        context.drawLinearGradient(gradient(rim), start: CGPoint(x: c.x - 0.7 * r, y: c.y + r), end: CGPoint(x: c.x + 0.7 * r, y: c.y - r),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    /// Name and amount, with a dark glow behind them when they sit on glass. Comes with the size it covers, centred on the orb.
    static func label(_ name: String, _ style: OrbLabel.Style, amount: String, radius r: CGFloat, onGlass: Bool, scale: CGFloat) -> (image: CGImage, size: CGSize)? {
        guard r > 24 else { return nil }
        let size = min(max(0.19 * r, 10.5), 22)
        let titleFont = NSFont.systemFont(ofSize: size, weight: .semibold)
        let lines = OrbLabel.lines(name, style, width: 1.62 * r, twoLines: r > 46) { ($0 as NSString).size(withAttributes: [.font: titleFont]).width }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 6 * scale
        func text(_ string: String, _ font: NSFont, _ alpha: CGFloat) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(alpha), .paragraphStyle: paragraph, .shadow: shadow])
        }
        // Without a name the size takes its place.
        var rows = lines.map { text($0, titleFont, 1) }
        rows.append(text(amount, lines.isEmpty ? titleFont : .systemFont(ofSize: size * 0.78), lines.isEmpty ? 1 : 0.82))
        let heights = rows.map { ceil($0.size().height) }
        let widest = rows.map { $0.size().width }.max() ?? r, reach = onGlass ? min(0.75 * r, 0.95 * widest) : 0
        let half = CGSize(width: min(r, max(widest / 2 + 12, reach)), height: min(r, max(heights.reduce(0, +) / 2 + 12, reach)))
        let wide = Int((half.width * 2 * scale).rounded(.up)), high = Int((half.height * 2 * scale).rounded(.up))
        guard let context = bitmap(wide, high) else { return nil }
        let covers = CGSize(width: CGFloat(wide) / scale, height: CGFloat(high) / scale), middle = CGPoint(x: covers.width / 2, y: covers.height / 2)
        context.scaleBy(x: scale, y: scale)
        if onGlass {
            let dark: UInt32 = 0x181816
            context.drawRadialGradient(gradient([(0, color(dark, 0.6)), (0.55, color(dark, 0.38)), (1, color(dark, 0))]),
                                       startCenter: middle, startRadius: 0, endCenter: middle, endRadius: reach, options: [])
        }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        var top = middle.y + heights.reduce(0, +) / 2
        for (row, height) in zip(rows, heights) {
            top -= height
            row.draw(with: CGRect(x: middle.x - r, y: top, width: r * 2, height: height), options: .usesLineFragmentOrigin)
        }
        NSGraphicsContext.current = previous
        return context.makeImage().map { ($0, covers) }
    }

    enum Badge: Hashable { case checked, empty, locked }
    static let badgeRadius: CGFloat = 12
    private static var badges: [Badge: CGImage] = [:]
    static func badge(_ badge: Badge) -> CGImage? {
        if let known = badges[badge] { return known }
        guard let context = bitmap(96, 96) else { return nil }
        context.scaleBy(x: 4, y: 4)
        let disc = CGRect(x: 1, y: 1, width: 22, height: 22)
        context.setFillColor(badge == .checked ? color(0x2F6BFF, 1) : color(0x1E1E1C, 0.9))
        context.fillEllipse(in: disc)
        context.setStrokeColor(badge == .checked ? color(0xFFFFFF, 0.9) : color(0xD8CBB3, 0.7))
        context.setLineWidth(1.5)
        context.strokeEllipse(in: disc)
        if badge != .empty {
            let name = badge == .checked ? "checkmark" : "lock.fill"
            let configuration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold).applying(.init(paletteColors: [badge == .checked ? .white : NSColor(Theme.sand)]))
            if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let previous = NSGraphicsContext.current
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                symbol.draw(in: CGRect(x: 12 - symbol.size.width / 2, y: 12 - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height))
                NSGraphicsContext.current = previous
            }
        }
        badges[badge] = context.makeImage()
        return badges[badge]
    }

    /// The 1024 pt app icon.
    static func icon(pixels: Int) -> CGImage? {
        guard let context = bitmap(pixels, pixels) else { return nil }
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: 1024 - y) }
        let tile = Path(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerRadius: 185, style: .continuous).cgPath
        let unit = CGFloat(pixels) / 1024
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 24 * unit, color: color(0, 0.35))
        context.addPath(tile); context.setFillColor(color(0x262622, 1)); context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(tile); context.clip()
        context.drawRadialGradient(gradient([(0, color(0x3B3933, 1)), (0.6, color(0x262622, 1)), (1, color(0x171715, 1))]),
                                   startCenter: point(470, 380), startRadius: 0, endCenter: point(470, 380), endRadius: 620, options: .drawsAfterEndLocation)
        context.restoreGState()
        draw(.glass, center: point(512, 512), radius: 330, in: context)
        context.saveGState()
        context.setLineWidth(7)
        context.addEllipse(in: CGRect(x: 512 - 326.5, y: 512 - 326.5, width: 653, height: 653))
        context.replacePathWithStrokedPath(); context.clip()
        context.drawLinearGradient(gradient([(0, color(0xFFFFFF, 0.9)), (0.35, color(0xD8CBB3, 0.35)), (1, color(0xD8CBB3, 0.22))]),
                                   start: point(281, 182), end: point(743, 842), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
        for (x, y, r, hex) in [(420, 560, 168, 0x2F6BFF), (676, 440, 108, 0xD63A00), (660, 652, 84, 0xBF980B), (500, 310, 66, 0xF15EB2), (781, 582, 38, 0x0B8F6C)] as [(CGFloat, CGFloat, CGFloat, UInt32)] {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -8 * unit), blur: 20 * unit, color: color(0, 0.4))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(.dense(hex), center: point(x, y), radius: r, in: context)
            context.endTransparencyLayer()
            context.restoreGState()
        }
        return context.makeImage()
    }
}
