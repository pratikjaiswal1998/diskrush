import Darwin

/// One directory entry, decoded from a getattrlistbulk buffer.
/// `nameBytes` points into the reader's buffer and is only valid inside the callback.
struct BulkEntry {
    enum ObjectType { case file, directory, symlink, other }
    var nameBytes = UnsafeRawBufferPointer(start: nil, count: 0)
    var error: UInt32 = 0
    var device: Int32 = 0
    var hasDevice = false
    var type: ObjectType = .other
    var modified: Int64 = 0
    var accessed: Int64 = 0
    var flags: UInt32 = 0
    var fileID: UInt64 = 0
    var mountStatus: UInt32 = 0
    var linkCount: UInt32 = 1
    var logicalSize: Int64 = 0
    var allocatedSize: Int64 = 0
    var privateSize: Int64 = 0
    var cloneID: UInt64 = 0
    var extendedFlags: UInt64 = 0
    var cloneCount: UInt32 = 0

    var name: String { String(decoding: nameBytes, as: UTF8.self) }
}

enum StatFlag {
    static let immutable: UInt32 = 0x0002_0000
    static let restricted: UInt32 = 0x0008_0000
    static let noUnlink: UInt32 = 0x0010_0000
    static let dataless: UInt32 = 0x4000_0000
    /// A folder of the Data volume that shows up inside the system volume, such as /Users.
    static let firmlink: UInt32 = 0x0080_0000
    /// Anything the system itself refuses to let go of.
    static let systemLocked = immutable | restricted | noUnlink
}

/// Reads one directory at a time. Each worker thread owns one reader and its buffer.
final class BulkReader {
    static let minimumBufferSize = 64 * 1024

    private enum Common {
        static let name: UInt32 = 0x1, device: UInt32 = 0x2, type: UInt32 = 0x8
        static let modified: UInt32 = 0x400, accessed: UInt32 = 0x1000, flags: UInt32 = 0x4_0000
        static let fileID: UInt32 = 0x0200_0000, error: UInt32 = 0x2000_0000, returned: UInt32 = 0x8000_0000
        static let all = returned | name | error | device | type | modified | accessed | flags | fileID
    }
    private enum Dir { static let mountStatus: UInt32 = 0x4 }
    private enum File {
        static let links: UInt32 = 0x1, total: UInt32 = 0x2, allocated: UInt32 = 0x4
        static let all = links | total | allocated
    }
    private enum Extended {
        static let privateSize: UInt32 = 0x8, cloneID: UInt32 = 0x100, flags: UInt32 = 0x200, cloneCount: UInt32 = 0x1000
        static let all = privateSize | cloneID | flags | cloneCount
    }
    static let optionExtended: UInt64 = 0x20

    private let buffer: UnsafeMutableRawPointer
    private let size: Int
    private let wantsClones: Bool

    init(bufferSize: Int, clones: Bool = false) {
        size = max(bufferSize, Self.minimumBufferSize)
        buffer = .allocate(byteCount: size, alignment: 16)
        wantsClones = clones
    }
    deinit { buffer.deallocate() }

    /// Calls `body` for every entry. Returns 0, or the errno that stopped the listing.
    /// `shouldStop` is asked once per buffer, so that a cancel takes effect in a huge folder too.
    func read(_ fd: Int32, shouldStop: () -> Bool = { false }, _ body: (borrowing BulkEntry) -> Void) -> Int32 {
        var list = attrlist()
        list.bitmapcount = 5
        list.commonattr = Common.all
        list.dirattr = Dir.mountStatus
        list.fileattr = File.all
        if wantsClones { list.forkattr = Extended.all }
        let options = wantsClones ? Self.optionExtended : 0
        while !shouldStop() {
            let count = getattrlistbulk(fd, &list, buffer, size, options)
            if count == 0 { return 0 }
            if count < 0 {
                if errno == EINTR { continue }
                return errno
            }
            var offset = 0
            for _ in 0..<count {
                guard offset + 24 <= size else { return EIO }
                let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                guard length >= 24, offset + length <= size else { return EIO }
                if let entry = Self.parse(UnsafeRawBufferPointer(start: buffer + offset, count: length)) { body(entry) }
                offset += length
            }
        }
        return ECANCELED
    }

    /// Fields the file system did not return are absent from the buffer, so the returned bitmap decides
    /// what gets read. Returns nil for a record that is malformed or has no name.
    static func parse(_ record: UnsafeRawBufferPointer) -> BulkEntry? {
        guard record.count >= 24 else { return nil }
        var entry = BulkEntry()
        let common = record.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
        let dir = record.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
        let file = record.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
        let extended = record.loadUnaligned(fromByteOffset: 20, as: UInt32.self)
        // A field nobody asked for would shift everything after it.
        guard common & Common.returned != 0, common & ~Common.all == 0, record.loadUnaligned(fromByteOffset: 8, as: UInt32.self) == 0,
              dir & ~Dir.mountStatus == 0, file & ~File.all == 0, extended & ~Extended.all == 0 else { return nil }
        var at = 24
        var valid = true
        func take<T: BitwiseCopyable>(_ type: T.Type) -> T? {
            guard at + MemoryLayout<T>.size <= record.count else { valid = false; return nil }
            defer { at += MemoryLayout<T>.size }
            return record.loadUnaligned(fromByteOffset: at, as: T.self)
        }
        if common & Common.error != 0 { entry.error = take(UInt32.self) ?? 0 }
        guard common & Common.name != 0 else { return nil }
        let nameAt = at
        guard let nameOffset = take(Int32.self), let nameLength = take(UInt32.self) else { return nil }
        let start = nameAt + Int(nameOffset)
        guard nameLength > 1, start >= 0, start + Int(nameLength) <= record.count else { return nil }
        entry.nameBytes = UnsafeRawBufferPointer(rebasing: record[start..<(start + Int(nameLength) - 1)])
        if common & Common.device != 0, let v = take(Int32.self) { entry.device = v; entry.hasDevice = true }
        if common & Common.type != 0, let v = take(UInt32.self) {
            entry.type = switch v { case 1: .file; case 2: .directory; case 5: .symlink; default: .other }
        }
        if common & Common.modified != 0 { entry.modified = take(Int64.self) ?? 0; _ = take(Int64.self) }
        if common & Common.accessed != 0 { entry.accessed = take(Int64.self) ?? 0; _ = take(Int64.self) }
        if common & Common.flags != 0 { entry.flags = take(UInt32.self) ?? 0 }
        if common & Common.fileID != 0 { entry.fileID = take(UInt64.self) ?? 0 }
        if dir & Dir.mountStatus != 0 { entry.mountStatus = take(UInt32.self) ?? 0 }
        if file & File.links != 0 { entry.linkCount = take(UInt32.self) ?? 1 }
        if file & File.total != 0 { entry.logicalSize = take(Int64.self) ?? 0 }
        if file & File.allocated != 0 { entry.allocatedSize = take(Int64.self) ?? 0 }
        // Only APFS shares blocks. Elsewhere a file has all of its own to itself.
        entry.privateSize = entry.allocatedSize
        if extended & Extended.privateSize != 0 { entry.privateSize = take(Int64.self) ?? 0 }
        if extended & Extended.cloneID != 0 { entry.cloneID = take(UInt64.self) ?? 0 }
        if extended & Extended.flags != 0 { entry.extendedFlags = take(UInt64.self) ?? 0 }
        if extended & Extended.cloneCount != 0 { entry.cloneCount = take(UInt32.self) ?? 0 }
        return valid ? entry : nil
    }
}

enum DirectoryOpener {
    /// Opens a directory without following a symlink in the last component. Paths longer than
    /// PATH_MAX are opened in steps. Returns the descriptor, or the negated errno.
    static func open(_ path: String) -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        if path.utf8.count < Int(PATH_MAX) - 1 {
            let fd = Darwin.open(path, flags)
            return fd >= 0 ? fd : -errno
        }
        var fd = Darwin.open("/", flags)
        guard fd >= 0 else { return -errno }
        let parts = path.split(separator: "/")
        for (i, part) in parts.enumerated() {
            let next = openat(fd, String(part), i == parts.count - 1 ? flags : flags & ~O_NOFOLLOW)
            let failure = errno
            close(fd)
            guard next >= 0 else { return -failure }
            fd = next
        }
        return fd
    }
}

enum ScanPolicy {
    /// Never download iCloud placeholders and never touch access times. Applies to the whole process.
    /// Returns false when the system refused to turn downloads off; a scan must not run then.
    @discardableResult
    static func apply() -> Bool {
        let materialize = setiopolicy_np(3 /* VFS_MATERIALIZE_DATALESS_FILES */, 0 /* process */, 1 /* off */)
        _ = setiopolicy_np(2 /* VFS_ATIME_UPDATES */, 0, 1 /* off */)
        return materialize == 0
    }
}
