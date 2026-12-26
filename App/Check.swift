import Foundation

/// `<app> --check FOLDER` scans one folder without a window, prints what it found as JSON and quits.
/// It only reads names, sizes and dates, and changes nothing. Exits with 1 when something went wrong.
enum Check {
    private struct Report: Encodable {
        var ok = false
        var problem: String?
        var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        var architecture = Check.architecture
        var macOS = ProcessInfo.processInfo.operatingSystemVersionString
        var processors = ProcessInfo.processInfo.activeProcessorCount
        var bytesOnDisk: Int64 = 0
        var files = 0
        var folders = 0
        var notReadable = 0
        /// Whether the app thinks that it has Full Disk Access. macOS counts it as given to the program that started this one.
        var fullDiskAccess = FullDiskAccess.isGranted
        var seconds = 0.0
        var kinds: [String: Int64] = [:]
    }
    #if arch(arm64)
    private static let architecture = "arm64"
    #else
    private static let architecture = "x86_64"
    #endif

    static func runIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        guard let at = arguments.firstIndex(of: "--check") else { return false }
        var report = Report()
        do {
            guard at + 1 < arguments.count else { throw ScanError.notReadable(EINVAL) }
            var options = ScanOptions()
            options.topFinds = 0
            if !report.fullDiskAccess { options.skip = .guarded(home: NSHomeDirectory()) }
            let result = try DiskScanner(options: options).scan(DiskScanner.chosenFolder(arguments[at + 1]))
            report.bytesOnDisk = result.root.allocated
            report.files = result.progress.files
            report.folders = result.progress.folders
            report.notReadable = result.progress.unreadable
            report.seconds = result.progress.elapsed
            for kind in FileKind.allCases where result.root.bytes(of: kind) > 0 { report.kinds["\(kind)"] = result.root.bytes(of: kind) }
            if result.root.allocated != result.progress.bytes { report.problem = "The totals don't add up." }
            if let failure = result.failures.keys.min() { report.problem = "Some folders couldn't be read: " + String(cString: strerror(failure)) }
        } catch ScanError.notReadable(let code) {
            report.problem = "Can't read that folder: " + String(cString: strerror(code))
        } catch { report.problem = "\(error)" }
        report.ok = report.problem == nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print((try? encoder.encode(report)).map { String(decoding: $0, as: UTF8.self) } ?? "{\"ok\": false}")
        if !report.ok { exit(1) }
        return true
    }
}
