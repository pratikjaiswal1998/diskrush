#if DEBUG
import AppKit

/// Temporary. `<app> --click-report` shows the app's real window with demo data and prints what happens to presses on its buttons,
/// in several states of the window: presses handed to the window inside the app and, on a test machine that allows it, the
/// system's own mouse. Presses end outside the button, so that nothing starts. On any other Mac the mouse is never touched.
@MainActor
enum ClickReport {
    static let arguments = CommandLine.arguments
    static var isAsked: Bool { arguments.contains("--click-report") }
    static let hasBorder = !arguments.contains("--no-border")
    static let borderTakesClicks = !arguments.contains("--border-lets-through")
    private static var mayClick = false
    private static var monitor: Any?
    private static var isHanding = false

    /// State 6: a press that starts on a control in the top row goes straight to the content view, with its drag and release.
    private static func startHanding(_ window: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak window] event in
            guard let window, event.window === window, let content = window.contentView else { return event }
            let p = CGPoint(x: event.locationInWindow.x, y: content.bounds.height - event.locationInWindow.y)
            switch event.type {
            case .leftMouseDown:
                isHanding = ButtonNote.all.values.contains { $0.isEnabled && $0.frame.midY < 52 && $0.frame.contains(p) && ["", "Folders", "Biggest files", "crumb"].contains($0.name) }
                guard isHanding else { return event }
                content.mouseDown(with: event)
            case .leftMouseDragged:
                guard isHanding else { return event }
                content.mouseDragged(with: event)
            default:
                guard isHanding else { return event }
                isHanding = false
                content.mouseUp(with: event)
            }
            return nil
        }
    }
    private static func stopHanding() { monitor.map(NSEvent.removeMonitor); monitor = nil; isHanding = false }

    static func runIfAsked(_ model: AppModel) {
        guard isAsked else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            await report(model)
            exit(0)
        }
    }

    private struct State { let name: String; let set: (NSWindow) -> Void; let undo: (NSWindow) -> Void }
    private static func states(_ window: NSWindow) -> [State] {
        let clear = window.titlebarAppearsTransparent, background = window.isMovableByWindowBackground, movable = window.isMovable, toolbar = window.toolbar
        return [
            State(name: "1 transparent title bar", set: { $0.titlebarAppearsTransparent = true }, undo: { $0.titlebarAppearsTransparent = clear }),
            State(name: "2 not movable by background", set: { $0.isMovableByWindowBackground = false }, undo: { $0.isMovableByWindowBackground = background }),
            State(name: "3 not movable", set: { $0.isMovable = false }, undo: { $0.isMovable = movable }),
            State(name: "4 no toolbar", set: { $0.toolbar = nil }, undo: { $0.toolbar = toolbar; $0.toolbarStyle = .unified }),
            State(name: "6 handed over by a monitor", set: startHanding, undo: { _ in stopHanding() }),
        ]
    }

    private static func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
    private static func describe(_ w: NSWindow) -> String {
        "transparent \(w.titlebarAppearsTransparent), toolbar \(w.toolbar != nil), style \(w.toolbarStyle.rawValue), movable \(w.isMovable), by background \(w.isMovableByWindowBackground), mask \(w.styleMask.rawValue), key \(w.isKeyWindow), active \(NSApplication.shared.isActive), safe top \(w.contentView?.safeAreaInsets.top ?? -1), \(w.frame)"
    }
    private static func tree(_ view: NSView, _ depth: Int = 0) {
        let f = view.convert(view.bounds, to: nil)
        print("  tree " + String(repeating: "  ", count: depth) + "\(String(describing: type(of: view)).prefix(60)) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))\(view.isHidden ? " hidden" : "")\(view.mouseDownCanMoveWindow ? " moves" : "")")
        if depth < 9 { for inner in view.subviews.prefix(12) { tree(inner, depth + 1) } }
    }
    private static func chain(_ p: CGPoint, _ window: NSWindow) -> String {
        var parts: [String] = [], view = window.contentView?.superview?.hitTest(p)
        while let one = view {
            let f = one.convert(one.bounds, to: nil)
            parts.append("\(String(describing: type(of: one)).prefix(45)) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)) moves=\(one.mouseDownCanMoveWindow) first=\(one.acceptsFirstMouse(for: nil))")
            view = one.superview
        }
        return parts.isEmpty ? "nothing" : parts.joined(separator: " < ")
    }

    private static func send(_ type: NSEvent.EventType, _ p: CGPoint, _ window: NSWindow, count: Int = 1) {
        guard let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) else { return }
        // A monitor only sees what comes through the app's queue.
        if monitor == nil { window.sendEvent(event) } else { NSApplication.shared.postEvent(event, atStart: false) }
    }
    private static func post(_ type: CGEventType, _ p: CGPoint, count: Int = 1) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event?.post(tap: .cghidEventTap)
    }
    /// Presses a tab and lets go beside it, then double-clicks it and an empty place: does the tab change, does the window?
    private static func careful(_ model: AppModel, _ window: NSWindow, _ state: String) async {
        for real in mayClick ? [false, true] : [false] {
            guard let p = place("Biggest files", window) else { return }
            let frame = window.frame
            func one(_ type: NSEvent.EventType, _ at: CGPoint, _ count: Int = 1) async {
                if real { post(type == .leftMouseDown ? .leftMouseDown : type == .leftMouseUp ? .leftMouseUp : .leftMouseDragged, onScreen(at, window), count: count) } else { send(type, at, window, count: count) }
                await pause(40)
            }
            let low = CGPoint(x: p.x, y: p.y - 70)
            await one(.leftMouseDown, p); await one(.leftMouseDragged, low); await one(.leftMouseUp, low); await pause(400)
            var line = "    [\(state)] \(real ? "REAL" : "sent"): let go beside the tab: \(model.tab == .folders ? "nothing happens" : "CHANGED THE TAB")"
            model.choose(.folders); await pause(300)
            for count in [1, 2] { await one(.leftMouseDown, p, count); await one(.leftMouseUp, p, count) }
            await pause(900)
            line += "; double-click on the tab: tab \(model.tab == .biggest ? "changes" : "LOST"), window \(window.frame == frame ? "stays" : "CHANGED to \(window.frame)")"
            window.setFrame(frame, display: true); model.choose(.folders); await pause(400)
            print(line)
        }
    }
    private static func onScreen(_ p: CGPoint, _ window: NSWindow) -> CGPoint {
        CGPoint(x: window.frame.minX + p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - window.frame.minY - p.y)
    }

    /// One press at a point of the window (y up) that ends 60 points lower. `count` says how often the button was pressed so far.
    private static func press(_ p: CGPoint, _ window: NSWindow, real: Bool, count: () -> Int) async -> String {
        let before = count(), origin = window.frame.origin
        if real {
            let q = onScreen(p, window)
            post(.mouseMoved, q); await pause(120); post(.leftMouseDown, q); await pause(300)
            let arrived = count() > before
            for step in 1...6 { post(.leftMouseDragged, CGPoint(x: q.x, y: q.y + CGFloat(step) * 10)); await pause(20) }
            post(.leftMouseUp, CGPoint(x: q.x, y: q.y + 60)); await pause(200)
            return result(arrived, window, origin)
        }
        send(.leftMouseDown, p, window); await pause(250)
        let arrived = count() > before, low = CGPoint(x: p.x, y: p.y - 60)
        send(.leftMouseDragged, low, window); send(.leftMouseUp, low, window); await pause(80)
        return result(arrived, window, origin)
    }
    private static func result(_ arrived: Bool, _ window: NSWindow, _ origin: CGPoint) -> String {
        let moved = window.frame.origin != origin
        defer { if moved { window.setFrameOrigin(origin) } }
        return (arrived ? "arrives" : "LOST") + (moved ? " (window moved by \(Int(window.frame.minX - origin.x)),\(Int(window.frame.minY - origin.y)))" : "")
    }
    /// A whole click, real or sent.
    private static func click(_ p: CGPoint, _ window: NSWindow, real: Bool) async {
        if real { let q = onScreen(p, window); post(.mouseMoved, q); await pause(120); post(.leftMouseDown, q); await pause(80); post(.leftMouseUp, q) }
        else { send(.leftMouseDown, p, window); await pause(80); send(.leftMouseUp, p, window) }
        await pause(500)
    }

    private static func buttons(_ window: NSWindow) -> [(id: UUID, at: CGPoint)] {
        let height = window.contentView?.bounds.height ?? 0
        return ButtonNote.all.filter { $0.value.name.isEmpty && $0.value.isEnabled }.sorted { ($0.value.frame.minY, $0.value.frame.minX) < ($1.value.frame.minY, $1.value.frame.minX) }
            .map { ($0.key, CGPoint(x: $0.value.frame.midX, y: height - $0.value.frame.midY)) }
    }
    private static func place(_ name: String, _ window: NSWindow) -> CGPoint? {
        let height = window.contentView?.bounds.height ?? 0
        return ButtonNote.all.values.first { $0.name == name }.map { CGPoint(x: $0.frame.midX, y: height - $0.frame.midY) }
    }
    private static func both(_ id: UUID, _ p: CGPoint, _ window: NSWindow) async -> String {
        let count = { ButtonNote.all[id]?.presses ?? -1 }
        let sent = await press(p, window, real: false, count: count)
        return "sent \(sent)" + (mayClick ? ", REAL \(await press(p, window, real: true, count: count))" : "")
    }
    private static func tabs(_ model: AppModel, _ window: NSWindow, _ state: String) async {
        for real in mayClick ? [false, true] : [false] {
            var line = "    [\(state)] tabs, \(real ? "REAL" : "sent") clicks:"
            for (name, tab) in [("Biggest files", AppModel.Tab.biggest), ("Folders", .folders)] {
                guard let p = place(name, window) else { line += " no \(name)"; continue }
                await click(p, window, real: real)
                line += " \(name) \(model.tab == tab ? "works" : "LOST")"
                model.choose(tab); await pause(400)
            }
            print(line)
        }
    }

    private static func report(_ model: AppModel) async {
        guard let window = Backdrop.window, let host = window.contentView, let root = host.superview, let screen = NSScreen.screens.first else { print("no window"); return }
        let isTestMachine = ProcessInfo.processInfo.environment["CI"] != nil
        // Asks nobody: it only says whether posting is allowed already.
        mayClick = isTestMachine && CGPreflightPostEventAccess()
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), real mouse \(mayClick ? "allowed" : isTestMachine ? "NOT ALLOWED on this machine" : "left alone"), card border \(hasBorder ? borderTakesClicks ? "as it is" : "lets clicks through" : "gone")")
        let onlyStart = !hasBorder || !borderTakesClicks
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        for size in [WindowSize.usual, WindowSize.smallest] {
            let free = screen.visibleFrame
            window.setFrame(WindowSize.fitted(CGRect(x: free.minX + 20, y: free.maxY - size.height - 20, width: size.width, height: size.height), in: free), display: true)
            await pause(500)
            print("\n== \(Int(window.frame.width))x\(Int(window.frame.height)): \(describe(window))")
            for item in SmallWindow.screens.prefix(onlyStart ? 1 : 4) {
                item.show(model)
                host.layoutSubtreeIfNeeded(); await pause(900); host.layoutSubtreeIfNeeded()
                print("-- \(item.name)")
                if item.name == "1-start" || item.name == "3-map" { tree(root) }
                for button in buttons(window) {
                    print("  \(Int(button.at.x)),\(Int(host.bounds.height - button.at.y)): \(await both(button.id, button.at, window))")
                    print("    \(chain(button.at, window))")
                }
                if item.name == "3-map" {
                    await tabs(model, window, "0 as it is")
                    await careful(model, window, "0 as it is")
                    model.choose(.biggest); await pause(900); print("  with the biggest files: \(describe(window))"); tree(root)
                    for button in buttons(window) { print("  biggest \(Int(button.at.x)),\(Int(host.bounds.height - button.at.y)): \(await both(button.id, button.at, window))") }
                    model.choose(.folders); await pause(900)
                }
                if item.name == "2-scanning" { continue }
                for state in states(window) {
                    state.set(window); await pause(500)
                    print("  [\(state.name)] \(describe(window))")
                    for button in buttons(window) { print("    [\(state.name)] \(Int(button.at.x)),\(Int(host.bounds.height - button.at.y)): \(await both(button.id, button.at, window))") }
                    if item.name == "3-map" { await tabs(model, window, state.name); if state.name.hasPrefix("6") { await careful(model, window, state.name) } }
                    state.undo(window); await pause(300)
                }
            }
            model.clearSelection()
        }
    }
}
#endif
