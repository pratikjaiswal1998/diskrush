import AppKit
import CoreImage
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// A blurred still of the window, shown behind the review card. A still costs nothing while it is up.
@MainActor
enum Backdrop {
    static weak var window: NSWindow?

    static func picture(scale: CGFloat, withButtons: Bool = false) -> NSBitmapImageRep? {
        guard let view = withButtons ? window?.contentView?.superview : window?.contentView else { return nil }
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
    static func capture() -> CGImage? {
        guard let still = picture(scale: 1)?.cgImage else { return nil }
        let image = CIImage(cgImage: still)
        let blurred = image.clampedToExtent().applyingGaussianBlur(sigma: 14).cropped(to: image.extent)
        return CIContext().createCGImage(blurred, from: image.extent)
    }
}

struct WindowReader: NSViewRepresentable {
    final class Reader: NSView {
        override func viewDidMoveToWindow() {
            guard let window else { return }
            Backdrop.window = window
            // An empty toolbar moves the window's three buttons down and in, onto the side panel.
            if window.toolbar == nil { window.toolbar = NSToolbar() }
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) {}
}

@MainActor
enum Icons {
    private static var cache: [String: NSImage] = [:]
    static func icon(path: String?, name: String, isFolder: Bool, demo: Bool) -> NSImage {
        let ext = (name as NSString).pathExtension
        let key = demo || path == nil ? "type:\(isFolder && ext.isEmpty):\(ext)" : path!
        if let known = cache[key] { return known }
        let icon: NSImage
        if let path, !demo { icon = NSWorkspace.shared.icon(forFile: path) }
        else { icon = NSWorkspace.shared.icon(for: ext.isEmpty ? (isFolder ? .folder : .data) : UTType(filenameExtension: ext) ?? .data) }
        if cache.count > 2000 { cache.removeAll() }
        cache[key] = icon
        return icon
    }
}

/// The Finder icon, replaced by a Quick Look thumbnail where that is wanted and there is one.
struct ItemIcon: View {
    let model: AppModel
    let item: StageItem
    var size: CGFloat = 24
    var thumbnail = false
    @State private var picture: NSImage?

    var body: some View {
        let path = model.path(item)
        Group {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 4))
            } else if item.isRest || item.node?.isSynthetic == true {
                Image(systemName: item.isRest ? "circle.grid.2x2.fill" : item.isHidden ? "eye.slash.fill" : "apple.logo")
                    .font(.system(size: size * 0.6)).foregroundStyle(Theme.muted)
            } else {
                Image(nsImage: Icons.icon(path: path, name: item.name, isFolder: item.isFolder, demo: model.isDemo)).resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: path) {
            guard thumbnail, model.showsThumbnails, !model.isDemo, let path, item.node?.isPackage != true else { return }
            let request = QLThumbnailGenerator.Request(fileAt: URL(filePath: path), size: CGSize(width: size, height: size), scale: 2, representationTypes: .thumbnail)
            if let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { picture = made.nsImage }
        }
    }
}

struct AccentButton: ButtonStyle {
    var height: CGFloat = 48
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: height > 44 ? 15 : 13.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, height * 0.5)
            .frame(maxWidth: fullWidth ? .infinity : nil).frame(height: height)
            .background(Theme.accent, in: .capsule)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(.capsule)
    }
}
struct QuietButton: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(configuration.isPressed ? Theme.text : Theme.sand)
            .padding(.horizontal, 14).frame(height: 32)
            .background(filled ? Theme.raised : .clear, in: .capsule)
            .overlay { if filled { Capsule().strokeBorder(Theme.hairlineStrong) } }
            .contentShape(.capsule)
    }
}
struct RoundButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isEnabled ? Theme.text : Theme.muted.opacity(0.5))
            .frame(width: 30, height: 30)
            .background(configuration.isPressed ? Theme.sand.opacity(0.2) : Theme.raised, in: .circle)
            .overlay(Circle().strokeBorder(Theme.hairline))
            .contentShape(.circle)
    }
}
