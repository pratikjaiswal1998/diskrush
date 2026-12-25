import Foundation

struct FileKey: Hashable, Sendable {
    var device: Int32
    var fileID: UInt64
}

/// A folder, a package, a file of 1 MB or more, or a synthetic item such as "macOS".
/// Smaller files exist only as a count and a sum on their folder.
///
/// Thread safety: during a scan a node is written only by the worker that lists it, and the worker pool's
/// lock orders the hand-over between workers. Once the scan has finished, the tree belongs to whoever
/// holds the ScanResult; the app only touches it on the main actor.
final class Node: @unchecked Sendable {
    struct Traits: OptionSet, Sendable {
        let rawValue: UInt16
        static let directory = Traits(rawValue: 1 << 0)
        static let package = Traits(rawValue: 1 << 1)
        static let unreadable = Traits(rawValue: 1 << 2)
        static let dataless = Traits(rawValue: 1 << 3)
        static let mountPoint = Traits(rawValue: 1 << 4)
        static let gitRepository = Traits(rawValue: 1 << 5)
        /// "macOS" and "Hidden or not readable": not a real path.
        static let synthetic = Traits(rawValue: 1 << 6)
        static let insidePackage = Traits(rawValue: 1 << 7)
        // Rolled up from the contents:
        static let containsLocked = Traits(rawValue: 1 << 8)
        static let containsRepository = Traits(rawValue: 1 << 9)
        /// A small file directly in this folder is locked. Kept so that sums can be redone.
        static let smallFileLocked = Traits(rawValue: 1 << 10)
    }

    /// Changes only when macOS gives an item another name in the Trash.
    var name: String
    /// Not counted. A folder clears this on its children before it goes away, see `deinit`.
    unowned(unsafe) var parent: Node?
    var children: [Node] = []
    var traits: Traits
    var flags: UInt32 = 0
    var device: Int32 = 0
    var fileID: UInt64 = 0
    var modified: Int64 = 0
    var accessed: Int64 = 0

    /// Totals for everything below, in bytes on disk and in logical bytes.
    var allocated: Int64 = 0
    var logical: Int64 = 0
    var fileCount: Int = 0
    var kindBytes = KindBytes()

    /// Files under 1 MB that sit directly in this folder.
    var smallCount: Int = 0
    var smallAllocated: Int64 = 0
    var smallLogical: Int64 = 0
    /// The same small files by kind.
    var smallKindBytes = KindBytes()

    init(name: String, parent: Node?, traits: Traits) {
        self.name = name
        self.parent = parent
        self.traits = traits
    }

    /// Lets go of the tree step by step: the hard link table or a selection may still hold something
    /// below, and a very deep tree must not overflow the stack.
    deinit {
        guard !children.isEmpty else { return }
        var stack = children
        children = []
        for child in stack { child.parent = nil }
        while var node = stack.popLast() {
            guard !node.children.isEmpty, isKnownUniquelyReferenced(&node) else { continue }
            for child in node.children { child.parent = nil }
            stack.append(contentsOf: node.children)
            node.children = []
        }
    }

    var isDirectory: Bool { traits.contains(.directory) }
    var isPackage: Bool { traits.contains(.package) }
    var isSynthetic: Bool { traits.contains(.synthetic) }
    var key: FileKey { FileKey(device: device, fileID: fileID) }
    var modificationDate: Date { Date(timeIntervalSince1970: TimeInterval(modified)) }

    var dominantKind: FileKind {
        var best = FileKind.other
        var bytes: Int64 = 0
        for kind in FileKind.allCases where kindBytes[Int(kind.rawValue)] > bytes {
            bytes = kindBytes[Int(kind.rawValue)]
            best = kind
        }
        return best
    }
    func bytes(of kind: FileKind) -> Int64 { kindBytes[Int(kind.rawValue)] }

    /// Path as scanned. The root's name is its full path.
    var scanPath: String {
        var parts: [String] = []
        var node: Node = self
        while let up = node.parent { parts.append(node.name); node = up }
        if parts.isEmpty { return node.name }
        let base = node.name == "/" ? "" : node.name
        return base + "/" + parts.reversed().joined(separator: "/")
    }

    func isInside(_ other: Node) -> Bool {
        var node: Node? = self
        while let current = node { if current === other { return true }; node = current.parent }
        return false
    }

    /// Redoes this folder's totals from its children and its own small files.
    func resum() {
        guard isDirectory else { return }
        var allocated = smallAllocated, logical = smallLogical, count = smallCount
        var kinds = smallKindBytes
        var bits = traits.subtracting([.containsLocked, .containsRepository])
        if !bits.isDisjoint(with: [.smallFileLocked, .mountPoint]) || flags & StatFlag.systemLocked != 0 { bits.insert(.containsLocked) }
        if bits.contains(.gitRepository) { bits.insert(.containsRepository) }
        for child in children {
            allocated += child.allocated
            logical += child.logical
            count += child.fileCount
            for i in 0..<FileKind.count { kinds[i] += child.kindBytes[i] }
            bits.formUnion(child.traits.intersection([.containsLocked, .containsRepository]))
        }
        self.allocated = allocated
        self.logical = logical
        fileCount = count
        kindBytes = kinds
        traits = bits
        children.sort { $0.allocated > $1.allocated }
    }

    /// Adds up a whole freshly scanned tree. Iterative, so a very deep tree can't overflow the stack.
    func resumTree() {
        var order: [Node] = []
        var stack = [self]
        while let node = stack.popLast() {
            guard node.isDirectory else { continue }
            order.append(node)
            stack.append(contentsOf: node.children)
        }
        for node in order.reversed() { node.resum() }
    }

    private func resumUpwards() {
        var node: Node? = self
        while let current = node { current.resum(); node = current.parent }
    }

    /// Takes this item out of the tree and updates every folder above it.
    func detach() {
        guard let up = parent else { return }
        up.children.removeAll { $0 === self }
        parent = nil
        up.resumUpwards()
    }

    /// Puts an item (back) into a folder and updates every folder above it.
    func attach(_ child: Node) {
        precondition(child.parent == nil && isDirectory)
        child.parent = self
        children.append(child)
        resumUpwards()
    }

    /// Adds (sign 1) or takes away (sign -1) one of this folder's small files.
    func adjustSmall(allocated: Int64, logical: Int64, kind: FileKind, sign: Int64) {
        smallCount += Int(sign)
        smallAllocated += sign * allocated
        smallLogical += sign * logical
        smallKindBytes[Int(kind.rawValue)] += sign * allocated
        resumUpwards()
    }

    /// Takes over the contents of a fresh scan of this same folder.
    func replaceContents(with fresh: Node) {
        for child in children { child.parent = nil }
        children = fresh.children
        for child in children { child.parent = self }
        fresh.children = []
        smallCount = fresh.smallCount
        smallAllocated = fresh.smallAllocated
        smallLogical = fresh.smallLogical
        smallKindBytes = fresh.smallKindBytes
        let own: Traits = [.unreadable, .gitRepository, .smallFileLocked]
        traits = traits.subtracting(own).union(fresh.traits.intersection(own))
        flags = fresh.flags
        device = fresh.device
        fileID = fresh.fileID
        modified = fresh.modified
        resumUpwards()
    }

    /// Visits folders and listed files below this node. Return false to skip an item's contents.
    func visit(_ body: (Node) -> Bool) {
        var stack = [self]
        while let node = stack.popLast() {
            if body(node) { stack.append(contentsOf: node.children) }
        }
    }
}
