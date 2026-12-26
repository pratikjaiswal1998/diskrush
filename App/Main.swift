import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        if Check.runIfAsked() { return }
        #if DEBUG || REPORTS
        if EngineReport.runIfAsked() { return }
        #endif
        #if DEBUG
        if Shots.runIfAsked() || FlowTest.runIfAsked() || UninstallTest.runIfAsked() { return }
        #endif
        MainApp.main()
    }
}

struct MainApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        let model = delegate.model
        Window("\(AppInfo.name)", id: "main") { RootView(model: model) }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: WindowSize.usual.width, height: WindowSize.usual.height)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Scan Macintosh HD") { model.scan(nil) }.disabled(model.screen == .scanning || model.review != nil || model.apps.isBusy)
                    Button("Rescan") { model.rescan() }.keyboardShortcut("r").disabled(model.screen != .map || model.review != nil)
                    Button("Uninstall Apps") { model.openApps() }.disabled(!model.canOpenApps)
                }
                CommandMenu("Go") {
                    Button("Back") { model.goBack() }.keyboardShortcut("[").disabled(!model.canGoBack || !canMove)
                    Button("Forward") { model.goForward() }.keyboardShortcut("]").disabled(!model.canGoForward || !canMove)
                    Button("Enclosing Folder") { model.goUp() }.disabled(!model.canGoUp || !canMove)
                }
            }
    }
    private var canMove: Bool { delegate.model.screen == .map && delegate.model.tab == .folders && delegate.model.review == nil }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if DEBUG
    let model = SmallWindow.isAsked ? SmallWindow.model() : AppModel()
    #else
    let model = AppModel()
    #endif
    private var keys: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG || REPORTS
        ZoomReport.startIfAsked(model)
        #endif
        // `open -a <app> --args --scan FOLDER` starts with that folder, as if it had been chosen.
        let arguments = CommandLine.arguments
        if let at = arguments.firstIndex(of: "--scan"), at + 1 < arguments.count { model.scan(arguments[at + 1].trimmedSlash) }
        // After SwiftUI has put the window where it was last time, perhaps on a bigger screen.
        DispatchQueue.main.async { Backdrop.window.map(WindowSize.fit) }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] event in
            // Typing in the search field keeps its normal keys, and so do panels.
            if event.window?.firstResponder is NSText || event.window !== Backdrop.window { return event }
            return model.handle(event) ? nil : event
        }
    }
    #if DEBUG
    /// `<app> --window-check FILE` starts normally with demo data, saves a picture of its own window, prints
    /// which views get clicks along the top, and quits.
    func applicationWillFinishLaunching(_ notification: Notification) {
        SmallWindow.runIfAsked(model)
        guard let at = CommandLine.arguments.firstIndex(of: "--window-check"), at + 1 < CommandLine.arguments.count else { return }
        let file = URL(filePath: CommandLine.arguments[at + 1])
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            model.showsThumbnails = false
            model.finish(Demo.result())
            try? await Task.sleep(for: .seconds(1.5))
            if let window = Backdrop.window, let frame = window.contentView?.superview {
                print("size \(window.frame.size), toolbar \(window.toolbar != nil), inside the screen \(window.screen?.visibleFrame.contains(window.frame) == true)")
                let laptop = CGRect(x: 0, y: 70, width: 1024, height: 545)
                window.setFrame(WindowSize.fitted(window.frame, in: laptop), display: true)
                print("on a small screen \(window.frame), fits \(laptop.contains(window.frame))")
                // What a person gets by dragging the corner as far in as it goes.
                window.setFrame(CGRect(origin: laptop.origin, size: window.minSize), display: true)
                try? await Task.sleep(for: .seconds(1))
                print("smallest \(window.frame.size), content \(window.contentView?.frame.size ?? .zero), minimum \(window.minSize) and \(window.contentMinSize)")
                let width: CGFloat = window.frame.width
                let spots: [CGFloat] = [310, 348, width - 230, width - 160, width - 70]
                for x in spots {
                    let p = CGPoint(x: x, y: frame.bounds.height - 32)
                    print("click at \(Int(x)),32 goes to \(frame.hitTest(p).map { String(describing: type(of: $0)) } ?? "nothing")")
                }
                try? Backdrop.picture(scale: 2, withButtons: true)?.representation(using: .png, properties: [:])?.write(to: file)
            }
            exit(0)
        }
    }
    #endif

    func applicationDidBecomeActive(_ notification: Notification) { model.appBecameActive() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
