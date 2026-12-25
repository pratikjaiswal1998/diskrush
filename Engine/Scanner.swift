import Darwin
import Foundation

struct ScanOptions: Sendable {
    /// Measured on an M5 Pro with 1.34M files: one worker per core and 256 KB were fastest (2.3 s).
    var workers = ProcessInfo.processInfo.activeProcessorCount
    var bufferSize = 256 * 1024
    var topFinds = 28
    /// Paths that are counted as unreadable without being touched, see PrivacyPaths.
    var skip = PrivacyPaths.none
    /// Diagnostic: also work out how much space APFS clones share.
    var measureClones = false
    /// Files from this size up get their own node.
    static let listedFileSize: Int64 = 1 << 20
}

struct Find: Sendable, Identifiable {
    let node: Node
    let size: Int64
    let kind: FileKind
    var id: ObjectIdentifier { ObjectIdentifier(node) }
}

struct ScanProgress: Sendable {
    var bytes: Int64 = 0
    var files = 0
    var folders = 0
    var unreadable = 0
    /// Bytes counted against the bytes in use; nil for a single folder, where the total isn't known.
    var fraction: Double?
    var currentFolder = ""
    var finds: [Find] = []
    var elapsed: TimeInterval = 0
}

struct ScanResult: Sendable {
    let root: Node
    var progress: ScanProgress
    var usage: VolumeUsage?
    /// Counted minus used, when a whole-disk scan counts more than the volume holds (APFS clones).
    var overcount: Int64 = 0
    /// Which folder each hard-linked file was counted in, so that a rescan doesn't count it twice.
    var links: [FileKey: Node] = [:]
    var vanished = 0
    var clones = CloneReport()
    /// Folders whose listing broke off with an unexpected error. Their totals are incomplete.
    var failures: [Int32: Int] = [:]
}

/// Clones share blocks, yet each reports its full size.
struct CloneReport: Sendable {
    var files = 0
    /// Bytes counted more than once because of clones: each group's sum minus its largest member.
    var doubleCounted: Int64 = 0
}

enum ScanError: Error, Equatable {
    case notReadable(Int32)
    case cancelled
    case downloadProtectionFailed
}

/// Keeps the largest files and packages seen so far.
private final class TopFinds: Sendable {
    private let limit: Int
    private let floor = Guarded<Int64>(0)
    private let items = Guarded<[Find]>([])

    init(limit: Int) { self.limit = limit }

    func offer(_ node: Node, size: Int64, kind: FileKind) {
        guard limit > 0, size > floor.value else { return }
        items.withLock { list in
            if let old = list.firstIndex(where: { $0.node === node }) {
                guard list[old].size < size else { return }
                list.remove(at: old)
            }
            let at = list.firstIndex { $0.size < size } ?? list.count
            list.insert(Find(node: node, size: size, kind: kind), at: at)
            if list.count > limit { list.removeLast() }
            if list.count == limit { floor.value = list[limit - 1].size }
        }
    }
    var current: [Find] { items.withLock { $0 } }
}

/// Running size of a package whose folders are being read by several workers.
private final class PackageTally: Sendable {
    let node: Node
    let kind: FileKind
    private let bytes = Guarded<Int64>(0)
    init(node: Node, kind: FileKind) { self.node = node; self.kind = kind }
    func add(_ more: Int64) -> Int64 { bytes.add(more) }
}

private struct Job: Sendable {
    let node: Node
    let path: String
    let context: KindContext
    let package: PackageTally?
}

/// Last in, first out, so the scan goes deep first and the list of waiting folders stays short.
private final class JobStack: @unchecked Sendable {
    private let condition = NSCondition()
    private var jobs: [Job] = []
    private var unfinished = 0
    private var stopped = false

    func push(_ more: [Job]) {
        guard !more.isEmpty else { return }
        condition.lock()
        jobs.append(contentsOf: more)
        unfinished += more.count
        if more.count == 1 { condition.signal() } else { condition.broadcast() }
        condition.unlock()
    }
    /// Waits for work. Returns nil when everything is done, or after a stop.
    func pop() -> Job? {
        condition.lock()
        defer { condition.unlock() }
        while jobs.isEmpty && unfinished > 0 && !stopped { condition.wait() }
        return stopped ? nil : jobs.popLast()
    }
    func finishedOne() {
        condition.lock()
        unfinished -= 1
        if unfinished == 0 { condition.broadcast() }
        condition.unlock()
    }
    func stop() {
        condition.lock()
        stopped = true
        jobs.removeAll()
        condition.broadcast()
        condition.unlock()
    }
}

final class DiskScanner: Sendable {
    private let options: ScanOptions
    private let cancelled = Guarded<Bool>(false)
    private let bytes = Guarded<Int64>(0)
    private let files = Guarded<Int>(0)
    private let folders = Guarded<Int>(0)
    private let unreadable = Guarded<Int>(0)
    private let vanished = Guarded<Int>(0)
    private let failures = Guarded<[Int32: Int]>([:])
    private let current = Guarded<String>("")
    private let cloneGroups = Guarded<[UInt64: (count: Int, sum: Int64, largest: Int64)]>([:])
    private let links = Guarded<[FileKey: Node]>([:])
    private let jobs = JobStack()
    private let finds: TopFinds
    private let running = DispatchGroup()

    init(options: ScanOptions = ScanOptions()) {
        self.options = options
        finds = TopFinds(limit: options.topFinds)
    }

    func cancel() {
        cancelled.value = true
        jobs.stop()
    }

    /// Everything on the startup disk, with items for macOS and for what can't be seen.
    func scanDisk(progress: @escaping @Sendable (ScanProgress) -> Void = { _ in }) throws -> ScanResult {
        var result = try scan(PathMapper.dataVolume, usedBytes: VolumeUsage.read(PathMapper.dataVolume)?.volumeUsed, progress: progress)
        guard let usage = VolumeUsage.read(PathMapper.dataVolume) else { return result }
        result.usage = usage
        result.overcount = max(0, result.root.allocated - usage.volumeUsed)
        Self.setSynthetic(in: result.root, usage: usage)
        return result
    }

    static let macOSName = "macOS"
    static let hiddenName = "Hidden or not readable"

    /// Adds or refreshes the two locked items that make the disk's total add up.
    static func setSynthetic(in root: Node, usage: VolumeUsage) {
        root.children.removeAll { $0.isSynthetic }
        root.resum()
        for (name, size) in [(macOSName, usage.outsideVolume), (hiddenName, max(0, usage.volumeUsed - root.allocated))] {
            let node = Node(name: name, parent: root, traits: .synthetic)
            node.allocated = size
            node.logical = size
            node.kindBytes[Int(FileKind.other.rawValue)] = size
            root.children.append(node)
        }
        root.resum()
    }

    /// The real folder when a person chooses or drops a link. Only for their choice: a link that is found
    /// inside a scan, or that took the place of a scanned folder, is never followed.
    static func chosenFolder(_ path: String) -> String {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK else { return path }
        return ProtectionRules.realPath(path) ?? path
    }

    /// Scans one folder. Blocks the calling thread, so call it off the main thread.
    /// - Parameter alreadyCounted: hard-linked files that were counted elsewhere in an existing tree.
    func scan(_ path: String, usedBytes: Int64? = nil, insidePackage: Bool = false,
              alreadyCounted: [FileKey: Node] = [:],
              progress: @escaping @Sendable (ScanProgress) -> Void = { _ in }) throws -> ScanResult {
        guard ScanPolicy.apply() else { throw ScanError.downloadProtectionFailed }
        let started = ContinuousClock.now
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        var info = stat()
        guard lstat(path, &info) == 0 else { throw ScanError.notReadable(errno) }
        let probe = DirectoryOpener.open(path)
        guard probe >= 0 else { throw ScanError.notReadable(-probe) }
        close(probe)

        let root = Node(name: path, parent: nil, traits: insidePackage ? [.directory, .insidePackage] : .directory)
        root.device = info.st_dev
        root.fileID = info.st_ino
        root.flags = info.st_flags
        root.modified = Int64(info.st_mtimespec.tv_sec)
        links.withLock { $0 = alreadyCounted }
        jobs.push([Job(node: root, path: path, context: KindRules.context(forPath: path), package: nil)])
        if cancelled.value { throw ScanError.cancelled }

        for _ in 0..<max(1, options.workers) {
            running.enter()
            let thread = Thread { [self] in work(); running.leave() }
            thread.stackSize = 1 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        func snapshot() -> ScanProgress {
            let counted = bytes.value
            return ScanProgress(
                bytes: counted, files: files.value, folders: folders.value,
                unreadable: unreadable.value,
                fraction: usedBytes.map { $0 > 0 ? min(1, Double(counted) / Double($0)) : 0 },
                currentFolder: PathMapper.shared.display(current.withLock { $0 }), finds: finds.current,
                elapsed: (ContinuousClock.now - started) / .seconds(1))
        }
        while running.wait(timeout: .now() + .milliseconds(100)) == .timedOut { progress(snapshot()) }
        if cancelled.value { throw ScanError.cancelled }

        root.resumTree()
        var last = snapshot()
        last.fraction = usedBytes == nil ? nil : 1
        progress(last)
        var result = ScanResult(root: root, progress: last, links: links.withLock { $0 },
                                vanished: vanished.value, failures: failures.withLock { $0 })
        for group in cloneGroups.withLock({ $0.values }) where group.count > 1 {
            result.clones.files += group.count
            result.clones.doubleCounted += group.sum - group.largest
        }
        return result
    }

    private func work() {
        let reader = BulkReader(bufferSize: options.bufferSize, clones: options.measureClones)
        var packages = PackageDetector()
        var mine: Job?
        var sinceReport = 0
        while !cancelled.value, let job = mine ?? jobs.pop() {
            mine = nil
            if sinceReport == 0 { _ = current.withLockIfAvailable { $0 = job.path } }
            sinceReport = (sinceReport + 1) & 31
            var found = autoreleasepool { list(job, reader, &packages) }
            // Keep one folder for this thread and share the rest. The kept folder takes over this
            // job's place in the stack's count of unfinished work.
            if let next = found.popLast() {
                jobs.push(found)
                mine = next
            } else {
                jobs.finishedOne()
            }
        }
    }

    private func list(_ job: Job, _ reader: BulkReader, _ packages: inout PackageDetector) -> [Job] {
        let node = job.node
        folders.add(1)
        let fd = DirectoryOpener.open(job.path)
        guard fd >= 0 else { record(-fd, on: node); return [] }
        defer { close(fd) }

        var next: [Job] = []
        var counted: Int64 = 0
        var fileTotal = 0
        let parentName = job.node.parent == nil ? (job.path as NSString).lastPathComponent : node.name
        let inPackage = job.package != nil || node.traits.contains(.insidePackage) || node.isPackage

        let status = reader.read(fd, shouldStop: { cancelled.value }) { entry in
            if entry.error != 0 {
                if entry.error == UInt32(ENOENT) { vanished.add(1) }
                else { failures.withLock { $0[Int32(bitPattern: entry.error), default: 0] += 1 } }
                return
            }
            let device = entry.hasDevice ? entry.device : node.device
            if entry.type == .directory {
                let name = entry.name
                let isPackage = packages.isPackage(name)
                var traits: Node.Traits = isPackage ? [.directory, .package] : .directory
                if inPackage { traits.insert(.insidePackage) }
                if entry.flags & StatFlag.dataless != 0 { traits.insert(.dataless) }
                if entry.mountStatus != 0 || (device != node.device && entry.flags & StatFlag.firmlink == 0) { traits.insert(.mountPoint) }
                let child = Node(name: name, parent: node, traits: traits)
                child.device = device
                child.fileID = entry.fileID
                child.flags = entry.flags
                child.modified = entry.modified
                child.accessed = entry.accessed
                node.children.append(child)
                if name == ".git" { node.traits.insert(.gitRepository) }
                guard traits.isDisjoint(with: [.dataless, .mountPoint]) else { return }
                let path = job.path == "/" ? "/" + name : job.path + "/" + name
                if options.skip.contains(path) {
                    child.traits.insert(.unreadable)
                    unreadable.add(1)
                    return
                }
                let context = KindRules.context(forFolder: name, parentName: parentName, isPackage: isPackage, in: job.context)
                var package = job.package
                if package == nil, isPackage, !inPackage { package = PackageTally(node: child, kind: context.override ?? .other) }
                next.append(Job(node: child, path: path, context: context, package: package))
                return
            }
            fileTotal += 1
            var allocated = entry.allocatedSize, logical = entry.logicalSize
            if entry.linkCount > 1, entry.type == .file {
                let key = FileKey(device: device, fileID: entry.fileID)
                let first = links.withLock { table in
                    if table[key] != nil { return false }
                    table[key] = node
                    return true
                }
                if !first { allocated = 0; logical = 0 }
            }
            if options.measureClones, entry.cloneID != 0, entry.extendedFlags & 1 != 0, allocated > 0 {
                cloneGroups.withLock {
                    let old = $0[entry.cloneID] ?? (0, 0, 0)
                    let shared = max(0, allocated - entry.privateSize)
                    $0[entry.cloneID] = (old.count + 1, old.sum + shared, max(old.largest, shared))
                }
            }
            counted += allocated
            let kind = KindRules.kind(extension: KindRules.packedExtension(entry.nameBytes), size: entry.allocatedSize, context: job.context)
            if allocated >= ScanOptions.listedFileSize {
                let file = Node(name: entry.name, parent: node, traits: inPackage ? .insidePackage : [])
                file.device = device
                file.fileID = entry.fileID
                file.flags = entry.flags
                file.modified = entry.modified
                file.accessed = entry.accessed
                file.allocated = allocated
                file.logical = logical
                file.fileCount = 1
                file.kindBytes[Int(kind.rawValue)] = allocated
                if entry.flags & StatFlag.systemLocked != 0 { file.traits.insert(.containsLocked) }
                node.children.append(file)
                if !inPackage { finds.offer(file, size: allocated, kind: kind) }
            } else {
                node.smallCount += 1
                node.smallAllocated += allocated
                node.smallLogical += logical
                node.smallKindBytes[Int(kind.rawValue)] += allocated
                if entry.flags & StatFlag.systemLocked != 0 { node.traits.insert(.smallFileLocked) }
                // A worktree or submodule has a .git file instead of a folder.
                if entry.nameBytes.elementsEqual(".git".utf8) { node.traits.insert(.gitRepository) }
            }
        }
        if status != 0 && status != ECANCELED { record(status, on: node) }
        bytes.add(counted)
        files.add(fileTotal)
        if let package = job.package { finds.offer(package.node, size: package.add(counted), kind: package.kind) }
        return next
    }

    private func record(_ error: Int32, on node: Node) {
        switch error {
        case EPERM, EACCES:
            node.traits.insert(.unreadable)
            unreadable.add(1)
        case ENOENT:
            vanished.add(1)
        default:
            node.traits.insert(.unreadable)
            failures.withLock { $0[error, default: 0] += 1 }
        }
    }
}

// MARK: - Async use from the app

enum ScanEvent: Sendable {
    case progress(ScanProgress)
    case finished(ScanResult)
    case failed(ScanError)
}

extension DiskScanner {
    /// Progress about ten times a second, then one final event. Ending the stream early cancels the scan.
    static func events(folder: String? = nil, options: ScanOptions = ScanOptions()) -> AsyncStream<ScanEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(4)) { stream in
            let scanner = DiskScanner(options: options)
            stream.onTermination = { reason in if case .cancelled = reason { scanner.cancel() } }
            let thread = Thread {
                do {
                    let report: @Sendable (ScanProgress) -> Void = { stream.yield(.progress($0)) }
                    let result = if let folder { try scanner.scan(folder, progress: report) } else { try scanner.scanDisk(progress: report) }
                    stream.yield(.finished(result))
                } catch { stream.yield(.failed(error as? ScanError ?? .cancelled)) }
                stream.finish()
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
}

extension ScanResult {
    /// Everything needed to scan one folder of this tree again, away from the main thread.
    struct Rescan: Sendable {
        fileprivate let path: String
        fileprivate let insidePackage: Bool
        fileprivate let countedElsewhere: [FileKey: Node]

        func run(options: ScanOptions = ScanOptions()) throws -> ScanResult {
            try DiskScanner(options: options).scan(path, insidePackage: insidePackage, alreadyCounted: countedElsewhere)
        }
    }

    func prepareRescan(of node: Node) -> Rescan {
        return Rescan(path: node.scanPath,
                      insidePackage: node.isPackage || node.traits.contains(.insidePackage),
                      countedElsewhere: links.filter { $0.value.isInside(root) && !$0.value.isInside(node) })
    }

    /// Puts the outcome of a rescan into the tree. `node` must be the folder it was prepared for.
    mutating func apply(_ fresh: ScanResult, to node: Node) {
        let freshRoot = fresh.root
        links = fresh.links.mapValues { $0 === freshRoot ? node : $0 }
        node.replaceContents(with: freshRoot)
        refreshSynthetic()
    }

    mutating func refreshSynthetic() {
        guard usage != nil, let now = VolumeUsage.read(root.name) else { return }
        usage = now
        DiskScanner.setSynthetic(in: root, usage: now)
        overcount = max(0, root.children.reduce(root.smallAllocated) { $0 + ($1.isSynthetic ? 0 : $1.allocated) } - now.volumeUsed)
    }
}
