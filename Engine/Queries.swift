import CoreServices
import Darwin
import Foundation

struct BiggestQuery: Sendable, Equatable {
    var limit = 500
    var minimumSize: Int64 = 50 << 20
    /// Empty means every kind.
    var kinds: Set<FileKind> = []
    /// Only items last changed before this moment.
    var notModifiedSince: Date?
    var nameContains = ""

    /// Largest first. A package counts as one item and its contents are not listed.
    func run(on root: Node) -> [Node] {
        var hits: [Node] = []
        let cutoff = notModifiedSince.map { Int64($0.timeIntervalSince1970) }
        root.visit { node in
            guard !node.isSynthetic, node.allocated >= minimumSize else { return false }
            guard node === root || !node.isDirectory || node.isPackage else { return true }
            if node === root { return true }
            if (kinds.isEmpty || kinds.contains(node.dominantKind)), cutoff.map({ node.modified < $0 }) ?? true,
               nameContains.isEmpty || node.name.localizedStandardContains(nameContains) { hits.append(node) }
            return false
        }
        hits.sort { $0.allocated > $1.allocated }
        return Array(hits.prefix(limit))
    }
}

/// A file under 1 MB. Not kept in the tree, listed again when its folder is opened.
struct SmallFile: Sendable, Identifiable {
    let name: String
    let key: FileKey
    let allocated: Int64
    let logical: Int64
    let modified: Date
    let flags: UInt32
    let kind: FileKind
    var id: String { name }

    /// One pass over the folder, largest first. A file with several names has its size on the one that the
    /// scan counted, and nothing on the others, so that the list adds up to the folder's total.
    static func list(in folder: String, links: [FileKey: Node] = [:], holder: Node? = nil) throws -> [SmallFile] {
        guard ScanPolicy.apply() else { throw ScanError.downloadProtectionFailed }
        let fd = DirectoryOpener.open(folder)
        guard fd >= 0 else { throw ScanError.notReadable(-fd) }
        defer { close(fd) }
        let context = KindRules.context(forPath: folder)
        var files: [SmallFile] = [], seen: Set<FileKey> = []
        let status = BulkReader(bufferSize: 128 * 1024).read(fd) { entry in
            guard entry.error == 0, entry.type != .directory, entry.allocatedSize < ScanOptions.listedFileSize else { return }
            let key = FileKey(device: entry.hasDevice ? entry.device : holder?.device ?? 0, fileID: entry.fileID)
            var counts = true
            if entry.linkCount > 1, entry.type == .file {
                if let counted = links[key], counted !== holder { counts = false }
                if !seen.insert(key).inserted { counts = false }
            }
            files.append(SmallFile(
                name: entry.name, key: key,
                allocated: counts ? entry.allocatedSize : 0, logical: counts ? entry.logicalSize : 0,
                modified: Date(timeIntervalSince1970: TimeInterval(entry.modified)), flags: entry.flags,
                kind: KindRules.kind(extension: KindRules.packedExtension(entry.nameBytes), size: entry.allocatedSize, context: context)))
        }
        guard status == 0 else { throw ScanError.notReadable(status) }
        return files.sorted { $0.allocated > $1.allocated }
    }
}

enum LastOpened {
    /// When Spotlight last saw the item opened. Slow, so ask off the main thread and only for visible rows.
    static func date(path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
    @concurrent static func date(path: String, orModified modified: Date) async -> Date { date(path: path) ?? modified }
}
