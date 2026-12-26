#if DEBUG
import AppKit
import SwiftUI

/// Every screen, with demo data. The self-test clicks through them in a usual and in the smallest window, and `--shots FOLDER --small` pictures them.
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

    /// `<app> --button-test` opens the app's real window with demo data and presses every button. Prints ok or FAIL lines.
    static var isAsked: Bool { CommandLine.arguments.contains("--button-test") }
    private static var failures = 0
    static func expect(_ passed: Bool, _ what: String) {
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
    static func until(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end { if done() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
        return done()
    }

    /// In a usual and in the smallest window, on every screen, each button is fully inside, and a press at its middle and near both ends reaches it.
    /// The presses end outside the button, so that nothing happens: some would start a scan or open System Settings.
    private static func test(_ model: AppModel) async {
        guard let window = Backdrop.window, let host = window.contentView else { expect(false, "there is a window"); return }
        // On a test machine in the middle of things, like a person's. Elsewhere far outside every screen, out of the way;
        // macOS 15 then gives no presses to what is under the title bar.
        let isTestMachine = PersonTest.isTestMachine
        if isTestMachine { NSApplication.shared.setActivationPolicy(.regular); NSApplication.shared.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
        for size in [WindowSize.usual, WindowSize.smallest] {
            var frame = CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size)
            if isTestMachine, let free = NSScreen.screens.first?.visibleFrame { frame = WindowSize.fitted(CGRect(x: free.minX, y: free.maxY - size.height, width: size.width, height: size.height), in: free) }
            window.setFrame(frame, display: true)
            print("== \(Int(window.frame.width)) by \(Int(window.frame.height))")
            if size == WindowSize.smallest { expect(window.minSize == size && window.frame.size == size, "the window can be made as small as \(window.minSize)") }
            model.closeReview(); model.clearSelection()
            await test(model, window, host)
            await PersonTest.run(model, window)
        }
    }
    private static func test(_ model: AppModel, _ window: NSWindow, _ host: NSView) async {
        let inside = CGRect(origin: .zero, size: window.frame.size), isSmallest = inside.size == WindowSize.smallest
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
            // The app never adds items to an open review: the card would still be growing under the first press.
            if screen.name == "8-review-many" { model.closeReview(); try? await Task.sleep(for: .seconds(0.8)) }
            screen.show(model)
            host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .seconds(0.8)); host.layoutSubtreeIfNeeded()
            func usableNow() -> [UUID: ButtonNote.Entry] { ButtonNote.all.filter { $0.value.name.isEmpty && $0.value.isEnabled } }
            // The screen before may take a moment longer to go on a slow Mac.
            let started = ContinuousClock.now
            _ = await until(6) { usableNow().count == screen.buttons }
            if ContinuousClock.now - started > .milliseconds(100) { print("      \(screen.name) was complete \(ContinuousClock.now - started) later than usual") }
            let usable = usableNow()
            expect(host.bounds.size == inside.size && usable.count == screen.buttons, "\(screen.name): \(usable.count) of \(screen.buttons) buttons")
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
            expect(isSmallest ? unreached.count == screen.below * 3 && Set(unreached).count == screen.below : unreached.count <= screen.below * 3, "\(screen.name): every click reaches its button" + (unreached.isEmpty ? "" : ", but \(Set(unreached).count) that are further down the list"))
            let named = ButtonNote.all.values.filter { ["Folders", "Biggest files", "menu", "crumb", "chip"].contains($0.name) }
            expect(named.allSatisfy { inside.contains($0.frame) }, "\(screen.name): \(named.count) tabs, menus, chips and path parts are inside")
            switch screen.name {
            case "6-biggest-selected":
                let chips = ButtonNote.all.values.filter { $0.name == "chip" }.map(\.frame), kinds = Set(FileKind.allCases.map(\.legendKind)).count
                expect(model.chipTotals.count == kinds && chips.count == kinds && chips.allSatisfy { $0.maxX <= inside.maxX - 21.5 && $0.minX >= 280 }, "\(screen.name): \(chips.count) of \(kinds) kinds have a chip in full view")
            case "3-map", "3-map-asked":
                let note = ButtonNote.all.values.first { $0.name == "note" }?.frame.minY ?? 0
                expect(ButtonNote.all.values.filter { $0.name == "row" && $0.frame.maxY <= note }.count >= 3, "\(screen.name): three rows stay visible above the note")
                guard screen.name == "3-map" else { break }
                await click("Biggest files"); expect(model.tab == .biggest, "a click changes to the biggest files")
                await click("chip"); expect(model.kinds.count == 1, "a click filters by kind")
                await click("chip"); await click("Folders"); expect(model.tab == .folders && model.kinds.isEmpty, "and back")
            case "4-folder-selected":
                let count = model.selection.count
                await click("check", 0); expect(model.selection.count == count - 1, "a click unticks a row")
                await click("check", 0); expect(model.selection.count == count, "and ticks it again")
                await click("crumb"); expect(model.level?.node.parent == nil, "a click on the path goes to the top")
                await click("Biggest files"); await click("Folders"); expect(model.tab == .folders, "both tabs work with something selected")
                model.goBack(); try? await Task.sleep(for: .seconds(0.6))
            case "6b-app":
                // The first box is the one for all of them. The next is the first file's, which the smallest window shows too.
                let count = model.apps.files.filter(\.ticked).count
                await click("tick", 1); expect(model.apps.files.filter(\.ticked).count == count + 1, "a click ticks a related file")
                await click("tick", 1); expect(model.apps.files.filter(\.ticked).count == count, "and unticks it again")
                await click("tick", 0); expect(model.apps.ticks == .off, "a click on the box above takes every tick away")
                await click("tick", 0); expect(model.apps.files.filter(\.ticked).count == count, "and brings them back")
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
        // The three scans, Uninstall apps and Open Settings
        Screen(name: "1-start", buttons: 5) { $0.askedForAccess = false; $0.screen = .start },
        // After a click on Open Settings, with the longer texts for macOS 27.3
        Screen(name: "1-start-asked", buttons: 5) { $0.addsAppByHand = true; $0.askedForAccess = true },
        Screen(name: "2-scanning", buttons: 1) { $0.askedForAccess = false; $0.screen = .scanning; $0.scanned(Demo.progress(Demo.result(), share: 0.55)) },
        // Rescan and Open Settings
        Screen(name: "3-map", buttons: 2) { $0.askedForAccess = false; $0.finish(Demo.result()) },
        // Rescan and Relaunch
        Screen(name: "3-map-asked", buttons: 2) { $0.askedForAccess = true },
        // Back, Rescan, Clear and Review
        Screen(name: "4-folder-selected", buttons: 4) { model in
            model.askedForAccess = false
            open(["Users", "demo", "Movies"], in: model)
            for item in model.visibleItems.filter(\.isSelectable).prefix(3) { model.toggle(item.id) }
        },
        Screen(name: "5-deep-folder", buttons: 4) { open(["Coast Trip"], in: $0) },
        Screen(name: "6-biggest-selected", buttons: 3) { $0.choose(.biggest); $0.age = .halfYear },
        // Only tabs, the sort menu and rows until an app is chosen
        Screen(name: "6a-apps", buttons: 0) { $0.openApps() },
        // Uninstall and Open Settings
        Screen(name: "6b-app", buttons: 2) { model in
            if let app = model.apps.shown.first(where: { $0.name == "Sketchpad" }) { model.apps.choose(app) }
        },
        // Uninstall and Relaunch
        Screen(name: "6b-app-asked", buttons: 2) { $0.askedForAccess = true },
        // Done, Put back, Open Trash, and Show in Finder for the helper that needs an administrator
        Screen(name: "6c-app-done", buttons: 4) { $0.askedForAccess = false; $0.apps.pretendDone() },
        Screen(name: "7-review", buttons: 2) { $0.leaveApps(to: .biggest); $0.openReview() },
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
