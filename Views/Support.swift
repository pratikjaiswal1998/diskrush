import AppKit
import CoreImage
import QuickLookThumbnailing
import SwiftUI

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
            if window.toolbar == nil {
                let toolbar = NSToolbar()
                // Nothing to show as icons or text, so no menu for it either.
                if #available(macOS 15, *) { toolbar.allowsDisplayModeCustomization = false }
                window.toolbar = toolbar
            }
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) {}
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
                FileIcon(path: path, name: item.name, isFolder: item.isFolder, demo: model.isDemo, size: size)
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

extension View {
    /// A thin line around something. It never takes a click: on macOS 15 and 26 it could take those of the buttons inside.
    func outline(_ shape: some InsettableShape, _ color: Color) -> some View {
        overlay(shape.strokeBorder(color).allowsHitTesting(false))
    }
}

/// An invisible button. `onTapGesture` misses a press longer than about 0.3 seconds, and any while another app is in front.
struct ClickArea: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Color.clear.contentShape(.rect) }.buttonStyle(.plain).focusable(false)
    }
}

struct AccentButton: ButtonStyle {
    var height: CGFloat = 48
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: height > 44 ? 15 : 13.5, weight: .semibold))
            .foregroundStyle(.white).lineLimit(1).fixedSize(horizontal: !fullWidth, vertical: false)
            .padding(.horizontal, height * 0.5)
            .frame(maxWidth: fullWidth ? .infinity : nil).frame(height: height)
            .background(Theme.accent, in: .capsule(style: .circular))
            .brightness(configuration.isPressed ? -0.08 : 0)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(.capsule)
            .noted(pressed: configuration.isPressed)
    }
}
struct QuietButton: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(configuration.isPressed ? Theme.text : Theme.sand).lineLimit(1).fixedSize()
            .padding(.horizontal, 14).frame(height: 32)
            .background(filled ? Theme.raised : .clear, in: .capsule(style: .circular))
            .outline(Capsule(style: .circular), filled ? Theme.hairlineStrong : .clear)
            .contentShape(.capsule)
            .noted(pressed: configuration.isPressed)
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
            .outline(Circle(), Theme.hairline)
            .contentShape(.circle)
            .noted(pressed: configuration.isPressed)
    }
}

/// Lets the self-test find every button, and see that a click reaches it. Nothing in the released app.
extension View {
    @ViewBuilder func noted(_ name: String = "", pressed: Bool = false) -> some View {
        #if DEBUG
        modifier(ButtonNote(name: name, pressed: pressed))
        #else
        self
        #endif
    }
}
#if DEBUG
struct ButtonNote: ViewModifier {
    struct Entry { var name: String, frame: CGRect, isEnabled: Bool, presses = 0, wanted = CGSize.zero }
    @MainActor static var all: [UUID: Entry] = [:]
    let name: String
    let pressed: Bool
    @State private var id = UUID()
    @State private var frame: CGRect?
    /// The size it would have with all the room it wants.
    @State private var wanted = CGSize.zero
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { note($0) }
            // A list takes rows out and puts them back in the same place.
            .onAppear { if let frame, Self.all[id] == nil { note(frame) } }
            .onChange(of: isEnabled) { Self.all[id]?.isEnabled = isEnabled }
            .onChange(of: pressed) { if pressed { Self.all[id]?.presses += 1 } }
            .background {
                if name.isEmpty {
                    content.fixedSize().hidden().onGeometryChange(for: CGSize.self) { $0.size } action: { wanted = $0; Self.all[id]?.wanted = $0 }
                }
            }
            .onDisappear { Self.all[id] = nil }
    }
    private func note(_ now: CGRect) {
        frame = now
        Self.all[id] = Entry(name: name, frame: now, isEnabled: isEnabled, presses: Self.all[id]?.presses ?? 0, wanted: wanted)
    }
}
#endif
