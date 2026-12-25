#if DEBUG
import AppKit
import SwiftUI

/// `<app> --flow-test FOLDER` drives the real interface over a folder of dummy files made by the caller:
/// clicks, zooms, interruptions, selecting, moving to the Trash and putting back. Prints ok or FAIL lines.
/// Refuses any folder that isn't inside the temp directory.
@MainActor
enum FlowTest {
    private static var failures = 0
    private static func expect(_ passed: Bool, _ what: String) {
        print(passed ? "ok    \(what)" : "FAIL  \(what)")
        if !passed { failures += 1 }
    }

    static func runIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        guard let at = arguments.firstIndex(of: "--flow-test"), at + 1 < arguments.count else { return false }
        guard let folder = ProtectionRules.realPath(arguments[at + 1]), folder.hasPrefix("/private/tmp/") || folder.hasPrefix("/private/var/folders/"), folder.contains("flow-test") else {
            print("FAIL  needs a flow-test folder in the temp directory")
            return true
        }
        setvbuf(stdout, nil, _IOLBF, 0) // so that a run that gets stuck shows how far it came
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await run(folder)
            print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        return true
    }

    private static func until(_ seconds: Double = 5, _ done: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end { if done() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return done()
    }

    private static func run(_ folder: String) async {
        let model = AppModel()
        let host = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1360, height: 860), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = host
        Backdrop.window = window
        func find(_ view: NSView) -> StageNSView? { view as? StageNSView ?? view.subviews.lazy.compactMap(find).first }
        func stage() -> StageNSView? { host.layoutSubtreeIfNeeded(); return find(host) }
        func named(_ name: String) -> StageItem? { model.visibleItems.first { $0.name == name } }
        func click(_ name: String, badge: Bool = false, count: Int = 1) {
            guard let stage = stage(), let item = named(name), let c = stage.circle(of: item.id) else { expect(false, "can't click \(name)"); return }
            let shift = badge ? c.r * 0.7071 : 0
            clickAt(CGPoint(x: c.x + shift, y: c.y - shift), count: count)
        }
        func clickAt(_ p: CGPoint, count: Int = 1) {
            guard let stage = stage() else { return }
            let inWindow = stage.convert(CGPoint(x: p.x, y: stage.bounds.height - p.y), to: nil)
            for type in [NSEvent.EventType.mouseMoved, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 0) else { continue }
                if type == .mouseMoved { stage.mouseMoved(with: event) } else { stage.mouseUp(with: event) }
            }
        }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code).map(model.handle) ?? false
        }
        func settled() async -> Bool { await until { stage().map { $0.isSettled && $0.shownIDs == model.stage.items.map(\.id) } ?? false } }
        func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder + "/" + name) }

        model.scan(folder)
        expect(await until { model.screen == .map }, "scan ends on the map")
        expect(await settled() && stage()?.isInPlace == true, "orbs are in place")
        let total = model.levelSize

        click("films"); expect(model.level?.node.name == "films", "clicking a folder enters it")
        expect(await settled() && stage()?.isInPlace == true, "zoom in ends in place")
        expect(key(53) && model.level?.node.parent == nil, "Esc goes up")
        expect(await settled() && stage()?.isInPlace == true, "zoom out ends in place")
        model.goBack(); model.goForward(); model.goBack(); model.goUp(); model.goBack()
        try? await Task.sleep(for: .milliseconds(150))
        model.goUp()
        expect(await settled() && stage()?.isInPlace == true, "interrupted zooms end in place")
        while model.canGoUp { model.goUp() }
        _ = await settled()
        click("films", count: 2); expect(model.level?.node.parent == nil, "the second click of a double-click is ignored")
        // Real clicks go through the layers above the stage first.
        if let stage = stage(), let c = named("films").flatMap({ stage.circle(of: $0.id) }) {
            func reached(_ x: Double, _ y: Double) -> NSView? { host.hitTest(host.convert(CGPoint(x: x, y: stage.bounds.height - y), from: stage)) }
            expect(reached(c.x, c.y) === stage && reached(366, 780) === stage, "clicks on the map reach it")
            expect(reached(100, 300) !== stage && reached(385, 32) !== stage, "clicks on the panel and buttons don't")
        }
        click("films"); _ = await settled()
        clickAt(CGPoint(x: 366, y: 780), count: 2); expect(model.level?.node.parent == nil, "double-click on empty space goes up")
        _ = await settled()

        click("films", badge: true); expect(model.selection.count == 1 && model.level?.node.parent == nil, "the badge selects a folder without opening it")
        click("films"); _ = await settled()
        expect(model.visibleItems.allSatisfy(model.isSelected), "contents of a selected folder count as selected")
        click("a.mov"); expect(model.selection.count == 1, "they can't be selected twice")
        expect(key(53), "back up"); _ = await settled()
        model.clearSelection()
        click("big.zip"); expect(model.selection.count == 1, "clicking a file selects it")
        click("big.zip"); expect(model.selection.isEmpty, "clicking it again deselects it")
        model.hover(nil, from: .stage)
        expect(key(125) && model.hovered == model.visibleItems.first?.id && key(125) && model.hovered == model.visibleItems[1].id && key(126), "arrows move through the list")
        expect(key(0, .command) && model.selection.count == model.visibleItems.filter(\.isSelectable).count, "Cmd-A selects everything allowed")
        model.clearSelection()

        click("big.zip"); click("films", badge: true)
        model.toggle(model.visibleItems.first { $0.name == "note.txt" }?.id ?? model.visibleItems[0].id)
        let chosen = model.selectedSize, count = model.selection.count
        expect(count == 3, "three items chosen, one of them small")
        expect(key(51, .command) && model.backdrop != nil, "Cmd-Delete opens the review")
        expect(await until { model.comesBack != nil } && model.comesBack == chosen, "all of it would come back (\(model.comesBack ?? -1) of \(chosen))")
        // Swapped behind the app's back: this one must stay.
        expect(rename(folder + "/note.txt", folder + "/note.old") == 0 && FileManager.default.createFile(atPath: folder + "/note.txt", contents: Data("new".utf8)), "swap a file")
        model.moveToTrash()
        expect(model.levelSize < total, "the map updates at once")
        var finished: [AppModel.Finished] = []
        expect(await until { if case .done(let all) = model.review { finished = all; return true }; return false }, "moving ends")
        expect(finished.filter { $0.trashed != nil }.count == 2 && finished.first { $0.item.name == "note.txt" }?.failure == .changed, "two moved, the swapped one refused")
        expect(!exists("films") && !exists("big.zip") && exists("note.txt"), "the files say the same")
        expect(named("note.txt") != nil && named("films") == nil, "so does the map")
        model.putBack(finished); model.putBack(finished)
        expect(model.review?.isBusy == true && key(53) && model.review != nil, "put back can't be started twice or closed half-way")
        expect(await until { model.review == nil }, "put back ends")
        expect(exists("films/a.mov") && exists("big.zip") && model.message == nil, "the files are back")
        _ = await settled()
        expect(await settled() && stage()?.isInPlace == true && named("films") != nil && model.levelSize == total + 4096, "the map is whole again, plus the 4 KB file swapped in")

        expect(FileManager.default.createFile(atPath: folder + "/films/new.mov", contents: Data(repeating: 1, count: 3 << 20)), "add a file")
        model.rescan()
        expect(await until { !model.isRescanning } && model.levelSize > total, "rescan finds it")
        // A selection that contains a rescanned folder has to follow it.
        click("films", badge: true)
        let before = model.selectedSize
        expect(FileManager.default.createFile(atPath: folder + "/films/more.mov", contents: Data(repeating: 1, count: 5 << 20)), "add another file")
        model.rescan(model.selectedItems.first.flatMap { if case .node(let node) = $0.source { node } else { nil } })
        model.openReview(); expect(model.review == nil, "no review during a rescan")
        expect(await until { !model.isRescanning } && model.selectedSize == before + (5 << 20) && model.selection.count == 1, "the selection has the new size")
        model.clearSelection()
        // Starting another scan and giving up leaves this map and its Rescan alone.
        model.scan(folder + "/docs"); model.cancelScan(); model.rescanEverything()
        expect(await until { model.screen == .map } && named("films") != nil, "rescan after a cancelled scan is about this map")
        _ = await settled()

        model.choose(.biggest); model.minimumSize = 1_000_000
        expect(await settled() && stage()?.isInPlace == true, "biggest files are in place")
        click("a.mov"); expect(model.selection.count == 1, "clicking one of the biggest files selects it")
        click("a.mov"); expect(model.selection.isEmpty, "and deselects it")
        model.hover(model.biggest.first?.id, from: .list)
        expect(key(36) && model.selection.count == 1 && model.tab == .biggest, "Return selects it too")
        model.hover(nil, from: .list); expect(!key(49) && !key(36), "Space and Return without an item are left to the buttons")
        expect(!key(0, [.command, .shift]), "other shortcuts are left alone")
        let elements = stage()?.accessibilityChildren() as? [NSAccessibilityElement] ?? [], again = stage()?.accessibilityChildren() as? [NSAccessibilityElement] ?? []
        expect(!elements.isEmpty && zip(elements, again).allSatisfy { $0 === $1 }, "VoiceOver keeps its place")
        model.clearSelection()
        model.kinds = [.video]; expect(await settled() && stage()?.isInPlace == true && model.biggest.allSatisfy { $0.kind == .video }, "filters glide into place")
        model.search = "zzz"; expect(await settled() && model.biggest.isEmpty, "no match is an empty stage")
        model.search = ""; model.kinds = []; model.choose(.folders)
        window.setContentSize(CGSize(width: 1080, height: 700))
        expect(await settled() && stage()?.isInPlace == true, "a smaller window lays out again")
        window.setContentSize(WindowSize.smallest)
        expect(await settled() && stage()?.isInPlace == true, "and so does the smallest one")
    }
}
#endif
