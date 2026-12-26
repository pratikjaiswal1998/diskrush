import AppKit
import Observation
import SwiftUI

struct Selected: Identifiable {
    let id: ItemID
    let name: String
    let path: String
    let size: Int64
    let kind: FileKind
    let verdict: Verdict
    let candidate: TrashCandidate
    let source: StageItem.Source
    /// The folder it sits in, to put it back into the tree.
    let folder: Node?
}

struct StageContent {
    enum Place: Hashable { case none, scan, level(Level), biggest }
    enum Change { case plain, enter(ItemID), leave(ItemID) }
    var token = 0
    var place = Place.none
    var items: [StageItem] = []
    var change = Change.plain
}

@MainActor @Observable
final class AppModel {
    enum Screen { case start, scanning, map, apps }
    enum Tab { case folders, biggest }
    enum HoverSource { case stage, list }
    enum ReviewPhase {
        case confirm, moving, done([Finished]), puttingBack
        /// Files are on the move, so nothing else may start and the card can’t be closed.
        var isBusy: Bool { switch self { case .moving, .puttingBack: true; case .confirm, .done: false } }
    }
    enum Age: CaseIterable { case any, halfYear, year }
    struct Finished: Identifiable {
        let item: Selected
        let outcome: Result<TrashedItem, TrashFailure>
        var id: ItemID { item.id }
        var trashed: TrashedItem? { try? outcome.get() }
        var failure: TrashFailure? { if case .failure(let why) = outcome { why } else { nil } }
    }

    // Set once
    let home: String
    let rules: ProtectionRules
    /// Demo data has no files behind it, so nothing may touch the disk.
    let isDemo: Bool
    /// The Apps section.
    let apps: AppsModel
    /// Pictures of real files are only read when a person is looking.
    var showsThumbnails = true

    var screen = Screen.start
    var tab = Tab.folders
    var message: String?
    var usage: VolumeUsage?
    var purgeable: Int64 = 0
    var hasFullAccess = Waiting.atMost(0.5, for: { FullDiskAccess.isGranted }) ?? false
    var askedForAccess = false
    /// From macOS 27.3 on, people add the app to the Full Disk Access list themselves, and no link leads to that list.
    var addsAppByHand: Bool = { if #available(macOS 27.3, *) { true } else { false } }()

    var progress = ScanProgress()
    private(set) var result: ScanResult?
    private(set) var level: Level?
    private(set) var items: [StageItem] = []
    private(set) var stage = StageContent()
    private var back: [Level] = []
    private var forward: [Level] = []
    private(set) var isRescanning = false

    private(set) var hovered: ItemID?
    private(set) var hoverSource = HoverSource.stage
    var hoverCircle: Disc?
    var highlightedKind: FileKind?

    private(set) var selection: [ItemID: Selected] = [:]
    var review: ReviewPhase?
    var backdrop: CGImage?
    var previewURL: URL?

    var minimumSize: Int64 = 50_000_000 { didSet { refreshBiggest() } }
    var kinds: Set<FileKind> = [] { didSet { refreshBiggest() } }
    var age = Age.any { didSet { refreshBiggest() } }
    var search = "" { didSet { refreshBiggest() } }
    private(set) var biggest: [StageItem] = []
    /// Everything that matches, also what is past the end of the list.
    private(set) var biggestTotal: (count: Int, size: Int64) = (0, 0)
    private(set) var chipTotals: [(kind: FileKind, size: Int64)] = []
    private var opened: [ItemID: Date] = [:]

    private var scanTask: Task<Void, Never>?
    private var openedTask: Task<Void, Never>?
    /// What the map on screen came from, and what is being scanned now. Nil is the whole disk.
    private var lastScan: String?
    private var nowScanning: String?
    private var endsOnBiggest = false

    init(home: String = NSHomeDirectory(), isDemo: Bool = false) {
        self.home = home
        self.isDemo = isDemo
        let rules = ProtectionRules(home: home, ownBundle: isDemo ? "/Applications/\(AppInfo.name).app" : Bundle.main.bundlePath)
        self.rules = rules
        #if DEBUG
        let demo = isDemo ? Demo.apps(home: home) : nil
        #else
        let demo: AppsDemo? = isDemo ? AppsDemo() : nil
        #endif
        apps = AppsModel(home: home, folders: AppCatalog.folders(home: home), rules: rules, demo: demo)
        if !isDemo { refreshUsage() }
    }

    func refreshUsage() {
        usage = VolumeUsage.read(PathMapper.dataVolume)
        // A system service works this one out, and may take its time.
        guard !isAskingForPurgeable else { return }
        isAskingForPurgeable = true
        Task {
            purgeable = await Waiting.elsewhere {
                let values = try? URL(filePath: PathMapper.dataVolume).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
                return max(0, (values?.volumeAvailableCapacityForImportantUsage ?? 0) - Int64(values?.volumeAvailableCapacity ?? 0))
            }
            isAskingForPurgeable = false
        }
    }
    private var isAskingForPurgeable = false

    // MARK: Full Disk Access

    func openAccessSettings() {
        askedForAccess = true
        NSWorkspace.shared.open(URL(string: addsAppByHand ? "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
                                    : "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
    func appBecameActive() {
        guard !isDemo else { return }
        Task { hasFullAccess = await Waiting.elsewhere { FullDiskAccess.isGranted } }
        if screen == .start { refreshUsage() }
        if screen == .apps { apps.appBecameActive() }
    }
    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, _ in
            guard app != nil else { return }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    // MARK: Scanning

    private var options: ScanOptions {
        var options = ScanOptions()
        if !hasFullAccess { options.skip = .guarded(home: home) }
        return options
    }

    /// Nil scans the whole disk.
    func scan(_ folder: String?, endsOnBiggest: Bool = false) {
        // Files may be on their way to the Trash in the Apps section.
        guard !apps.isBusy else { return }
        apps.close()
        // "/" is made of two volumes, which only the whole-disk scan adds up properly.
        let folder = folder == "/" ? nil : folder
        cancelScan()
        nowScanning = folder
        self.endsOnBiggest = endsOnBiggest
        message = nil
        progress = ScanProgress()
        selection = [:]; closeReview(); hovered = nil; previewURL = nil
        show(StageContent(place: .scan))
        screen = .scanning
        let options = options
        scanTask = Task { [weak self] in
            // Keeps macOS from slowing the scan down when another app is in front.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Scanning")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var folder = folder
            if let given = folder {
                let real = await Waiting.elsewhere { DiskScanner.chosenFolder(given) }
                guard !Task.isCancelled else { return }
                folder = real == "/" ? nil : real
                self?.nowScanning = folder
            }
            for await event in DiskScanner.events(folder: folder, options: options) {
                guard let self, !Task.isCancelled else { return }
                switch event {
                case .progress(let progress): self.scanned(progress)
                case .finished(let result): self.finish(result)
                case .failed(let error):
                    self.screen = .start
                    if error != .cancelled { self.message = Self.explain(error) }
                }
            }
        }
    }
    func rescanEverything() { scan(lastScan, endsOnBiggest: tab == .biggest) }

    static func explain(_ error: ScanError) -> String {
        switch error {
        case .notReadable(ENOENT): "That folder isn’t there any more."
        case .notReadable(ENOTDIR), .notReadable(ELOOP): "\(AppInfo.name) can only scan a folder or a disk."
        case .notReadable: "macOS didn’t let \(AppInfo.name) open that folder."
        case .downloadProtectionFailed: "\(AppInfo.name) stopped, because it couldn’t make sure that iCloud files stay in the cloud."
        case .cancelled: ""
        }
    }

    func scanned(_ progress: ScanProgress) {
        let changed = progress.finds.map(\.id) != self.progress.finds.map(\.id) || progress.finds.map(\.size) != self.progress.finds.map(\.size)
        self.progress = progress
        guard changed else { return }
        let finds = progress.finds.map { find in
            StageItem(id: .node(ObjectIdentifier(find.node)), source: .node(find.node), name: find.node.name, size: find.size,
                      kind: find.kind, kindBytes: [], minis: [], verdict: .locked(""))
        }
        show(StageContent(place: .scan, items: finds))
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        if screen == .scanning { screen = result == nil ? .start : .map; if result != nil { reload() } }
    }

    func finish(_ result: ScanResult) {
        self.result = result
        apps.changedDisk = false
        lastScan = nowScanning
        if let usage = result.usage { self.usage = usage } else if !isDemo { refreshUsage() }
        progress = result.progress
        back = []; forward = []; opened = [:]
        kinds = []; age = .any; search = ""; tab = .folders
        level = Level(node: result.root)
        screen = .map
        if endsOnBiggest { tab = .biggest; endsOnBiggest = false }
        reload()
        loadOpenedDates()
    }

    // MARK: What a level shows

    static let shown = 28

    private func reload(_ change: StageContent.Change = .plain) {
        hovered = nil; hoverCircle = nil
        guard let level else { return }
        items = makeItems(level)
        if tab == .folders { show(StageContent(place: .level(level), items: items, change: change)) } else { refreshBiggest() }
    }

    private func show(_ content: StageContent) {
        var next = content
        next.token = stage.token + 1
        stage = next
    }

    func path(_ node: Node) -> String { PathMapper.shared.display(node.scanPath) }
    func path(_ file: SmallFile, in folder: Node) -> String {
        let base = path(folder)
        return (base == "/" ? "" : base) + "/" + file.name
    }

    func item(for node: Node, minis: Bool = true) -> StageItem {
        StageItem(id: .node(ObjectIdentifier(node)), source: .node(node), name: node.name, size: node.allocated, kind: node.dominantKind,
                  kindBytes: (0..<FileKind.count).map { node.kindBytes[$0] },
                  minis: minis && node.isDirectory && !node.isPackage ? Self.minis(node, deeper: true) : [],
                  verdict: rules.verdict(path: path(node), facts: node.facts))
    }

    private static func minis(_ node: Node, deeper: Bool) -> [StageItem.Mini] {
        var list = node.children.prefix(Packing.orbLimit - 1).filter { $0.allocated > 0 }
            .map { child in
                let isFolder = child.isDirectory && !child.isPackage
                return StageItem.Mini(id: .node(ObjectIdentifier(child)), kind: child.dominantKind, size: child.allocated,
                                      isFolder: isFolder, inside: isFolder && deeper ? minis(child, deeper: false) : [])
            }
        let left = node.allocated - list.reduce(0) { $0 + $1.size }
        if left > 0 { list.append(.init(id: .rest(ObjectIdentifier(node), -1), kind: .other, size: left)) }
        return list.sorted { $0.size > $1.size }
    }

    /// Read again each time. When the disk doesn't answer at once, the folder opens with its small files
    /// folded into one item, and they appear when the answer comes.
    private func smallFiles(of node: Node) -> [SmallFile]? {
        let id = ObjectIdentifier(node), path = node.scanPath, links = result?.links ?? [:]
        if let late = lateFiles, late.folder == id { lateFiles = nil; return late.files }
        guard !awaitedFolders.contains(id) else { return nil }
        let answer = Waiting.atMost(0.15, for: { try? SmallFile.list(in: path, links: links, holder: node) }, late: { [weak self] files in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.awaitedFolders.remove(id)
                guard let files, self.screen == .map, self.level?.node === node else { return }
                self.lateFiles = (id, files)
                self.reload()
                self.lateFiles = nil
            }
        })
        if answer == nil { awaitedFolders.insert(id) }
        return answer ?? nil
    }
    private var awaitedFolders: Set<ObjectIdentifier> = []
    private var lateFiles: (folder: ObjectIdentifier, files: [SmallFile])?

    private func makeItems(_ level: Level) -> [StageItem] {
        let node = level.node, id = ObjectIdentifier(node)
        enum Entry { case node(Node), small(SmallFile)
            var size: Int64 { switch self { case .node(let n): n.allocated; case .small(let f): f.allocated } } }
        var entries = node.children.filter { $0.allocated > 0 || $0.traits.contains(.unreadable) }.map(Entry.node)
        var unlisted = node.smallCount, unlistedSize = node.smallAllocated
        if node.smallCount > 0, !isDemo, let files = smallFiles(of: node) {
            entries += files.filter { $0.allocated > 0 }.map(Entry.small)
            entries.sort { $0.size > $1.size }
            unlisted = 0; unlistedSize = 0
        }
        entries = Array(entries.dropFirst(level.offset))
        // Orbs have a smallest size, so crumbs would crowd out what matters. They are folded together.
        let total = entries.reduce(unlistedSize) { $0 + $1.size }
        var count = min(entries.count, Self.shown - 1)
        while count > 3, entries[count - 1].size < total / 1000 { count -= 1 }
        if entries.count - count + unlisted <= 1, entries.count <= Self.shown { count = entries.count }
        let visible = Array(entries.prefix(count))
        var result = visible.map { entry in
            switch entry {
            case .node(let child): return item(for: child)
            case .small(let file):
                var kinds = [Int64](repeating: 0, count: FileKind.count)
                kinds[Int(file.kind.rawValue)] = file.allocated
                return StageItem(id: .small(id, file.name), source: .small(file, node), name: file.name, size: file.allocated, kind: file.kind,
                                 kindBytes: kinds, minis: [], verdict: rules.verdict(path: path(file, in: node), facts: ItemFacts(flags: file.flags)))
            }
        }
        let hidden = entries.count - visible.count + unlisted
        if hidden > 0 {
            let size = entries.dropFirst(visible.count).reduce(0) { $0 + $1.size } + unlistedSize
            let next = Level(node: node, offset: level.offset + visible.count)
            result.append(StageItem(id: .rest(id, next.offset), source: .rest(next, count: hidden), name: hidden == 1 ? "1 smaller item" : "\(hidden.formatted()) smaller items",
                                    size: size, kind: .other, kindBytes: [], minis: [], verdict: .locked("Open this to choose single items.")))
            result.sort { $0.size > $1.size }
        }
        return result
    }

    /// What the list and the stage show now.
    var visibleItems: [StageItem] { tab == .folders ? items : biggest }
    func item(_ id: ItemID?) -> StageItem? { id.flatMap { id in visibleItems.first { $0.id == id } } }
    var levelSize: Int64 { tab == .folders ? items.reduce(0) { $0 + $1.size } : biggestTotal.size }

    var legend: [FileKind] {
        FileKind.allCases.filter { kind in kind.legendKind == kind && stage.items.contains { $0.contains(kind) } }
    }

    // MARK: Moving around

    func title(_ level: Level) -> String {
        if level.offset > 0 { return "Smaller items" }
        guard level.node.parent == nil else { return level.node.name }
        let path = PathMapper.shared.display(level.node.name)
        return path == "/" ? "Macintosh HD" : (path as NSString).lastPathComponent
    }

    var breadcrumb: [Level] {
        guard let level else { return [] }
        var trail: [Level] = []
        var node: Node? = level.node
        while let current = node { trail.append(Level(node: current)); node = current.parent }
        trail.reverse()
        if level.offset > 0 { trail.append(level) }
        return trail
    }
    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    var canGoUp: Bool { tab == .folders && (level?.node.parent != nil || (level?.offset ?? 0) > 0) }

    func open(_ id: ItemID, packageToo: Bool = false) {
        guard let item = item(id) else { return }
        switch item.source {
        case .rest(let next, _): go(to: next)
        // Among the biggest files a click always selects.
        case .node(let node) where (tab == .folders && item.opensOnClick) || (packageToo && node.isPackage && item.canLookInside):
            tab = .folders
            go(to: Level(node: node))
        default: toggle(id)
        }
    }

    func go(to next: Level, remember: Bool = true) {
        guard let current = level, next != current else { return }
        if remember { back.append(current); forward = [] }
        level = next
        reload(change(from: current, to: next))
    }

    /// Finds the orb to fly into or out of. Jumps across several levels use the orb on the way.
    private func change(from old: Level, to new: Level) -> StageContent.Change {
        func orb(_ inner: Level, seenFrom outer: Level) -> ItemID? {
            if inner.node === outer.node { return inner.offset > outer.offset ? .rest(ObjectIdentifier(inner.node), inner.offset) : nil }
            var node = inner.node
            while let up = node.parent { if up === outer.node { return .node(ObjectIdentifier(node)) }; node = up }
            return nil
        }
        if let id = orb(new, seenFrom: old) { return .enter(id) }
        if let id = orb(old, seenFrom: new) { return .leave(id) }
        return .plain
    }

    func goUp() {
        guard canGoUp, let level else { return }
        if level.offset > 0 { go(to: Level(node: level.node, offset: 0)) }
        else if let parent = level.node.parent { go(to: Level(node: parent)) }
    }
    func goBack() {
        guard let previous = back.popLast(), let level else { return }
        forward.append(level)
        go(to: previous, remember: false)
    }
    func goForward() {
        guard let next = forward.popLast(), let level else { return }
        back.append(level)
        go(to: next, remember: false)
    }

    func choose(_ tab: Tab) {
        if screen == .apps { leaveApps(to: tab); return }
        guard tab != self.tab else { return }
        self.tab = tab
        highlightedKind = nil
        reload()
    }

    func hover(_ id: ItemID?, from source: HoverSource) {
        // Leaving one row after entering the next must not clear the new one.
        if hovered != id { hovered = id }
        hoverSource = source
    }
    func unhover(_ id: ItemID) { if hovered == id { hovered = nil } }

    func moveFocus(_ step: Int) {
        let list = visibleItems
        guard !list.isEmpty else { return }
        let now = list.firstIndex { $0.id == hovered }
        hover(list[min(max((now ?? (step > 0 ? -1 : list.count)) + step, 0), list.count - 1)].id, from: .list)
    }

    // MARK: Selecting

    /// The selected folder that already contains this item, if any.
    func selectedAncestor(of item: StageItem) -> Selected? {
        var node: Node? = switch item.source {
        case .node(let node): node.parent
        case .small(_, let folder): folder
        case .rest: nil
        }
        while let current = node {
            if let hit = selection[.node(ObjectIdentifier(current))] { return hit }
            node = current.parent
        }
        return nil
    }
    func isSelected(_ item: StageItem) -> Bool { selection[item.id] != nil || selectedAncestor(of: item) != nil }

    /// Something inside a selected folder can't be taken out by itself.
    func canToggle(_ item: StageItem) -> Bool { selection[item.id] != nil || (item.isSelectable && selectedAncestor(of: item) == nil) }

    func toggle(_ id: ItemID) {
        guard let item = item(id) else { return }
        if selection.removeValue(forKey: id) != nil { return }
        guard item.isSelectable, selectedAncestor(of: item) == nil else { return }
        select(item)
    }

    private func select(_ item: StageItem) {
        switch item.source {
        case .node(let node):
            // The folder now covers whatever was selected inside it.
            selection = selection.filter { _, old in
                switch old.source {
                case .node(let other): !other.isInside(node)
                case .small(_, let folder): !folder.isInside(node)
                case .rest: false
                }
            }
            let path = path(node)
            selection[item.id] = Selected(id: item.id, name: item.name, path: path, size: item.size, kind: item.kind, verdict: item.verdict,
                                          candidate: TrashCandidate(path: path, key: node.key, facts: node.facts), source: item.source, folder: node.parent)
        case .small(let file, let folder):
            let path = path(file, in: folder)
            selection[item.id] = Selected(id: item.id, name: item.name, path: path, size: item.size, kind: item.kind, verdict: item.verdict,
                                          candidate: TrashCandidate(path: path, key: file.key, facts: ItemFacts(flags: file.flags)), source: item.source, folder: folder)
        case .rest: break
        }
    }
    func deselect(_ id: ItemID) {
        selection[id] = nil
        if case .confirm = review { if selection.isEmpty { closeReview() } else { measureComesBack() } }
    }
    func selectAll() {
        for item in visibleItems where item.isSelectable && selection[item.id] == nil && selectedAncestor(of: item) == nil { select(item) }
    }
    func clearSelection() { selection = [:] }
    var selectedItems: [Selected] { selection.values.sorted { ($0.size, $1.name) > ($1.size, $0.name) } }
    var selectedSize: Int64 { selection.values.reduce(0) { $0 + $1.size } }

    // MARK: Review and Trash

    func openReview() {
        guard !selection.isEmpty, review == nil, !isRescanning, screen == .map else { return }
        previewURL = nil
        backdrop = Backdrop.capture()
        review = .confirm
        measureComesBack()
    }
    func closeReview() { review = nil; backdrop = nil; comesBack = nil; reclaimTask?.cancel() }

    /// What emptying the Trash would really free. Worked out while the review is open.
    private(set) var comesBack: Int64?
    #if DEBUG
    func pretend(comesBack bytes: Int64) { if isDemo { comesBack = bytes } }
    #endif
    private var reclaimTask: Task<Void, Never>?
    private func measureComesBack() {
        reclaimTask?.cancel()
        comesBack = nil
        guard !isDemo else { return }
        let items = TrashService.withoutNested(selectedItems.map(\.candidate))
        reclaimTask = Task {
            let job = Task.detached { Reclaim.bytes(of: items) }
            let bytes = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { comesBack = bytes }
        }
    }

    func moveToTrash() {
        guard case .confirm = review, !selection.isEmpty, !isDemo else { return }
        let chosen = selectedItems, service = TrashService(rules: rules)
        // Shown at once, and corrected below for anything that didn't move.
        review = .moving
        for item in chosen { take(item) }
        selection = [:]
        leaveRemovedFolders()
        reload()
        Task {
            let candidates = chosen.map(\.candidate)
            let outcomes = await Task.detached { service.moveToTrash(candidates) }.value
            let byPath = Dictionary(outcomes.map { ($0.path, $0.result) }, uniquingKeysWith: { a, _ in a })
            let finished = chosen.map { Finished(item: $0, outcome: byPath[$0.path] ?? .failure(.other("It was part of another item."))) }
            for one in finished { if one.trashed == nil { restore(one.item) } else if case .node(let node) = one.item.source, let trash = trashFolder {
                // Two items with the same name can't both keep it there.
                node.name = one.trashed?.trashURL.lastPathComponent ?? node.name
                trash.attach(node)
            } }
            afterTreeChange()
            review = .done(finished)
        }
    }

    func putBack(_ finished: [Finished]) {
        guard case .done = review else { return }
        review = .puttingBack
        let items = finished.compactMap(\.trashed), service = TrashService(rules: rules)
        Task {
            let outcomes = await Task.detached { service.putBack(items) }.value
            var failures = 0
            for (one, outcome) in zip(finished.filter { $0.trashed != nil }, outcomes) {
                if case .success = outcome.result {
                    if case .node(let node) = one.item.source {
                        node.detach()
                        node.name = one.trashed.map { ($0.originalPath as NSString).lastPathComponent } ?? node.name
                    }
                    restore(one.item)
                } else { failures += 1 }
            }
            afterTreeChange()
            closeReview()
            message = failures == 0 ? nil : failures == 1 ? "One item couldn’t be put back. It is still in the Trash." : "\(failures) items couldn’t be put back. They are still in the Trash."
        }
    }

    func showDone(_ finished: [Finished]) { review = .done(finished) }

    private var trashFolder: Node? {
        var node = result?.root
        guard let root = node else { return nil }
        let start = path(root) == "/" ? "" : path(root)
        guard (home + "/.Trash").hasPrefix(start + "/") else { return nil }
        for part in (home + "/.Trash").dropFirst(start.count).split(separator: "/") { node = node?.children.first { $0.name == part } }
        return node
    }
    private func take(_ item: Selected) {
        switch item.source {
        case .node(let node): node.detach()
        case .small(let file, let folder): folder.adjustSmall(allocated: file.allocated, logical: file.logical, kind: file.kind, sign: -1)
        case .rest: break
        }
    }
    private func restore(_ item: Selected) {
        switch item.source {
        case .node(let node): if node.parent == nil { item.folder?.attach(node) }
        case .small(let file, let folder): folder.adjustSmall(allocated: file.allocated, logical: file.logical, kind: file.kind, sign: 1)
        case .rest: break
        }
    }
    private func isAttached(_ level: Level) -> Bool { result.map { level.node.isInside($0.root) } ?? false }
    private func leaveRemovedFolders() {
        back.removeAll { !isAttached($0) }
        forward.removeAll { !isAttached($0) }
        if let level, !isAttached(level) { self.level = back.popLast() ?? result.map { Level(node: $0.root) } }
    }
    private func afterTreeChange() {
        if !isDemo { result?.refreshSynthetic(); refreshUsage() }
        leaveRemovedFolders()
        reload()
    }

    func rescan() {
        guard let level, let result else { return }
        // The biggest files come from everywhere, whatever folder the other tab is in.
        let folder = tab == .biggest ? result.root : level.node
        rescan(result.usage != nil && folder.parent == nil ? nil : folder)
    }
    /// Nil scans everything again.
    func rescan(_ folder: Node?) {
        guard !isRescanning, !isDemo, review == nil, screen == .map else { return }
        guard let folder, let current = result else { rescanEverything(); return }
        isRescanning = true
        let job = current.prepareRescan(of: folder), options = options
        Task {
            let fresh = await Task.detached { Result { try job.run(options: options) } }.value
            isRescanning = false
            guard screen == .map, folder.isInside(current.root), result?.root === current.root else { return }
            switch fresh {
            case .success(let fresh):
                selection = selection.filter { _, old in
                    switch old.source {
                    case .node(let node): node === folder || !node.isInside(folder)
                    case .small(_, let parent): !parent.isInside(folder)
                    case .rest: false
                    }
                }
                result?.apply(fresh, to: folder)
                // What is still selected was noted before the rescan: its size and its rules may have changed.
                for (id, old) in selection {
                    guard case .node(let node) = old.source, folder.isInside(node) else { continue }
                    selection[id] = nil
                    let now = item(for: node)
                    if now.size > 0, now.isSelectable { select(now) }
                }
                opened = [:]
                loadOpenedDates()
                afterTreeChange()
            case .failure(let error): message = Self.explain(error as? ScanError ?? .cancelled)
            }
        }
    }

    // MARK: Biggest files

    /// Nil when Spotlight has no record of it being opened.
    func lastOpened(_ item: StageItem) -> Date? { opened[item.id] }

    private func loadOpenedDates() {
        openedTask?.cancel()
        guard let root = result?.root, !isDemo else { return }
        let nodes = BiggestQuery(limit: 4000, minimumSize: 50_000_000).run(on: root)
        let asks = nodes.map { (ItemID.node(ObjectIdentifier($0)), path($0)) }
        openedTask = Task {
            let dates = await Task.detached(priority: .utility) {
                var dates: [ItemID: Date] = [:]
                for (id, path) in asks { if Task.isCancelled { break }; dates[id] = LastOpened.date(path: path) }
                return dates
            }.value
            guard !Task.isCancelled else { return }
            opened = dates
            refreshBiggest()
        }
    }

    func refreshBiggest() {
        guard tab == .biggest, screen == .map, let root = result?.root else { return }
        var query = BiggestQuery(limit: .max, minimumSize: minimumSize)
        query.nameContains = search
        let cutoff: Date? = switch age {
        case .any: nil
        case .halfYear: Calendar.current.date(byAdding: .month, value: -6, to: .now)
        case .year: Calendar.current.date(byAdding: .year, value: -1, to: .now)
        }
        let found = query.run(on: root).filter { node in
            guard let cutoff else { return true }
            return (opened[.node(ObjectIdentifier(node))] ?? node.modificationDate) < cutoff
        }
        var totals: [FileKind: Int64] = [:]
        for node in found { totals[node.dominantKind.legendKind, default: 0] += node.allocated }
        chipTotals = totals.map { ($0.key, $0.value) }.sorted { $0.size > $1.size }
        let matching = found.filter { self.kinds.isEmpty || self.kinds.contains($0.dominantKind.legendKind) }
        biggestTotal = (matching.count, matching.reduce(0) { $0 + $1.allocated })
        biggest = matching.prefix(500).map { item(for: $0, minis: false) }
        if let hovered, !biggest.contains(where: { $0.id == hovered }) { self.hovered = nil; hoverCircle = nil }
        show(StageContent(place: .biggest, items: Array(biggest.prefix(40))))
    }

    // MARK: Things to do with one item

    func path(_ item: StageItem) -> String? {
        switch item.source {
        case .node(let node): node.isSynthetic ? nil : path(node)
        case .small(let file, let folder): path(file, in: folder)
        case .rest: nil
        }
    }
    func quickLook(_ item: StageItem) { if !isDemo, let path = path(item) { previewURL = previewURL == nil ? URL(filePath: path) : nil } }

    struct Command: Identifiable { let title: String; let run: @MainActor () -> Void; var id: String { title } }
    func commands(for item: StageItem) -> [Command] {
        var list: [Command] = []
        let chosen = selection[item.id] != nil
        if canToggle(item) {
            list.append(Command(title: chosen ? "Deselect" : "Select") { self.toggle(item.id) })
        }
        if item.opensOnClick, tab == .folders { list.append(Command(title: "Open") { self.open(item.id) }) }
        if item.isHidden, !hasFullAccess { list.append(Command(title: "Turn On Full Disk Access…") { self.openAccessSettings() }) }
        guard let path = path(item) else { return list }
        list.append(Command(title: "Quick Look") { self.quickLook(item) })
        list.append(Command(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) })
        list.append(Command(title: "Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        })
        if let node = item.node {
            if node.isPackage, item.canLookInside { list.append(Command(title: "Show Package Contents") { self.open(item.id, packageToo: true) }) }
            if item.isFolder, item.canLookInside, !isRescanning, !isDemo { list.append(Command(title: "Rescan This Folder") { self.rescan(node) }) }
        }
        return list
    }

    // MARK: Apps

    /// Not while scanning, nor while the review card is open.
    var canOpenApps: Bool { screen != .scanning && screen != .apps && review == nil }

    func openApps() {
        guard canOpenApps else { return }
        previewURL = nil; hovered = nil; hoverCircle = nil
        screen = .apps
        apps.open()
    }

    /// To the map when there is one, otherwise to the start. A map from before something moved is scanned again.
    func leaveApps(to tab: Tab? = nil) {
        guard screen == .apps, !apps.isBusy else { return }
        apps.close()
        guard result != nil else { screen = .start; if !isDemo { refreshUsage() }; return }
        let next = tab ?? self.tab
        screen = .map
        // Until a scan has finished: after a cancelled one the map is still the old one.
        if apps.changedDisk, !isDemo { self.tab = next; rescanEverything() }
        else if next != self.tab { self.tab = next; highlightedKind = nil; reload() }
    }

    // MARK: Keys. Returns true when the key was used.

    func handle(_ event: NSEvent) -> Bool {
        if let review {
            guard event.keyCode == 53 else { return false }
            if !review.isBusy { closeReview() }
            return true
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift]), command = modifiers == .command
        guard command || modifiers.isEmpty else { return false }
        if previewURL != nil {
            guard !command, event.keyCode == 49 || event.keyCode == 53 else { return false }
            previewURL = nil
            return true
        }
        if screen == .scanning, event.keyCode == 53 { cancelScan(); return true }
        if screen == .apps {
            if command {
                guard event.keyCode == 51 else { return false }
                apps.primary()
                return true
            }
            switch event.keyCode {
            case 53:
                if apps.phase == .done { apps.choose(nil) } else { leaveApps() }
                return true
            case 36, 76: guard apps.phase == .done else { return false }; apps.choose(nil); return true
            case 126: apps.moveChoice(-1); return true
            case 125: apps.moveChoice(1); return true
            default: return false
            }
        }
        guard screen == .map else { return false }
        switch (event.keyCode, command) {
        // Without an item to act on, these belong to whatever button has the focus.
        case (36, false), (76, false): guard let hovered else { return false }; open(hovered); return true
        case (53, false), (126, true): goUp(); return true
        case (49, false): guard let item = item(hovered) else { return false }; quickLook(item); return true
        case (51, true): openReview(); return true
        case (0, true): selectAll(); return true
        case (126, false): moveFocus(-1); return true
        case (125, false): moveFocus(1); return true
        default: return false
        }
    }
}
