import AppKit
import SwiftUI
import Testing

@MainActor
struct WaitingTests {
    private func until(_ done: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(10)
        while !done(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
        return done()
    }

    /// The icon service of a broken Mac: it is asked and never answers.
    @Test func rowsDontWaitForIcons() async throws {
        let calls = Guarded<Int>(0), never = DispatchSemaphore(value: 0)
        let icons = Icons { _ in calls.add(1); never.wait(); return nil }
        let rows = VStack { ForEach(0..<20, id: \.self) { FileIcon(path: "/nowhere/\($0).mov", name: "\($0).mov", isFolder: false, demo: false, icons: icons) } }
        let host = NSHostingView(rootView: AnyView(rows))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(await until { calls.value == 1 && icons.pending == 20 })

        // The source is stuck now, and this still runs on the main thread. Every row shows its symbol.
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        var filled = 0, inside = false
        for y in 0..<picture.pixelsHigh {
            let hit = stride(from: 0, to: picture.pixelsWide, by: 1).contains { (picture.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.3 }
            if hit, !inside { filled += 1 }
            inside = hit
        }
        #expect(filled == 20)

        // Rows that go away stop waiting at once, and are never asked for.
        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        #expect(await until { icons.pending == 0 })
        never.signal()
        let next = Icons { _ in nil }
        _ = await next.icon(IconRequest(path: nil, type: "", isFolder: true, pixels: 8))
        try await Task.sleep(for: .milliseconds(100))
        #expect(calls.value == 1)
    }

    @Test func iconsArriveOnceAndStay() async {
        let calls = Guarded<Int>(0)
        let icons = Icons { request in
            calls.add(1)
            let context = CGContext(data: nil, width: request.pixels, height: request.pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            return context?.makeImage().map(Icons.Picture.init)
        }
        let request = IconRequest(path: "/a", type: "", isFolder: true, pixels: 48)
        async let one = icons.icon(request), two = icons.icon(request)
        let both = await (one, two)
        #expect(both.0?.image.width == 48 && both.1 != nil && icons.cached(request) != nil)
        #expect(calls.value == 1 && icons.pending == 0)
    }

    /// The real icon service, asked and drawn on the icon queue, by type and by path.
    /// Left out only where scripts/icon-check.swift has shown that the Mac itself gives no icons.
    @Test(.timeLimit(.minutes(1)), .enabled(if: ProcessInfo.processInfo.environment["NO_ICON_SERVICE"] == nil, "This Mac's icon service doesn't answer."))
    func realIconsAreDrawnOffTheMainThread() async throws {
        let f = try Fixture()
        let types = ["", "app", "photoslibrary", "fcpbundle", "logicx", "gguf", "safetensors", "mov", "zip", "psd", "caf", "db", "no such type"]
        var requests = [IconRequest(path: "/", type: "", isFolder: true, pixels: 48), IconRequest(path: "/Applications", type: "", isFolder: true, pixels: 60),
                        IconRequest(path: "/System/Applications/Calculator.app", type: "app", isFolder: false, pixels: 48),
                        IconRequest(path: f.at("gone.mov"), type: "mov", isFolder: false, pixels: 48)]
        for (i, type) in types.enumerated() {
            let name = "\(i)" + (type.isEmpty ? "" : "." + type)
            try f.file(name, 10)
            for isFolder in [false, true] { requests.append(IconRequest(path: nil, type: type, isFolder: isFolder, pixels: 48)) }
            requests.append(IconRequest(path: f.at(name), type: type, isFolder: false, pixels: 60))
        }
        for request in requests {
            let icon = await Icons.shared.icon(request)
            #expect(icon?.image.width == request.pixels, "\(request)")
        }
    }

    @Test func aSlowAnswerComesLater() async {
        #expect(Waiting.atMost(5, for: { 1 }) == 1)
        let late = Guarded<Int>(0), hold = DispatchSemaphore(value: 0)
        let started = ContinuousClock.now
        #expect(Waiting.atMost(0.05, for: { hold.wait(); return 2 }, late: { late.value = $0 }) == nil)
        #expect(ContinuousClock.now - started < .seconds(3))
        hold.signal()
        #expect(await until { late.value == 2 })
        #expect(await Waiting.elsewhere { Thread.isMainThread } == false)
    }
}
