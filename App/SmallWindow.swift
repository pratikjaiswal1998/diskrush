#if DEBUG
import AppKit
import SwiftUI

/// Every screen in the smallest window, with demo data. The self-test clicks through them and `--shots FOLDER --small` pictures them.
@MainActor
enum SmallWindow {
    struct Screen {
        let name: String
        /// How many of the app's own round, blue and quiet buttons can be used there.
        let buttons: Int
        /// How many of them are in a list, further down than it shows without scrolling.
        var below = 0
        let show: (AppModel) -> Void
    }

    /// `<app> --small-window-test` opens the app's real window with demo data and presses every button. Prints ok or FAIL lines.
    static var isAsked: Bool { CommandLine.arguments.contains("--small-window-test") }
    private static var failures = 0
    private static func expect(_ passed: Bool, _ what: String) {
        print(passed ? "ok    \(what)" : "FAIL  \(what)")
        if !passed { failures += 1 }
    }
    static func runIfAsked(_ model: AppModel) {
        guard isAsked else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            await test(model)
            print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }
    private static func until(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end { if done() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
        return done()
    }

    /// On every screen in the smallest window, each button is fully inside, and a press at its middle and near both ends reaches it.
    /// The presses end outside the button, so that nothing happens: some would start a scan or open System Settings.
    private static func test(_ model: AppModel) async {
        guard let window = Backdrop.window, let host = window.contentView else { expect(false, "there is a window"); return }
        // Far outside every screen, because presses only arrive in a window that is open.
        window.setFrame(CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: WindowSize.smallest), display: true)
        expect(window.minSize == WindowSize.smallest && window.frame.size == WindowSize.smallest, "the window can be made as small as \(window.minSize)")
        let inside = CGRect(origin: .zero, size: WindowSize.smallest)
        func send(_ type: NSEvent.EventType, _ p: CGPoint) {
            guard let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: host.bounds.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            window.sendEvent(event)
        }
        func click(_ name: String, _ index: Int = 0) async {
            let found = ButtonNote.all.values.filter { $0.name == name }.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
            guard index < found.count else { expect(false, "no \(name) to click"); return }
            let p = CGPoint(x: found[index].frame.midX, y: found[index].frame.midY)
            send(.leftMouseDown, p); try? await Task.sleep(for: .milliseconds(60)); send(.leftMouseUp, p)
            try? await Task.sleep(for: .milliseconds(250))
        }
        for screen in screens {
            screen.show(model)
            host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .seconds(0.8)); host.layoutSubtreeIfNeeded()
            let usable = ButtonNote.all.filter { $0.value.name.isEmpty && $0.value.isEnabled }
            expect(host.bounds.size == inside.size && usable.count == screen.buttons, "\(screen.name): \(usable.count) of \(screen.buttons) buttons in the smallest window")
            var unreached: [CGFloat] = []
            for (id, button) in usable {
                let label = button.wanted.width <= button.frame.width + 0.5 && button.wanted.height <= button.frame.height + 0.5
                expect(inside.contains(button.frame) && label, "\(screen.name): the button at \(button.frame) is inside and has room for its words")
                let spots: [CGFloat] = [button.frame.midX, button.frame.minX + 8, button.frame.maxX - 8]
                for x in spots {
                    let before = ButtonNote.all[id]?.presses ?? 0
                    send(.leftMouseDown, CGPoint(x: x, y: button.frame.midY))
                    let reached = await until(1) { (ButtonNote.all[id]?.presses ?? 0) == before + 1 }
                    send(.leftMouseDragged, CGPoint(x: x, y: -400)); send(.leftMouseUp, CGPoint(x: x, y: -400))
                    if !reached { unreached.append(button.frame.midY); if screen.below == 0 { print("      not reached: \(Int(x)), \(Int(button.frame.midY))") } }
                    try? await Task.sleep(for: .milliseconds(30))
                }
            }
            // Three presses for each button.
            expect(unreached.count == screen.below * 3 && Set(unreached).count == screen.below, "\(screen.name): every click reaches its button" + (screen.below > 0 ? ", but \(screen.below) that are further down the list" : ""))
            let named = ButtonNote.all.values.filter { ["Folders", "Biggest files", "menu", "crumb"].contains($0.name) }
            expect(named.allSatisfy { inside.contains($0.frame) }, "\(screen.name): \(named.count) tabs, menus and path parts are inside")
            switch screen.name {
            case "3-map":
                let note = ButtonNote.all.values.filter { $0.name.isEmpty }.map(\.frame.minY).max() ?? 0
                expect(ButtonNote.all.values.filter { $0.name == "row" && $0.frame.maxY < note - 55 }.count >= 3, "three rows stay visible above the note")
                await click("Biggest files"); expect(model.tab == .biggest, "a click changes to the biggest files")
                await click("chip"); expect(model.kinds.count == 1, "a click filters by kind")
                await click("chip"); await click("Folders"); expect(model.tab == .folders && model.kinds.isEmpty, "and back")
            case "4-folder-selected":
                let count = model.selection.count
                await click("check", 0); expect(model.selection.count == count - 1, "a click unticks a row")
                await click("check", 0); expect(model.selection.count == count, "and ticks it again")
            case "8-review-many":
                await click("keep"); expect(model.selection.count == 19, "a click keeps an item")
            default: break
            }
        }
    }

    static func model() -> AppModel {
        Demo.hasFullAccess = false
        let model = AppModel(home: "/Users/demo", isDemo: true)
        model.showsThumbnails = false
        model.usage = Demo.usage; model.purgeable = 14_200_000_000; model.hasFullAccess = false
        return model
    }
    private static func open(_ names: [String], in model: AppModel) {
        for name in names { if let item = model.visibleItems.first(where: { $0.name == name }) { model.open(item.id) } }
    }
    private static func result(_ model: AppModel, failed: Int) -> [AppModel.Finished] {
        model.selectedItems.enumerated().map { index, item in
            AppModel.Finished(item: item, outcome: index < failed ? .failure(.notAllowed) : .success(TrashedItem(originalPath: item.path, trashURL: URL(filePath: "/"), key: item.candidate.key)))
        }
    }

    static let screens: [Screen] = [
        Screen(name: "1-start", buttons: 4) { $0.screen = .start },
        Screen(name: "2-scanning", buttons: 1) { $0.screen = .scanning; $0.scanned(Demo.progress(Demo.result(), share: 0.55)) },
        // Rescan and Open Settings
        Screen(name: "3-map", buttons: 2) { $0.finish(Demo.result()) },
        // Back, Rescan, Clear and Review
        Screen(name: "4-folder-selected", buttons: 4) { model in
            open(["Users", "demo", "Movies"], in: model)
            for item in model.visibleItems.filter(\.isSelectable).prefix(3) { model.toggle(item.id) }
        },
        Screen(name: "5-deep-folder", buttons: 4) { open(["Coast Trip"], in: $0) },
        Screen(name: "6-biggest-selected", buttons: 3) { $0.choose(.biggest); $0.age = .halfYear },
        Screen(name: "7-review", buttons: 2) { $0.openReview() },
        Screen(name: "8-review-many", buttons: 2) { model in
            model.closeReview(); model.age = .any; model.clearSelection()
            for item in model.visibleItems.filter(\.isSelectable).prefix(20) { model.toggle(item.id) }
            model.openReview()
            model.pretend(comesBack: model.selectedSize / 2)
        },
        Screen(name: "9-done", buttons: 3) { $0.showDone(result($0, failed: 0)) },
        // Done, Put back, Open Trash, and Show in Finder for each of five
        Screen(name: "9-done-partly", buttons: 8, below: 2) { $0.showDone(result($0, failed: 12)) },
    ]
}
#endif
