import Darwin
import Foundation

struct VolumeUsage: Sendable, Equatable {
    /// Whole APFS container, shared by macOS and your data.
    var containerTotal: Int64
    var containerFree: Int64
    /// Used by the volume that holds the path.
    var volumeUsed: Int64

    var containerUsed: Int64 { containerTotal - containerFree }
    /// System, Preboot, Recovery, VM and Update volumes, plus APFS's own bookkeeping.
    var outsideVolume: Int64 { max(0, containerUsed - volumeUsed) }

    static func read(_ path: String) -> VolumeUsage? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        let block = Int64(fs.f_bsize)
        let total = Int64(fs.f_blocks) * block, free = Int64(fs.f_bfree) * block
        let mount = withUnsafeBytes(of: &fs.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var list = attrlist()
        list.bitmapcount = 5
        list.volattr = 0x8000_0000 /* ATTR_VOL_INFO */ | 0x0080_0000 /* ATTR_VOL_SPACEUSED */
        var reply = [UInt8](repeating: 0, count: 32)
        let status = getattrlist(mount, &list, &reply, reply.count, 0)
        let used = status == 0 ? reply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) } : total - free
        return VolumeUsage(containerTotal: total, containerFree: free, volumeUsed: used)
    }
}

/// The Data volume shows up twice: at /System/Volumes/Data and, through firmlinks, at /Users and so on.
/// Scans use the first form, people and file operations use the second.
struct PathMapper: Sendable {
    static let dataVolume = "/System/Volumes/Data"
    let firmlinks: [String]

    static let shared = PathMapper(firmlinks: load())

    private static func load() -> [String] {
        let text = (try? String(contentsOfFile: "/usr/share/firmlinks", encoding: .utf8)) ?? ""
        let links = text.split(separator: "\n").compactMap { $0.split(separator: "\t").first.map(String.init) }
        return links.isEmpty ? ["/Applications", "/Library", "/Users", "/Volumes", "/cores", "/opt", "/private", "/usr/local"] : links
    }

    /// Paths on the Data volume that no firmlink exposes keep their long form.
    func display(_ path: String) -> String {
        guard path.hasPrefix(Self.dataVolume) else { return path }
        let rest = String(path.dropFirst(Self.dataVolume.count))
        if rest.isEmpty { return "/" }
        guard rest.hasPrefix("/") else { return path }
        return firmlinks.contains { rest == $0 || rest.hasPrefix($0 + "/") } ? rest : path
    }
}
