#if DEBUG
import AppKit
import SwiftUI

/// `<app> --shots FOLDER [--real] [--no-access] [--small]` draws every screen into PNG files at 2x and quits. Nothing is moved or
/// changed, no window comes to the front, and no screen recording is involved.
@MainActor
enum Shots {
    static func runIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        guard let at = arguments.firstIndex(of: "--shots") ?? arguments.firstIndex(of: "--frames"), at + 1 < arguments.count else { return false }
        let folder = URL(filePath: arguments[at + 1]), real = arguments.contains("--real")
        Demo.hasFullAccess = !arguments.contains("--no-access")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await take(folder, real: real, frames: arguments.contains("--frames"), small: arguments.contains("--small"))
            exit(0)
        }
        app.run()
        return true
    }

    /// `<app> --frames FOLDER`: zooming into Movies and out again, moment by moment, for an animation.
    private static func zoom(_ model: AppModel, _ settle: (Double) async -> Void, _ save: (String) -> Void, _ stage: () -> StageNSView?) async {
        var number = 0
        func next(_ what: String, _ t: Double) { number += 1; save(String(format: "%03d-", number) + what + String(format: "-%03dms", Int((t * 1000).rounded()))) }
        func open(_ name: String) { if let item = model.visibleItems.first(where: { $0.name == name }) { model.open(item.id) } }
        model.finish(Demo.result()); await settle(1)
        open("Users"); await settle(1.2); open("demo"); await settle(1.2)
        guard let movies = model.visibleItems.first(where: { $0.name == "Movies" })?.id, let stage = stage() else { return }
        // Nearly all of the motion is over after half a second.
        let steps = 24, step = 0.02, longest = StageNSView.longestMotion
        next("home", 0)
        for i in 1...steps {
            stage.freezeAt = step * Double(i)
            model.open(movies); await settle(0.08); next("in", step * Double(i))
            stage.freezeAt = longest; stage.settleNow()
            model.goUp(); await settle(0.08); stage.settleNow()
        }
        model.open(movies); await settle(0.2); stage.settleNow(); await settle(0.1); next("movies", 0)
        // The folder's label fades in once the motion has ended.
        var times: [Double] = (1...steps).map { step * Double($0) }
        times.append(contentsOf: [0.04, 0.08, 0.12].map { longest + $0 })
        for t in times {
            stage.freezeAt = min(t, longest)
            model.goUp(); await settle(0.08)
            if t > longest { stage.freezeArrival(of: movies, after: t - longest) }
            next("out", t)
            stage.freezeAt = longest; stage.settleNow()
            model.open(movies); await settle(0.08); stage.settleNow()
        }
    }

    private static func take(_ folder: URL, real: Bool, frames: Bool, small: Bool) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = small ? SmallWindow.model() : real ? AppModel() : AppModel(home: "/Users/demo", isDemo: true)
        model.showsThumbnails = false
        if !real { model.usage = Demo.usage; model.purgeable = 14_200_000_000; model.hasFullAccess = Demo.hasFullAccess }
        // @Sendable, because SwiftUI may call it while it draws on another thread.
        let host = NSHostingView(rootView: RootView(model: model).transaction { @Sendable in $0.disablesAnimations = true })
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1360, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.setContentSize(small ? WindowSize.smallest : WindowSize.usual)
        Backdrop.window = window

        func settle(_ seconds: Double = 0.9) async { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .seconds(seconds)); host.layoutSubtreeIfNeeded() }
        // At most 10 seconds for all pictures together: some Macs never answer.
        var patience = 100
        func icons() async { while patience > 0, Icons.shared.pending > 0 { patience -= 1; await settle(0.1) } }
        func save(_ name: String) {
            guard let png = Backdrop.picture(scale: 2, withButtons: true)?.representation(using: .png, properties: [:]) else { print("no picture: \(name)"); return }
            do { try png.write(to: folder.appending(path: name + ".png")); print(name) } catch { print("\(name): \(error)") }
        }
        func stage() -> StageNSView? {
            func find(_ view: NSView) -> StageNSView? { view as? StageNSView ?? view.subviews.lazy.compactMap(find).first }
            return find(host)
        }

        if small {
            for screen in SmallWindow.screens { screen.show(model); await settle(1.2); await icons(); save(screen.name) }
            return
        }
        if frames { await zoom(model, settle, save, stage); return }
        await settle(1.4); save("1-start")
        if real {
            model.scan(nil)
            var pictured = false
            while model.screen == .scanning {
                try? await Task.sleep(for: .milliseconds(100))
                if !pictured, (model.progress.fraction ?? 0) > 0.45 { pictured = true; host.layoutSubtreeIfNeeded(); save("2-scanning") }
            }
        } else {
            let result = Demo.result()
            model.screen = .scanning
            model.scanned(Demo.progress(result, share: 0.55))
            await settle(); save("2-scanning")
            model.finish(result)
        }
        await settle(1.2); await icons(); save("3-map")
        if let item = model.visibleItems.first(where: \.isFolder) {
            model.hover(item.id, from: .stage)
            model.hoverCircle = stage()?.circle(of: item.id)
            await settle(0.5); await icons(); save("4-map-hover")
            model.hover(nil, from: .stage); model.hoverCircle = nil
            await settle(0.4)
            for (index, t) in [0.05, 0.13, 0.24].enumerated() {
                stage()?.freezeAt = t
                model.open(item.id); await settle(0.4); save("5-zoom-in-\(index + 1)")
                stage()?.freezeAt = nil
                stage()?.settleNow()
                model.goBack(); await settle(1.0)
            }
            model.open(item.id); await settle(1.0)
            for _ in 0..<2 {
                guard let inner = model.visibleItems.first(where: \.opensOnClick), !model.visibleItems.contains(where: \.isSelectable) else { break }
                model.open(inner.id); await settle(1.0)
            }
            if !real, let movies = model.visibleItems.first(where: { $0.name == "Movies" }) { model.open(movies.id); await settle(1.0) }
            for one in model.visibleItems.filter(\.isSelectable).prefix(3) { model.toggle(one.id) }
            await settle(0.6); await icons(); save("6-inside-folder")
        }
        model.choose(.biggest); await settle(1.0); await icons(); save("7-biggest")
        if model.selection.isEmpty { for one in model.visibleItems.filter(\.isSelectable).prefix(3) { model.toggle(one.id) } }
        await settle(0.4)
        let chosen = model.selectedItems
        model.openReview(); await settle(0.6); await icons(); save("8-review")
        // Pretend results: nothing is moved for a picture.
        var pretend = chosen.map { AppModel.Finished(item: $0, outcome: .success(TrashedItem(originalPath: $0.path, trashURL: URL(filePath: "/"), key: $0.candidate.key))) }
        model.showDone(pretend); await settle(0.6); await icons(); save("9-done")
        if let last = pretend.popLast() {
            pretend.append(AppModel.Finished(item: last.item, outcome: .failure(.notAllowed)))
            model.showDone(pretend); await settle(0.6); await icons(); save("9-done-partly")
        }
        model.closeReview(); model.openApps()
        _ = await SmallWindow.until(15) { !model.apps.isLoading }
        await settle(1.2); await icons(); save("10-apps")
        if let app = model.apps.shown.first(where: { $0.name == "Sketchpad" }) ?? model.apps.shown.first {
            model.apps.choose(app)
            _ = await SmallWindow.until(15) { model.apps.phase == .ready }
            await settle(0.8); await icons(); save("11-app")
            // Pretend: nothing is moved for a picture.
            model.apps.pretendDone(); await settle(0.8); await icons(); save("12-app-done")
        }
    }
}
#endif
