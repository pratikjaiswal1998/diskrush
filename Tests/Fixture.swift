import Darwin
import Foundation
import Testing

/// A folder in the temp directory. Cleans up after itself, and only itself.
final class Fixture {
    let url: URL
    var path: String { url.path(percentEncoded: false) }

    init() throws {
        let temp = try #require(ProtectionRules.realPath(NSTemporaryDirectory()))
        url = URL(filePath: temp).appending(path: "orbs-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit {
        _ = chmod(path + "/secret", 0o755)
        try? FileManager.default.removeItem(at: url)
    }
    func at(_ relative: String) -> String { path + "/" + relative }

    @discardableResult func folder(_ relative: String) throws -> String {
        try FileManager.default.createDirectory(atPath: at(relative), withIntermediateDirectories: true)
        return at(relative)
    }
    @discardableResult func file(_ relative: String, _ size: Int) throws -> String {
        try FileManager.default.createDirectory(atPath: (at(relative) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var bytes = [UInt8](repeating: 0, count: size)
        for i in stride(from: 0, to: size, by: 512) { bytes[i] = UInt8.random(in: 1...255) }
        try Data(bytes).write(to: URL(filePath: at(relative)))
        return at(relative)
    }
    /// Bytes on disk according to `du`.
    func du(_ relative: String = "") throws -> Int64 {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/du")
        process.arguments = ["-s", at(relative)]
        process.environment = ["BLOCKSIZE": "512"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return try #require(Int64(text.prefix { $0.isNumber })) * 512
    }
    func scan() throws -> ScanResult { try DiskScanner().scan(path) }
}

extension Node {
    func child(_ path: String) -> Node? {
        path.split(separator: "/").reduce(self as Node?) { node, part in node?.children.first { $0.name == part } }
    }
}
let MB = 1 << 20
