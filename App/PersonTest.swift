#if DEBUG
import AppKit

/// Part of `--button-test`: uses the app like a person, once with clicks handed to the window inside the app and, on a test
/// machine that allows it, once more with the system's own mouse. Some faults only show with the real one.
/// On any other Mac the mouse is never touched.
@MainActor
enum PersonTest {
    static let isTestMachine = ProcessInfo.processInfo.environment["CI"] != nil

    static func run(_ model: AppModel, _ window: NSWindow) async {
        await use(model, window, real: false)
        // This asks nobody: it only says whether it is allowed already.
        if isTestMachine, CGPreflightPostEventAccess() { await use(model, window, real: true) }
        else { print("left out: real mouse clicks, " + (isTestMachine ? "this machine doesn't allow them" : "only on a test machine")) }
    }

    private static func use(_ model: AppModel, _ window: NSWindow, real: Bool) async {
        let height = window.contentView?.bounds.height ?? 0, home = window.frame, how = real ? "REAL: " : "sent: "
        func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func expect(_ passed: Bool, _ what: String) { SmallWindow.expect(passed, how + what) }
        func until(_ done: () -> Bool) async -> Bool { await SmallWindow.until(3, done) }

        // Points are in the window, from its top left corner.
        func mouse(_ type: CGEventType, _ p: CGPoint, _ count: Int = 1) {
            if real {
                let top = (NSScreen.screens.first?.frame.height ?? 0) - home.maxY
                let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: home.minX + p.x, y: top + p.y), mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
                event?.post(tap: .cghidEventTap)
            } else if let kind: NSEvent.EventType = [.leftMouseDown: .leftMouseDown, .leftMouseDragged: .leftMouseDragged, .leftMouseUp: .leftMouseUp][type],
                      let event = NSEvent.mouseEvent(with: kind, location: CGPoint(x: p.x, y: height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) {
                window.sendEvent(event)
            }
        }
        /// Two moves, like a hand: some views only notice the second.
        func rest(_ p: CGPoint) async { mouse(.mouseMoved, CGPoint(x: p.x - 3, y: p.y)); await pause(60); mouse(.mouseMoved, p); await pause(250) }
        /// Whether a real click there would go to this app, and not to something lying on top, like a message from macOS.
        func isFree(_ p: CGPoint) -> Bool {
            guard real else { return true }
            let number = NSWindow.windowNumber(at: CGPoint(x: home.minX + p.x, y: home.maxY - p.y), belowWindowWithWindowNumber: 0)
            if NSApplication.shared.windows.contains(where: { $0.windowNumber == number }) { return true }
            let found = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(max(0, number))) as? [[String: Any]]
            let owner = found?.first?[kCGWindowOwnerName as String] as? String ?? "nothing, or a window without a name"
            expect(false, "the window is free at \(Int(p.x)), \(Int(p.y)): covered by \(owner)")
            return false
        }
        func click(_ p: CGPoint, times: Int = 1, holding: Int = 70) async {
            await rest(p)
            guard isFree(p) else { return }
            for count in 1...times { mouse(.leftMouseDown, p, count); await pause(holding); mouse(.leftMouseUp, p, count); await pause(50) }
        }
        func places(_ name: String) -> [CGPoint] {
            ButtonNote.all.values.filter { $0.name == name && $0.isEnabled }.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
                .sorted { ($0.y.rounded(), $0.x) < ($1.y.rounded(), $1.x) }
        }
        func click(_ name: String, last: Bool = false, times: Int = 1, holding: Int = 70) async {
            let all = places(name)
            guard let p = last ? all.last : all.first else { expect(false, "there is a \(name)"); return }
            await click(p, times: times, holding: holding)
        }
        func show(_ name: String) async { SmallWindow.screens.first { $0.name == name }?.show(model); await pause(900) }

        print("      \(how)the app is \(NSApplication.shared.isActive ? "in front" : "behind another one")")
        // Each button of the start screen gets the press. It is let go elsewhere, or it would scan or open System Settings.
        model.closeReview(); model.clearSelection(); await show("1-start")
        let start = ButtonNote.all.filter { $0.value.name.isEmpty && $0.value.isEnabled }.sorted { ($0.value.frame.midY.rounded(), $0.value.frame.midX) < ($1.value.frame.midY.rounded(), $1.value.frame.midX) }
        for (index, what) in ["Scan Macintosh HD", "Scan home folder", "Choose a folder", "Uninstall apps", "Open Settings"].enumerated() {
            guard index < start.count else { expect(false, "there is \(what)"); continue }
            let (id, button) = start[index], p = CGPoint(x: button.frame.midX, y: button.frame.midY), away = CGPoint(x: 5, y: height - 5)
            await rest(p)
            guard isFree(p) else { continue }
            mouse(.leftMouseDown, p)
            let arrives = await until { (ButtonNote.all[id]?.presses ?? 0) > button.presses }
            mouse(.leftMouseDragged, away); await pause(60); mouse(.leftMouseUp, away); await pause(150)
            expect(arrives && model.screen == .start, "\(what) gets the press")
        }

        // The map: a bubble, its card, a row and the path.
        await show("3-map")
        guard let stage = stage(in: window.contentView), let folder = model.visibleItems.first(where: { $0.isFolder && !$0.isRest }), let circle = stage.circle(of: folder.id) else { expect(false, "there is a folder on the map"); return }
        func isOpen() -> Bool { model.level?.node === folder.node }
        let bubble = CGPoint(x: circle.x, y: circle.y)
        await rest(bubble)
        if !real { model.hover(folder.id, from: .stage); model.hoverCircle = circle }
        let hasCard = await until { model.hovered == folder.id && !places("card").isEmpty }
        expect(hasCard, "resting on a bubble shows its card")
        await click(bubble); let bubbleOpens = await until(isOpen)
        expect(bubbleOpens, "a click on a bubble opens the folder")
        await pause(900); await click("crumb"); let pathWorks = await until { model.level?.node.parent == nil }
        expect(pathWorks, "a click on the path goes to the top")
        await pause(900)
        guard let row = places("row").first else { expect(false, "there is a row"); return }
        await rest(row)
        if !real { model.hover(folder.id, from: .list); await pause(200) }
        let isHovered = await until { model.hoverSource == .list && model.hovered == model.visibleItems.first?.id }
        expect(isHovered, "the first row notices the mouse")
        for hold in [70, 1000] {
            await click(row, holding: hold); let rowOpens = await until(isOpen)
            expect(rowOpens, "a click on that row opens the folder, pressed for \(hold) ms")
            model.goBack(); await pause(900)
        }

        // A row's checkbox, with the mouse at rest on it. It ticks and opens nothing.
        await show("4-folder-selected")
        let count = model.selection.count, level = model.level?.node
        guard let box = places("check").first else { expect(false, "there is a checkbox"); return }
        for change in ["unticks", "ticks"] {
            await rest(box)
            if !real { model.hover(model.visibleItems.first?.id, from: .list); await pause(200) }
            let wanted = change == "ticks" ? count : count - 1
            await click(box); let changed = await until { model.selection.count == wanted }
            await pause(300)
            expect(changed && model.level?.node === level, "a click on a row's checkbox \(change) it and opens nothing")
        }

        // The top row, also with the chips under it. A double-click there would zoom the window.
        for _ in 1...2 {
            await click("Biggest files", times: 2); let there = await until { model.tab == .biggest }; await pause(600)
            await click("Folders", times: 2); let back = await until { model.tab == .folders }; await pause(600)
            expect(there && back && window.frame == home, "both tabs work, and a double-click on them leaves the window alone")
        }
        await click("Biggest files"); await pause(700); model.kinds = []; await pause(300)
        await click("chip"); let filters = await until { model.kinds.count == 1 }
        expect(filters, "a click on a chip filters")
        await click("chip"); let all = await until { model.kinds.isEmpty }
        expect(all, "and once more shows everything")

        // Review, the x of an item, Cancel, and Review again. Cancel is the lowest button there, below the one that moves.
        for round in 1...2 {
            await click("", last: true); let opens = await until { model.review != nil }; await pause(700)
            expect(opens, round == 1 ? "a click on Review opens it" : "Review opens again")
            guard opens else { break }
            if round == 1 {
                let before = model.selection.count
                await click("keep"); let kept = await until { model.selection.count == before - 1 }; await pause(500)
                expect(kept, "its x keeps an item")
            }
            await click("", last: true); let closes = await until { model.review == nil }; await pause(700)
            expect(closes && !model.selection.isEmpty, "Cancel closes it and keeps the selection")
        }
        model.openReview(); await pause(700)
        await click(CGPoint(x: 40, y: height - 40), holding: 1000); let left = await until { model.review == nil }
        expect(left && !model.selection.isEmpty, "a slow click beside the card closes it and keeps the selection")
        model.closeReview(); model.clearSelection()

        // The Apps section: both kinds of rows, pressed shortly and slowly. The first app isn't the one that was chosen before.
        await click("Apps"); let apps = await until { model.screen == .apps }; await pause(700)
        expect(apps, "a click on Apps opens that section")
        for hold in [70, 1000] {
            model.apps.choose(nil); await pause(500)
            await click("app", holding: hold); let chosen = await until { model.apps.chosen != nil && model.apps.chosen == model.apps.shown.first }
            expect(chosen, "a click on an app chooses it, pressed for \(hold) ms")
        }
        model.apps.choose(model.apps.shown.first { $0.name == "Sketchpad" }); _ = await until { model.apps.phase == .ready }; await pause(700)
        for hold in [70, 1000] {
            let before = model.apps.files.filter(\.ticked).count
            await click("related", holding: hold); let ticks = await until { model.apps.files.filter(\.ticked).count != before }
            expect(ticks, "a click on a related file changes its tick, pressed for \(hold) ms"); await pause(300)
        }
        await click("Folders"); let leaves = await until { model.screen == .map && model.tab == .folders }; await pause(700)
        expect(leaves, "a click on Folders leaves the section")
        // Out of the way of what comes next.
        await rest(CGPoint(x: home.width + 30, y: height - 5))
        if window.frame != home { window.setFrame(home, display: true) }
    }

    private static func stage(in view: NSView?) -> StageNSView? {
        guard let view else { return nil }
        return view as? StageNSView ?? view.subviews.lazy.compactMap { stage(in: $0) }.first
    }
}
#endif
