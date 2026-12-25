import Darwin
import Foundation

/// One selected item, as it was when it was scanned.
struct TrashCandidate: Sendable {
    let path: String
    let key: FileKey
    let facts: ItemFacts
}

enum TrashFailure: Error, Equatable, Sendable {
    case missing
    case changed
    case protected(String)
    case notAllowed
    case nameTaken
    case other(String)

    var explanation: String {
        switch self {
        case .missing: "It isn’t there any more."
        case .changed: "It was replaced by something else since the scan."
        case .protected(let why): why
        case .notAllowed: "macOS didn’t allow it."
        case .nameTaken: "Something with the same name is there now."
        case .other(let message): message
        }
    }
}

struct TrashedItem: Sendable, Equatable {
    let originalPath: String
    let trashURL: URL
    let key: FileKey
}

struct TrashOutcome: Sendable {
    let path: String
    let result: Result<TrashedItem, TrashFailure>
}

/// The only place in the app that moves files. It can move to the Trash and back, and has no way to delete.
struct TrashService: Sendable {
    let rules: ProtectionRules

    /// Leaves out anything that sits inside another selected item.
    static func withoutNested(_ items: [TrashCandidate]) -> [TrashCandidate] {
        let sorted = items.map { ($0, $0.path.split(separator: "/")) }.sorted { $0.1.count < $1.1.count }
        var kept: [TrashCandidate] = []
        var seen: Set<[Substring]> = []
        for (item, parts) in sorted {
            let nested = (0...parts.count).contains { seen.contains(Array(parts.prefix($0))) }
            if nested { continue }
            seen.insert(parts)
            kept.append(item)
        }
        return kept
    }

    /// Blocks while files move, so call it off the main thread.
    func moveToTrash(_ items: [TrashCandidate]) -> [TrashOutcome] {
        Self.withoutNested(items).map { item in TrashOutcome(path: item.path, result: move(item)) }
    }

    private func move(_ item: TrashCandidate) -> Result<TrashedItem, TrashFailure> {
        guard let path = ProtectionRules.resolvedPath(item.path) else { return .failure(.missing) }
        // Protection first, so that a locked item is refused as such whatever else is wrong with it.
        let verdict = rules.verdictOnDisk(path: item.path, resolved: path, facts: item.facts)
        if verdict.level == .locked { return .failure(.protected(verdict.reason)) }
        guard let now = Self.identity(path) else { return .failure(.missing) }
        guard now == item.key else { return .failure(.changed) }
        do {
            var landed: NSURL?
            try FileManager.default.trashItem(at: URL(filePath: path), resultingItemURL: &landed)
            guard let landed = landed as URL? else { return .failure(.other("It moved, but macOS didn’t say where to.")) }
            // If something was swapped in at the last moment, that is what moved. It goes straight back.
            let there = landed.path(percentEncoded: false)
            if let moved = Self.identity(there), moved != item.key {
                if renamex_np(there, path, UInt32(RENAME_EXCL)) == 0 { return .failure(.changed) }
                return .success(TrashedItem(originalPath: path, trashURL: landed, key: moved))
            }
            return .success(TrashedItem(originalPath: path, trashURL: landed, key: item.key))
        } catch { return .failure(Self.explain(error)) }
    }

    /// Moves items back to where they were. Never replaces something that is there now: the rename
    /// itself fails if the name is taken.
    func putBack(_ items: [TrashedItem]) -> [TrashOutcome] {
        items.map { item in
            let from = item.trashURL.path(percentEncoded: false)
            errno = 0
            let found = Self.identity(from), trouble = errno
            guard let now = found else {
                return TrashOutcome(path: item.originalPath, result: .failure(trouble == EPERM || trouble == EACCES ? .notAllowed : .missing))
            }
            guard now == item.key else { return TrashOutcome(path: item.originalPath, result: .failure(.changed)) }
            // The original path had no links in it. If it leads elsewhere now, a folder above was swapped.
            guard let target = ProtectionRules.resolvedPath(item.originalPath) else {
                return TrashOutcome(path: item.originalPath, result: .failure(.other("The folder it was in is gone.")))
            }
            guard target == item.originalPath else {
                return TrashOutcome(path: item.originalPath, result: .failure(.other("The folder it was in leads somewhere else now.")))
            }
            if renamex_np(from, item.originalPath, UInt32(RENAME_EXCL)) == 0 {
                return TrashOutcome(path: item.originalPath, result: .success(item))
            }
            let failure: TrashFailure = switch errno {
            case EEXIST, ENOTEMPTY: .nameTaken
            case EPERM, EACCES: .notAllowed
            case ENOENT: .other("The folder it was in is gone.")
            default: .other(String(cString: strerror(errno)))
            }
            return TrashOutcome(path: item.originalPath, result: .failure(failure))
        }
    }

    static func identity(_ path: String) -> FileKey? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return FileKey(device: info.st_dev, fileID: info.st_ino)
    }

    private static func explain(_ error: Error) -> TrashFailure {
        let code = (error as? CocoaError)?.code
        if code == .fileNoSuchFile { return .missing }
        if code == .fileWriteNoPermission || code == .fileReadNoPermission { return .notAllowed }
        return .other(error.localizedDescription)
    }
}
