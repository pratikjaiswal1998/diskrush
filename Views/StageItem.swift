import Foundation

enum ItemID: Hashable, Sendable {
    case node(ObjectIdentifier)
    case small(ObjectIdentifier, String)
    /// The "N smaller items" of a folder, starting at an offset in its list. The little orb that stands
    /// for them inside a folder has offset -1, because the real one isn't known until it is opened.
    case rest(ObjectIdentifier, Int)
}

/// One place to look at: a folder, or the tail of a folder's list from an offset on.
struct Level: Hashable {
    let node: Node
    var offset = 0
    static func == (a: Level, b: Level) -> Bool { a.node === b.node && a.offset == b.offset }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(node)); hasher.combine(offset) }
}

/// An orb and its row.
struct StageItem: Identifiable {
    enum Source {
        case node(Node)
        case small(SmallFile, Node)
        case rest(Level, count: Int)
    }
    /// A little orb inside a folder. A folder in there brings its own contents, one level deep.
    struct Mini {
        let id: ItemID
        let kind: FileKind
        let size: Int64
        var isFolder = false
        var inside: [Mini] = []
        func contains(_ legend: FileKind) -> Bool { inside.isEmpty ? kind.legendKind == legend : inside.contains { $0.contains(legend) } }
    }

    let id: ItemID
    let source: Source
    let name: String
    let size: Int64
    let kind: FileKind
    let kindBytes: [Int64]
    let minis: [Mini]
    let verdict: Verdict

    var node: Node? { if case .node(let node) = source { node } else { nil } }
    var isRest: Bool { if case .rest = source { true } else { false } }
    /// Drawn as glass with its contents inside.
    var isFolder: Bool { node.map { $0.isDirectory && !$0.isPackage } ?? false }
    func contains(_ legend: FileKind) -> Bool { isFolder ? minis.contains { $0.contains(legend) } : kind.legendKind == legend }
    var labelStyle: OrbLabel.Style {
        switch source {
        case .rest(_, let count): .rest(count: count)
        case .small: .file
        case .node(let node): node.isPackage ? .package : isFolder || node.isSynthetic ? .folder : .file
        }
    }
    /// A click goes inside. Packages open only through "Show Package Contents".
    var opensOnClick: Bool { isRest || (isFolder && canLookInside) }
    var canLookInside: Bool {
        guard let node, node.isDirectory else { return isRest }
        return node.traits.isDisjoint(with: [.unreadable, .mountPoint, .dataless])
    }
    var isSelectable: Bool { !isRest && verdict.level != .locked }
    var modified: Date? {
        switch source {
        case .node(let node): node.isSynthetic ? nil : node.modificationDate
        case .small(let file, _): file.modified
        case .rest: nil
        }
    }
    var isHidden: Bool { node?.isSynthetic == true && name == DiskScanner.hiddenName }

    var detail: String {
        switch source {
        case .rest: return "Too small to show one by one"
        case .small: return kind.title
        case .node(let node):
            if isHidden { return "What \(AppInfo.name) can’t open" }
            if node.isSynthetic { return "The system itself" }
            if node.traits.contains(.unreadable) { return "Can’t look inside" }
            if node.traits.contains(.mountPoint) { return "A separate disk, not counted" }
            if node.traits.contains(.dataless) { return "Stored in the cloud" }
            if node.isPackage { return node.dominantKind == .app ? "App" : node.dominantKind.title }
            if node.isDirectory { return node.fileCount == 1 ? "1 item" : "\(node.fileCount.formatted()) items" }
            return kind.title
        }
    }
}

extension Int64 {
    /// "398.8 GB", as Finder counts.
    /// One decimal for gigabytes, two for terabytes, none below: enough to compare, short enough to scan.
    var bytes: String {
        let places = self >= 999_950_000_000 ? 2 : self >= 999_500_000 ? 1 : 0
        let (value, unit): (Double, String) = switch self {
        case 999_950_000_000...: (Double(self) / 1e12, "TB")
        case 999_500_000...: (Double(self) / 1e9, "GB")
        case 999_500...: (Double(self) / 1e6, "MB")
        case 1000...: (Double(self) / 1e3, "KB")
        default: (Double(self), "bytes")
        }
        return value.formatted(.number.precision(.fractionLength(0...places))) + " " + unit
    }
    /// Whole gigabytes from 10 GB up, for tight places.
    var shortBytes: String { self >= 9_950_000_000 && self < 999_950_000_000 ? (Double(self) / 1e9).formatted(.number.precision(.fractionLength(0))) + " GB" : bytes }
}
