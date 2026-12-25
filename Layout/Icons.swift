import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct IconRequest: Hashable, Sendable {
    /// Nil asks for the general icon of that type of file.
    let path: String?
    let type: String
    let isFolder: Bool
    let pixels: Int
}

/// Finder icons, fetched and drawn away from the main thread: macOS's icon service, a sleeping disk or a
/// network folder can take long to answer, and the window must not wait for them.
final class Icons: Sendable {
    /// Finished pixels, so that drawing one never asks the icon service again.
    struct Picture: @unchecked Sendable { let image: CGImage }
    typealias Source = @Sendable (IconRequest) -> Picture?
    private typealias Answer = CheckedContinuation<Picture?, Never>

    static let shared = Icons(source: finderIcon)

    private let source: Source
    /// Its own queue, one at a time: a call that is stuck there holds up other icons and nothing else.
    private let queue = DispatchQueue(label: "icons", qos: .userInitiated)
    private let cache = Guarded<[IconRequest: Picture]>([:])
    private let waiting = Guarded<Int>(0)

    init(source: @escaping Source) { self.source = source }

    /// How many icons someone is still waiting for.
    var pending: Int { waiting.value }
    func cached(_ request: IconRequest) -> Picture? { cache.withLock { $0[request] } }

    /// Nil when there is none, or as soon as the task is cancelled because its row has scrolled away.
    func icon(_ request: IconRequest) async -> Picture? {
        if let known = cached(request) { return known }
        let ticket = Guarded<(answer: Answer?, isOver: Bool)>((nil, false))
        waiting.add(1)
        defer { waiting.add(-1) }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (answer: Answer) in
                let isOver = ticket.withLock { if !$0.isOver { $0.answer = answer }; return $0.isOver }
                if isOver { answer.resume(returning: nil); return }
                queue.async { [self] in
                    guard !ticket.withLock({ $0.isOver }) else { return }
                    let picture = cached(request) ?? source(request)
                    if let picture { cache.withLock { if $0.count > 2000 { $0.removeAll() }; $0[request] = picture } }
                    Self.finish(ticket, picture)
                }
            }
        } onCancel: { Self.finish(ticket, nil) }
    }
    private static func finish(_ ticket: Guarded<(answer: Answer?, isOver: Bool)>, _ picture: Picture?) {
        let answer = ticket.withLock { state in
            defer { state = (nil, true) }
            return state.answer
        }
        answer?.resume(returning: picture)
    }

    private static let finderIcon: Source = { request in
        let icon = if let path = request.path { NSWorkspace.shared.icon(forFile: path) } else {
            NSWorkspace.shared.icon(for: request.type.isEmpty ? (request.isFolder ? .folder : .data) : UTType(filenameExtension: request.type) ?? .data)
        }
        let size = request.pixels
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.interpolationQuality = .high
        icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
        return context.makeImage().map(Picture.init)
    }
}

/// An item's Finder icon. Until it arrives, a plain symbol.
struct FileIcon: View {
    let path: String?
    let name: String
    let isFolder: Bool
    let demo: Bool
    var size: CGFloat = 24
    var icons = Icons.shared
    @State private var arrived: (request: IconRequest, picture: Icons.Picture)?

    private var request: IconRequest {
        IconRequest(path: demo ? nil : path, type: (name as NSString).pathExtension.lowercased(), isFolder: isFolder, pixels: Int(size * 2))
    }
    private var symbol: String {
        if isFolder { return "folder.fill" }
        return request.type == "app" ? "app.fill" : "doc.fill"
    }

    var body: some View {
        let request = request
        let picture = arrived.flatMap { $0.request == request ? $0.picture : nil } ?? icons.cached(request)
        ZStack {
            if let picture {
                Image(decorative: picture.image, scale: 2).resizable().scaledToFit().transition(.opacity)
            } else {
                Image(systemName: symbol).font(.system(size: size * 0.66)).foregroundStyle(.secondary).transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: request) {
            guard icons.cached(request) == nil, let picture = await icons.icon(request), !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { arrived = (request, picture) }
        }
    }
}
