#if DEBUG || REPORTS
import AppKit
import Darwin

/// `<app> --engine-report [--path P] [--workers N] [--buffer KB] [--clones]` scans, prints numbers and quits.
enum EngineReport {
    static func runIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        if let at = arguments.firstIndex(of: "--icon"), at + 1 < arguments.count { MainActor.assumeIsolated { icons(URL(filePath: arguments[at + 1])) }; return true }
        if arguments.contains("--packing-report") { packing(); return true }
        guard arguments.contains("--engine-report") else { return false }
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        var options = ScanOptions()
        if let n = value("--workers").flatMap(Int.init) { options.workers = n }
        if let n = value("--buffer").flatMap(Int.init) { options.bufferSize = n * 1024 }
        options.measureClones = arguments.contains("--clones")
        let access = FullDiskAccess.isGranted
        if !access { options.skip = .guarded(home: NSHomeDirectory()) }
        do {
            let scanner = DiskScanner(options: options)
            let result = if let path = value("--path") { try scanner.scan(path) } else { try scanner.scanDisk() }
            let p = result.progress
            var nodes = 0
            result.root.visit { _ in nodes += 1; return true }
            print("workers=\(options.workers) buffer=\(options.bufferSize / 1024)K seconds=\(p.elapsed.formatted(.number.precision(.fractionLength(2)))) files=\(p.files) folders=\(p.folders) filesPerSecond=\(Int(Double(p.files) / max(p.elapsed, 0.001))) unreadable=\(p.unreadable) vanished=\(result.vanished) failures=\(result.failures) nodes=\(nodes) peakMB=\(peakFootprint() >> 20) fullDiskAccess=\(access)")
            guard arguments.contains("--details") else { return true }
            print("counted=\(p.bytes) used=\(result.usage?.volumeUsed ?? 0) overcount=\(result.overcount) links=\(result.links.count) rootTotal=\(result.root.allocated) containerUsed=\(result.usage?.containerUsed ?? 0)")
            if options.measureClones { print("cloneFiles=\(result.clones.files) cloneDoubleCounted=\(result.clones.doubleCounted)") }
            for kind in FileKind.allCases { print("  \(kind): \(result.root.bytes(of: kind))") }
            for child in result.root.children.prefix(12) { print("  \(child.allocated)\t\(child.name)") }
        } catch { print("failed: \(error)") }
        return true
    }

    /// `<app> --icon FOLDER` draws the app icon in every size the asset catalog needs.
    @MainActor private static func icons(_ folder: URL) {
        for pixels in [16, 32, 64, 128, 256, 512, 1024] {
            guard let image = OrbArt.icon(pixels: pixels), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            do { try png.write(to: folder.appending(path: "icon\(pixels).png")) } catch { print(error) }
        }
    }

    private static func packing() {
        for count in [28, 40] {
            let sizes = (0..<count).map { Int64(1e11 * pow(0.8, Double($0))) }
            let times = (0..<50).map { _ in ContinuousClock().measure { _ = Packing.stage(sizes, in: CGSize(width: 900, height: 760)) } }.sorted()
            print("orbs=\(count) median=\(times[25] / .milliseconds(1)) ms slowest=\(times[49] / .milliseconds(1)) ms")
        }
    }

    private static func peakFootprint() -> UInt64 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info.ri_lifetime_max_phys_footprint : 0
    }
}
#endif
