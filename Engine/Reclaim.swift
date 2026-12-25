import Darwin
import Foundation

/// Works out how much space really comes back when items are deleted. Clones share their blocks, and a
/// hard-linked file stays until its last name is gone, so the sizes Finder shows can promise too much.
enum Reclaim {
    /// Nil when it was cancelled. Only reads metadata.
    static func bytes(of items: [TrashCandidate]) -> Int64? {
        guard ScanPolicy.apply() else { return nil }
        let reader = BulkReader(bufferSize: 256 * 1024, clones: true)
        /// What one file on disk holds, whatever number of names it has.
        struct File { let device: Int32, cloneID: UInt64, clones: UInt32, own: Int64, shared: Int64 }
        var total: Int64 = 0
        var links: [FileKey: (found: UInt32, needed: UInt32, file: File)] = [:]
        var clones: [FileKey: (found: UInt32, needed: UInt32, own: Int64, shared: Int64)] = [:]
        var folders: [String] = []
        var singles: [String: [String: UInt64]] = [:]

        func goes(_ file: File) {
            guard file.clones > 1 else { total += file.own + file.shared; return }
            let group = FileKey(device: file.device, fileID: file.cloneID), old = clones[group] ?? (0, 0, 0, 0)
            clones[group] = (old.found + 1, file.clones, old.own + file.own, max(old.shared, file.shared))
        }
        func count(_ entry: borrowing BulkEntry) {
            let isClone = entry.cloneCount > 1
            let file = File(device: entry.device, cloneID: entry.cloneID, clones: entry.cloneCount, own: entry.privateSize,
                            shared: isClone ? max(0, entry.allocatedSize - entry.privateSize) : 0)
            guard entry.linkCount > 1 else { goes(file); return }
            let key = FileKey(device: entry.device, fileID: entry.fileID)
            links[key] = ((links[key]?.found ?? 0) + 1, entry.linkCount, file)
        }
        for item in TrashService.withoutNested(items) {
            if Task.isCancelled { return nil }
            guard let path = ProtectionRules.resolvedPath(item.path) else { continue }
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            if info.st_mode & S_IFMT == S_IFDIR { folders.append(path); continue }
            singles[(path as NSString).deletingLastPathComponent, default: [:]][(path as NSString).lastPathComponent] = item.key.fileID
        }
        // Single files are read through their folder, which gives the same fields.
        for (folder, names) in singles {
            let fd = DirectoryOpener.open(folder)
            guard fd >= 0 else { continue }
            let status = reader.read(fd, shouldStop: { Task.isCancelled }) { if $0.error == 0, names[$0.name] == $0.fileID { count($0) } }
            close(fd)
            if status == ECANCELED { return nil }
        }
        while let folder = folders.popLast() {
            if Task.isCancelled { return nil }
            let fd = DirectoryOpener.open(folder)
            guard fd >= 0 else { continue }
            let status = reader.read(fd, shouldStop: { Task.isCancelled }) { entry in
                guard entry.error == 0 else { return }
                if entry.type == .directory {
                    if entry.mountStatus == 0, entry.flags & StatFlag.dataless == 0 { folders.append(folder + "/" + entry.name) }
                } else { count(entry) }
            }
            close(fd)
            if status == ECANCELED { return nil }
        }
        for link in links.values where link.found >= link.needed { goes(link.file) }
        // A group of clones that goes as a whole gives its shared blocks back once.
        for group in clones.values { total += group.own + (group.found >= group.needed ? group.shared : 0) }
        return total
    }
}
