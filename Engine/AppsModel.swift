import AppKit
import Observation

/// Made-up apps for pictures, tests and trying the section out. Nothing behind them is read or moved.
struct AppsDemo: Sendable {
    var installed: [InstalledApp] = []
    var sizes: [String: Int64] = [:]
    var opened: [String: Date] = [:]
    var related: [String: RelatedReport] = [:]
    /// Apps that pretend to be open.
    var running: Set<String> = []
}

/// The Apps section: the installed apps, the chosen one, its related files and the move to the Trash.
/// AppModel owns it and decides when it opens and closes.
@MainActor @Observable
final class AppsModel {
    enum Sort: CaseIterable {
        case size, name, opened
        var title: String {
            switch self {
            case .size: "Size"
            case .name: "Name"
            case .opened: "Last opened"
            }
        }
    }
    enum Phase { case looking, ready, quitting, moving, done, puttingBack }
    enum Ticks { case off, partly, all }
    struct Done {
        var trashed: [TrashedItem]
        var size: Int64
        /// What stayed where it was, and why.
        var leftovers: [Leftover]
        var appMoved: Bool
        /// Something that macOS runs in the background was moved. What is running already goes on until the person logs out.
        var hadBackgroundItems: Bool
        /// Whether the disk had changed before, so that putting everything back can take the mark away again.
        var wasChanged: Bool
    }
    typealias Lookup = @Sendable (InstalledApp, [InstalledApp]) async -> RelatedReport

    let home: String
    let folders: [String]
    let rules: ProtectionRules
    /// Demo data has no files behind it, so nothing may touch the disk.
    let demo: AppsDemo?
    /// Finds an app's related files. Tests put in their own.
    @ObservationIgnored var lookup: Lookup

    private(set) var installed: [InstalledApp] = []
    private(set) var isLoading = false
    private(set) var isCounting = false
    private(set) var sizes: [String: Int64] = [:]
    private(set) var opened: [String: Date] = [:]
    var search = ""
    var sort = Sort.size { didSet { settleOrder() } }
    /// Where each app is in the list. Changed only at calm moments, so that rows don't move under the pointer.
    private var rank: [String: Int] = [:]
    private(set) var orderStamp = 0
    @ObservationIgnored var pointerInList = false { didSet { if oldValue, !pointerInList, needsSettle { settleOrder() } } }

    private(set) var chosen: InstalledApp?
    private(set) var phase = Phase.ready
    private(set) var files: [RelatedFile] = []
    private(set) var needsFullDiskAccess = false
    private(set) var isPartlyClosed = false
    /// Open right now, so the button asks it to quit first.
    private(set) var isOpen = false
    /// Gone from its place since it was found, for example to the Trash in Finder.
    private(set) var isGone = false
    /// macOS said no although the app belongs to this person: App Management is probably off.
    private(set) var refused = false
    private(set) var problem: String?
    private(set) var done: Done?
    /// Something went to the Trash, so a map scanned before is out of date.
    var changedDisk = false

    @ObservationIgnored private var listTicket = 0
    @ObservationIgnored private var ticket = 0
    @ObservationIgnored private var stop = Guarded<Bool>(false)
    @ObservationIgnored private var lookTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var needsSettle = false
    @ObservationIgnored private var suggested: Set<String> = []
    @ObservationIgnored private var saved: Set<String>?
    @ObservationIgnored private var reports: [String: RelatedReport] = [:]

    init(home: String, folders: [String], rules: ProtectionRules, demo: AppsDemo? = nil) {
        self.home = home
        self.folders = folders
        self.rules = rules
        self.demo = demo
        if let demo {
            lookup = { app, _ in demo.related[app.path] ?? RelatedReport() }
        } else {
            lookup = { app, apps in
                await Waiting.elsewhere {
                    RelatedFinder.standard(home: home, rules: rules).find(for: app, among: apps, otherCopy: AppCatalog.hasOtherCopy(app, among: apps))
                }
            }
        }
    }

    private var catalog: AppCatalog { AppCatalog(folders: folders, rules: rules) }

    // MARK: What the screen shows

    /// Files are on the move or an app is asked to quit: nothing else may start.
    var isBusy: Bool { phase == .quitting || phase == .moving || phase == .puttingBack }

    var shown: [InstalledApp] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let matching = query.isEmpty ? installed : installed.filter { app in
            app.name.localizedStandardContains(query) || (app.displayName ?? "").localizedStandardContains(query)
        }
        return matching.sorted { (rank[$0.path] ?? .max) < (rank[$1.path] ?? .max) }
    }
    var knownTotal: Int64 { installed.reduce(Int64(0)) { $0 + (sizes[$1.path] ?? 0) } }
    var appSize: Int64? { chosen.flatMap { sizes[$0.path] } }
    var tickedSize: Int64 { files.reduce(Int64(0)) { $1.ticked ? $0 + ($1.size ?? 0) : $0 } }
    var total: Int64 { (isGone ? 0 : appSize ?? 0) + tickedSize }
    var ticks: Ticks {
        let tickable = files.filter { !$0.needsAdministrator }
        let on = tickable.filter(\.ticked).count
        return on == 0 ? .off : on == tickable.count ? .all : .partly
    }
    var usesFinder: Bool { chosen?.needsAdministrator ?? false }
    func detail(_ app: InstalledApp) -> String {
        if let date = opened[app.path] { return "opened " + date.formatted(.relative(presentation: .named, unitsStyle: .wide)) }
        return app.version.map { "Version \($0)" } ?? ""
    }

    // MARK: Opening and closing

    func open() {
        select(nil)
        search = ""
        if let demo {
            installed = demo.installed; sizes = demo.sizes; opened = demo.opened
            settleOrder()
            return
        }
        // Opened again without being closed, the counting from before would go on, and its end be missed.
        stop.withLock { $0 = true }
        stop = Guarded(false)
        isCounting = false
        listTicket += 1
        let ticket = listTicket, catalog = catalog
        // A second visit shows the list from before at once, and swaps in the fresh one when it comes.
        isLoading = installed.isEmpty
        Task {
            let listed = await Waiting.elsewhere { catalog.apps() }
            guard ticket == listTicket else { return }
            let before = Dictionary(installed.map { ($0.path, $0.key) }, uniquingKeysWith: { a, _ in a })
            let now = Dictionary(listed.map { ($0.path, $0.key) }, uniquingKeysWith: { a, _ in a })
            // A size stays only while it is the same bundle.
            sizes = sizes.filter { path, _ in before[path] != nil && before[path] == now[path] }
            installed = listed
            isLoading = false
            settleOrder()
            loadDates()
            countSizes()
        }
    }

    /// Stops counting. The caller makes sure nothing is moving.
    func close() {
        stop.withLock { $0 = true }
        listTicket += 1
        isCounting = false
        settleTask?.cancel(); settleTask = nil
        reports = [:]
        select(nil)
        pointerInList = false
    }

    private func loadDates() {
        let paths = installed.map(\.path), ticket = listTicket
        Task {
            let dates = await Waiting.elsewhere { () -> [String: Date] in
                var dates: [String: Date] = [:]
                for path in paths { dates[path] = LastOpened.date(path: path) }
                return dates
            }
            guard ticket == listTicket else { return }
            opened = dates
            if sort == .opened { orderChanged() }
        }
    }

    private func countSizes() {
        let paths = installed.map(\.path).filter { sizes[$0] == nil }, stop = stop, ticket = listTicket
        guard !paths.isEmpty else { return }
        isCounting = true
        DispatchQueue.global(qos: .utility).async {
            // Side by side, so that one big app doesn't hold up the rest.
            DispatchQueue.concurrentPerform(iterations: paths.count) { i in
                guard !stop.value, let size = AppCatalog.size(of: paths[i], stop: { stop.value }) else { return }
                Task { @MainActor in self.counted(paths[i], size, ticket) }
            }
            Task { @MainActor in if ticket == self.listTicket { self.isCounting = false } }
        }
    }
    private func counted(_ path: String, _ size: Int64, _ ticket: Int) {
        guard ticket == listTicket else { return }
        sizes[path] = size
        if sort == .size { orderChanged() }
    }

    /// The chosen app's size comes first, so that the button can say it.
    private func countFirst(_ app: InstalledApp) {
        guard demo == nil, sizes[app.path] == nil else { return }
        let path = app.path, stop = stop, ticket = listTicket
        Task {
            let size = await Waiting.elsewhere { AppCatalog.size(of: path, stop: { stop.value }) }
            if let size, ticket == listTicket, sizes[path] == nil { sizes[path] = size }
        }
    }

    /// New sizes or dates move rows only now and then, and never while the pointer is over the list.
    private func orderChanged() {
        needsSettle = true
        guard settleTask == nil else { return }
        settleTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            settleTask = nil
            if needsSettle, !pointerInList { settleOrder() }
        }
    }
    private func settleOrder() {
        needsSettle = false
        func key(_ app: InstalledApp) -> Double {
            switch sort {
            case .size: return Double(sizes[app.path] ?? -1)
            case .name: return 0
            // Least recently opened first: those are the ones a person may not need.
            case .opened: return opened[app.path].map { -$0.timeIntervalSinceReferenceDate } ?? -.infinity
            }
        }
        let keys = installed.map(key)
        let order = installed.indices.sorted { keys[$0] != keys[$1] ? keys[$0] > keys[$1] : $0 < $1 }
        var rank: [String: Int] = [:]
        for (place, index) in order.enumerated() { rank[installed[index].path] = place }
        self.rank = rank
        orderStamp += 1
    }

    // MARK: Choosing

    func choose(_ app: InstalledApp?) {
        guard !isBusy, app?.id != chosen?.id || phase == .done else { return }
        select(app)
    }

    func moveChoice(_ step: Int) {
        let list = shown
        guard !list.isEmpty, !isBusy else { return }
        let now = list.firstIndex { $0.id == chosen?.id }
        choose(list[min(max((now ?? (step > 0 ? -1 : list.count)) + step, 0), list.count - 1)])
    }

    private func select(_ app: InstalledApp?) {
        ticket += 1
        lookTask?.cancel()
        chosen = app; files = []; suggested = []; saved = nil
        needsFullDiskAccess = false; isPartlyClosed = false; isGone = false; refused = false; problem = nil; done = nil
        phase = app == nil ? .ready : .looking
        guard let app else { return }
        isOpen = demo.map { $0.running.contains(app.path) } ?? RunningApps.isOpen(app)
        if demo == nil { checkPlace(app) }
        countFirst(app)
        if let known = reports[app.path] { show(known); phase = .ready; return }
        let ticket = ticket, apps = installed, lookup = lookup, live = demo == nil
        lookTask = Task {
            // Arrow keys go through many apps quickly: only the one that stays chosen is looked into.
            if live { try? await Task.sleep(for: .milliseconds(80)); guard !Task.isCancelled else { return } }
            let report = await lookup(app, apps)
            // A late answer for an app chosen earlier.
            guard ticket == self.ticket else { return }
            reports[app.path] = report
            show(report)
            phase = .ready
        }
    }
    private func show(_ report: RelatedReport) {
        files = report.files
        suggested = Set(report.files.filter(\.ticked).map(\.id))
        needsFullDiskAccess = report.needsFullDiskAccess
        isPartlyClosed = report.isPartlyClosed
    }

    func toggle(_ file: RelatedFile) {
        guard phase == .ready, let index = files.firstIndex(where: { $0.id == file.id }), !files[index].needsAdministrator else { return }
        files[index].ticked.toggle()
        saved = nil
    }
    /// Off takes every tick away, so it is one click to remove only the app. On brings back the ticks from before.
    func toggleAll() {
        guard phase == .ready else { return }
        let on = Set(files.filter(\.ticked).map(\.id))
        if on.isEmpty {
            let back = saved ?? suggested
            setTicks(back.isEmpty ? Set(files.filter { !$0.needsAdministrator }.map(\.id)) : back)
        } else {
            saved = on
            setTicks([])
        }
    }
    private func setTicks(_ ids: Set<String>) {
        for index in files.indices { files[index].ticked = ids.contains(files[index].id) && !files[index].needsAdministrator }
    }

    func appBecameActive() {
        guard demo == nil, let app = chosen, phase == .ready || phase == .looking else { return }
        isOpen = RunningApps.isOpen(app)
        checkPlace(app)
    }

    private enum Place { case here(InstalledApp), elsewhere, gone }
    /// Blocks. An update replaces the bundle, which isn't gone then. And one that was only moved still needs its files.
    private nonisolated static func place(of app: InstalledApp, among others: [InstalledApp], _ catalog: AppCatalog) -> Place {
        if TrashService.identity(app.path) != nil { return .here(catalog.asItIsNow(app)) }
        return AppCatalog.hasOtherCopy(app, among: others) ? .elsewhere : .gone
    }
    /// Notices when the chosen app went to the Trash in Finder, came back from there, or was moved.
    private func checkPlace(_ app: InstalledApp) {
        let ticket = ticket, others = installed.filter { $0.id != app.id }, catalog = catalog
        Task {
            let place = await Waiting.elsewhere { Self.place(of: app, among: others, catalog) }
            guard ticket == self.ticket, phase == .ready || phase == .looking else { return }
            switch place {
            case .here(let now):
                guard isGone else { return }
                reports = [:]
                list(now)
                select(now)
            case .elsewhere:
                changedDisk = true
                open()
                problem = "\(app.name) is in another place now."
            case .gone:
                guard !isGone else { return }
                changedDisk = true
                reports = [:]
                isGone = true
                installed.removeAll { $0.id == app.id }
            }
        }
    }
    /// Back into the list.
    private func list(_ app: InstalledApp) {
        guard !installed.contains(where: { $0.id == app.id }) else { return }
        installed.append(app)
        installed.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        settleOrder()
    }

    // MARK: Moving

    /// What ⌘⌫ does: the big button of the moment. Not Return, which elsewhere only opens or ticks.
    func primary() {
        guard phase == .ready, let app = chosen else { return }
        if isGone { moveRelatedFiles() } else if usesFinder { reveal(app.path) } else { uninstall() }
    }

    func uninstall() {
        guard phase == .ready, let app = chosen, !isGone, !usesFinder else { return }
        let ticked = files.filter { $0.ticked && !$0.needsAdministrator }, live = demo == nil, catalog = catalog
        problem = nil; refused = false
        // Set before anything waits, so that a second press finds it busy.
        phase = live && RunningApps.isOpen(app) ? .quitting : .moving
        Task {
            // Also when only one of its helpers is running.
            if live {
                guard await RunningApps.quit(app) else {
                    isOpen = true; problem = RunningApps.stillOpen(app); phase = .ready
                    return
                }
            }
            isOpen = false
            phase = .moving
            guard live else { finish(Self.pretend(app, ticked), app: app, files: ticked); return }
            let uninstaller = Uninstaller(trash: TrashService(rules: rules))
            let (now, result, isThere) = await Waiting.elsewhere { () -> (InstalledApp, UninstallResult, Bool) in
                let now = catalog.asItIsNow(app), result = uninstaller.uninstall(now, files: ticked)
                return (now, result, TrashService.identity(now.path) != nil)
            }
            chosen = now
            // It went some other way in the meantime, so its files are what is left to do.
            if result.appFailure == .missing, !isThere { phase = .ready; checkPlace(now); return }
            finish(result, app: now, files: ticked)
        }
    }

    /// For when the app went to the Trash some other way.
    func moveRelatedFiles() {
        guard phase == .ready, isGone, let app = chosen else { return }
        let ticked = files.filter { $0.ticked && !$0.needsAdministrator }, others = installed, catalog = catalog
        guard !ticked.isEmpty else { return }
        phase = .moving
        guard demo == nil else { finish(Self.pretend(nil, ticked), app: app, files: ticked); return }
        // An app that is back, or was gone only during an update, still needs its files.
        let isStillGone: @Sendable () -> Bool = { if case .gone = Self.place(of: app, among: others, catalog) { true } else { false } }
        Task {
            if await Waiting.elsewhere(isStillGone) {
                // Finder leaves its helpers running.
                if RunningApps.isOpen(app) { phase = .quitting }
                guard await RunningApps.quit(app) else { problem = RunningApps.stillOpen(app); phase = .ready; return }
                phase = .moving
            }
            let uninstaller = Uninstaller(trash: TrashService(rules: rules))
            guard let result = await Waiting.elsewhere({ isStillGone() ? uninstaller.moveFiles(ticked) : nil }) else { phase = .ready; checkPlace(app); return }
            finish(result, app: app, files: ticked)
        }
    }

    private func finish(_ result: UninstallResult, app: InstalledApp, files: [RelatedFile]) {
        // An update can have left it to an administrator. Then that is why, and not App Management.
        if result.appFailure == .notAllowed { refused = !app.needsAdministrator; phase = .ready; return }
        done = makeDone(result, app: app, files: files)
        reports = [:]
        if result.appMoved { installed.removeAll { $0.id == app.id } }
        if demo == nil, !result.trashed.isEmpty { changedDisk = true }
        phase = .done
    }
    private func makeDone(_ result: UninstallResult, app: InstalledApp, files: [RelatedFile]) -> Done {
        let moved = result.movedPaths
        var size = files.reduce(Int64(0)) { moved.contains($1.path) ? $0 + ($1.size ?? 0) : $0 }
        if moved.contains(app.path) { size += sizes[app.path] ?? 0 }
        // Also honest about what only an administrator could move. After the app failed nothing else was tried.
        let locked = result.appFailure == nil ? self.files.filter(\.needsAdministrator).map { Leftover(path: $0.path, reason: $0.note) } : []
        return Done(trashed: result.trashed, size: size, leftovers: result.leftovers + locked, appMoved: result.appMoved,
                    hadBackgroundItems: files.contains { $0.group == .background && moved.contains($0.path) }, wasChanged: changedDisk)
    }

    func putBack() {
        guard phase == .done, let done, let app = chosen, !done.trashed.isEmpty else { return }
        phase = .puttingBack
        let items = done.trashed, live = demo == nil
        Task {
            var left: [Leftover] = []
            if live {
                let uninstaller = Uninstaller(trash: TrashService(rules: rules))
                left = await Waiting.elsewhere { uninstaller.putBack(items) }
            }
            // The app is the first of them, when it was moved.
            let appBack = done.appMoved && !left.contains { $0.path == items[0].originalPath }
            if appBack { list(app) }
            if live, left.isEmpty { changedDisk = done.wasChanged }
            reports = [:]
            select(done.appMoved && !appBack ? nil : app)
            // Only the files had moved, because the app had gone already.
            if !done.appMoved { isGone = true }
            if !left.isEmpty {
                problem = left.count == 1 ? "One item couldn’t be put back. It is still in the Trash." : "\(left.count) items couldn’t be put back. They are still in the Trash."
            }
        }
    }

    func openManagementSettings() {
        guard demo == nil else { return }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!)
    }
    func reveal(_ path: String) {
        guard demo == nil else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
    }
    func copyPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    private static func pretend(_ app: InstalledApp?, _ files: [RelatedFile]) -> UninstallResult {
        func moved(_ path: String, _ key: FileKey) -> TrashOutcome {
            TrashOutcome(path: path, result: .success(TrashedItem(originalPath: path, trashURL: URL(filePath: "/"), key: key)))
        }
        return UninstallResult(app: app.map { moved($0.path, $0.key) }, files: files.map { moved($0.path, $0.key) })
    }

    #if DEBUG
    /// A done state for pictures. Nothing moves, and the list stays as it is.
    func pretendDone() {
        guard let app = chosen else { return }
        let ticked = files.filter { $0.ticked && !$0.needsAdministrator }
        done = makeDone(Self.pretend(app, ticked), app: app, files: ticked)
        phase = .done
    }
    #endif
}
