import AppKit
import Foundation

/// Something that stayed where it was, and why.
struct Leftover: Sendable, Equatable, Identifiable {
    let path: String
    let reason: String
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

struct UninstallResult: Sendable {
    /// Nil when only related files were moved, because the app had gone already.
    var app: TrashOutcome?
    var files: [TrashOutcome] = []

    private var all: [TrashOutcome] { (app.map { [$0] } ?? []) + files }
    var trashed: [TrashedItem] { all.compactMap { try? $0.result.get() } }
    /// The paths as they were given. A TrashedItem has the real one, which differs when a link leads to the home folder.
    var movedPaths: Set<String> { Set(all.filter { if case .success = $0.result { true } else { false } }.map(\.path)) }
    /// A related file that was gone already didn't stay.
    var leftovers: [Leftover] {
        Uninstaller.leftovers((app.map { [$0] } ?? []) + files.filter { if case .failure(.missing) = $0.result { false } else { true } })
    }
    var appFailure: TrashFailure? {
        guard case .failure(let failure)? = app?.result else { return nil }
        return failure
    }
    var appMoved: Bool { if case .success? = app?.result { true } else { false } }
}

/// Moves an app and its related files to the Trash, only through TrashService, and puts them back.
struct Uninstaller: Sendable {
    let trash: TrashService

    /// The app first and alone; the files only once it is in the Trash. Blocks, so call it off the main thread.
    func uninstall(_ app: InstalledApp, files: [RelatedFile]) -> UninstallResult {
        let moved = trash.moveToTrash([app.candidate]).first ?? TrashOutcome(path: app.path, result: .failure(.missing))
        guard case .success = moved.result else { return UninstallResult(app: moved) }
        return UninstallResult(app: moved, files: moveFiles(files).files)
    }

    /// For when the app went to the Trash some other way, for example in Finder with an administrator.
    func moveFiles(_ files: [RelatedFile]) -> UninstallResult {
        UninstallResult(files: trash.moveToTrash(files.filter { !$0.needsAdministrator }.map { $0.asItIsNow() }))
    }

    /// What couldn't be put back, and why. Blocks.
    func putBack(_ items: [TrashedItem]) -> [Leftover] { Self.leftovers(trash.putBack(items)) }

    static func leftovers(_ outcomes: [TrashOutcome]) -> [Leftover] {
        outcomes.compactMap { outcome in
            guard case .failure(let failure) = outcome.result else { return nil }
            return Leftover(path: outcome.path, reason: failure.explanation)
        }
    }
}

/// Open copies of an app, from that bundle only. Asks them to quit and never forces it.
@MainActor enum RunningApps {
    static func instances(of app: InstalledApp) -> [NSRunningApplication] {
        let here = ProtectionRules.components(app.path)
        let all = app.bundleID.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } ?? NSWorkspace.shared.runningApplications
        return all.filter { running in
            !running.isTerminated && running.bundleURL.map { ProtectionRules.components($0.path(percentEncoded: false)) == here } ?? false
        }
    }

    /// Apps inside the bundle, for example one in the menu bar that opens at login. They would go on running from the Trash.
    static func helpers(of app: InstalledApp) -> [NSRunningApplication] {
        let here = ProtectionRules.components(app.path)
        return NSWorkspace.shared.runningApplications.filter { running in
            guard !running.isTerminated, let url = running.bundleURL else { return false }
            let parts = ProtectionRules.components(url.path(percentEncoded: false))
            return parts.count > here.count && parts.starts(with: here)
        }
    }

    static func isOpen(_ app: InstalledApp) -> Bool { !instances(of: app).isEmpty }

    /// True once every instance has quit, false if any is still open after `seconds`. That is time to answer when it asks about
    /// unsaved work, and for one that first finishes its own update. Its helpers are asked after that, and get a moment: some
    /// have no way to answer.
    static func quit(_ app: InstalledApp, waiting seconds: Double = 30) async -> Bool {
        guard await end({ instances(of: app) }, seconds) else { return false }
        _ = await end({ helpers(of: app) }, 2)
        return true
    }
    private static func end(_ running: () -> [NSRunningApplication], _ seconds: Double) async -> Bool {
        let open = running()
        guard !open.isEmpty else { return true }
        for one in open { _ = one.terminate() }
        let deadline = Date.now.addingTimeInterval(seconds)
        while Date.now < deadline {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return false }
            if running().isEmpty { return true }
        }
        return running().isEmpty
    }

    static func stillOpen(_ app: InstalledApp) -> String {
        "\(app.name) is still open. Save your work there and quit it, then try again."
    }
}
