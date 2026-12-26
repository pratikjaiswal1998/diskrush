#if DEBUG
import AppKit
import SwiftUI

/// `<app> --uninstall-test NAME [FOLDER]` uninstalls a real app the way the Apps section does, and puts it back. Only on a test
/// machine. Passes when the result is consistent: all of it moved and came back, or macOS refused and nothing moved.
/// With a folder, it saves pictures of the section there.
@MainActor
enum UninstallTest {
    private static var failures = 0
    private static func expect(_ passed: Bool, _ what: String) {
        print(passed ? "ok    \(what)" : "FAIL  \(what)")
        if !passed { failures += 1 }
    }
    private static func finish() -> Never {
        print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    static func runIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        guard let at = arguments.firstIndex(of: "--uninstall-test") else { return false }
        setvbuf(stdout, nil, _IOLBF, 0)
        guard PersonTest.isTestMachine else { print("FAIL  this moves real apps, so it only runs on a test machine"); exit(1) }
        guard at + 1 < arguments.count else { print("FAIL  needs the name of an app"); exit(1) }
        let name = arguments[at + 1], pictures = at + 2 < arguments.count ? URL(filePath: arguments[at + 2]) : nil
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await run(name, pictures)
            finish()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(150))
            expect(false, "it ends within 150 seconds")
            finish()
        }
        NSApplication.shared.run()
        return true
    }

    private static func run(_ name: String, _ pictures: URL?) async {
        let model = AppModel(), apps = model.apps, home = NSHomeDirectory()
        let host = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: WindowSize.usual), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = host
        Backdrop.window = window
        func save(_ what: String) async {
            guard let pictures else { return }
            host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .seconds(1)); host.layoutSubtreeIfNeeded()
            try? FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
            let file = "uninstall-\(name.replacingOccurrences(of: " ", with: "-"))-\(what).png"
            try? Backdrop.picture(scale: 1)?.representation(using: .png, properties: [:])?.write(to: pictures.appending(path: file))
        }

        print("fullDiskAccess: \(FullDiskAccess.isGranted)")
        for folder in ["Library/Safari", "Library/Messages", "Library/Mail", ".Trash"] {
            print("~/\(folder): \(AppCatalog.refusal(home + "/" + folder).map { String(cString: strerror($0)) } ?? "opens")")
        }
        model.hasFullAccess = FullDiskAccess.isGranted
        model.openApps()
        expect(await SmallWindow.until(60) { !apps.isLoading }, "the list of apps comes")
        for app in apps.installed { print("app   \(app.name) | \(app.bundleID ?? "no identifier") | needsAdministrator \(app.needsAdministrator)") }
        guard let app = apps.installed.first(where: { $0.name == name }) else {
            let isThere = FileManager.default.fileExists(atPath: "/Applications/\(name).app")
            expect(!isThere, isThere ? "\(name) is in the list" : "\(name) isn't on this Mac, so there is nothing to try")
            return
        }

        apps.choose(app)
        expect(await SmallWindow.until(60) { apps.phase == .ready && apps.appSize != nil }, "its files and its size are found")
        guard apps.phase == .ready, apps.chosen?.id == app.id else { return }
        print("chosen \(app.name), \(apps.appSize?.bytes ?? "no size"), open \(apps.isOpen), needsFullDiskAccess \(apps.needsFullDiskAccess), isPartlyClosed \(apps.isPartlyClosed)")
        let files = apps.files
        for file in files {
            print("file  [\(file.ticked ? "x" : file.needsAdministrator ? "-" : " ")] \(file.path) | \(file.size?.bytes ?? "no size") | \(file.note)")
        }
        await save("1-chosen")
        let key = TrashService.identity(app.path), ticked = files.filter(\.ticked), unticked = files.filter { !$0.ticked }
        func isThere(_ path: String) -> Bool { TrashService.identity(path) != nil }
        /// Nothing at all moved. A running app may still write its files anew, so those only have to be there.
        func nothingMoved() {
            expect(apps.done == nil, "nothing is said to be in the Trash")
            expect(TrashService.identity(app.path) == key, "the app is where it was")
            for file in files { expect(isThere(file.path), "still there: \(file.path)") }
        }

        let start = Date.now
        apps.uninstall()
        if app.needsAdministrator {
            print("RESULT left to an administrator")
            expect(apps.usesFinder && apps.phase == .ready, "the section offers Finder and doesn't start")
            nothingMoved()
            return
        }
        if apps.phase == .quitting { await save("2-quitting") }
        expect(await SmallWindow.until(60) { !apps.isBusy }, "the move ends")
        print("it took \(Int(Date.now.timeIntervalSince(start).rounded())) seconds")
        await save("2-after")
        guard let done = apps.done else {
            print("RESULT not moved: refused \(apps.refused), gone \(apps.isGone), problem \(apps.problem ?? "none")")
            expect(apps.refused, "macOS refused it, and the section says so")
            nothingMoved()
            return
        }

        print("RESULT moved: \(done.trashed.count) items, \(done.size.bytes), background items \(done.hadBackgroundItems)")
        for one in done.trashed { print("moved \(one.originalPath)") }
        for one in done.leftovers { print("left  \(one.path) | \(one.reason)") }
        expect(done.appMoved, "the app itself moved")
        let left = Set(done.leftovers.map(\.path))
        for path in [app.path] + ticked.map(\.path) { expect(!isThere(path) || left.contains(path), "gone from its place, or named as left: \(path)") }
        for file in unticked { expect(isThere(file.path), "not ticked, so still there: \(file.path)") }
        expect(done.leftovers.allSatisfy { !$0.reason.isEmpty }, "everything left has a reason")
        expect(!apps.installed.contains { $0.path == app.path }, "the app isn't in the list any more")

        apps.putBack()
        expect(await SmallWindow.until(60) { !apps.isBusy && apps.phase != .looking }, "putting back ends")
        expect(apps.problem == nil, "nothing stayed in the Trash" + (apps.problem.map { ": " + $0 } ?? ""))
        for one in done.trashed { expect(TrashService.identity(one.originalPath) == one.key, "the same one is back: \(one.originalPath)") }
        expect(apps.installed.contains { $0.path == app.path }, "the app is in the list again")
        await save("3-back")
    }
}
#endif
