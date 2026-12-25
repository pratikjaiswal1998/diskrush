#if DEBUG || REPORTS
import AppKit
import QuartzCore

/// `<app> --zoom-report` scans the home folder, zooms in and out of its heaviest folders by itself and prints how
/// long the app kept the screen waiting. It sees the app's own work per frame, not the system's drawing of it.
/// It prints no names, and changes nothing.
@MainActor
final class ZoomReport: NSObject {
    private let model: AppModel
    private var stamps: [CFTimeInterval] = []
    private var link: CADisplayLink?

    init(model: AppModel) { self.model = model }

    /// Seconds since macOS created this process.
    private static var age: Double {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return -1 }
        let start = info.kp_proc.p_starttime
        return Date().timeIntervalSince1970 - Double(start.tv_sec) - Double(start.tv_usec) / 1e6
    }

    /// `<app> --launch-report` prints how long the window and a scan of the home folder took.
    private static func launch(_ model: AppModel) async {
        var window: Double?
        while window == nil, age < 4 {
            if Backdrop.window?.occlusionState.contains(.visible) == true { window = age } else { try? await Task.sleep(for: .milliseconds(5)) }
        }
        let start = CACurrentMediaTime()
        model.scan(NSHomeDirectory())
        while model.screen != .map, CACurrentMediaTime() - start < 40 { try? await Task.sleep(for: .milliseconds(5)) }
        func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) + " s" }
        print("window \(window.map(text) ?? "none"), scan to map \(text(CACurrentMediaTime() - start)), in front \(NSApp.isActive)")
    }

    static func startIfAsked(_ model: AppModel) {
        if CommandLine.arguments.contains("--launch-report") { Task { @MainActor in await launch(model); exit(0) }; return }
        guard CommandLine.arguments.contains("--zoom-report") else { return }
        let report = ZoomReport(model: model)
        Task { @MainActor in await report.run(); exit(0) }
    }

    @objc private func tick(_ link: CADisplayLink) { stamps.append(CACurrentMediaTime()) }

    private func find(_ view: NSView?) -> StageNSView? {
        guard let view else { return nil }
        return view as? StageNSView ?? view.subviews.lazy.compactMap { self.find($0) }.first
    }

    private func run() async {
        try? await Task.sleep(for: .seconds(1))
        let began = CACurrentMediaTime()
        model.scan(NSHomeDirectory())
        let limit = ContinuousClock.now + .seconds(20)
        while model.screen != .map, .now < limit { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .seconds(1.5))
        guard model.screen == .map, let stage = find(Backdrop.window?.contentView), let screen = Backdrop.window?.screen else { print("windows \(NSApp.windows.map { "\(type(of: $0)) visible \($0.isVisible) \($0.frame.size)" }), policy \(NSApp.activationPolicy().rawValue), active \(NSApp.isActive), hidden \(NSApp.isHidden)"); print("no map to measure: screen \(model.screen), window \(Backdrop.window != nil), stage \(find(Backdrop.window?.contentView) != nil), display \(Backdrop.window?.screen != nil)"); return }
        print("screen \(screen.maximumFramesPerSecond) Hz, window visible \(Backdrop.window?.occlusionState.contains(.visible) ?? false), \(stage.shownIDs.count) orbs at the top, scan took \(ms(model.progress.elapsed * 1000)), map after \(ms((CACurrentMediaTime() - began) * 1000 - 1500))")
        let link = stage.displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 240, preferred: 240)
        link.add(to: .main, forMode: .common)
        self.link = link
        var all: [Double] = [], firsts: [Double] = [], number = 0
        for round in 1...2 {
            for item in model.visibleItems.filter(\.isFolder).prefix(5) {
                for goingIn in [true, false] {
                    number += 1
                    stamps = []
                    let start = CACurrentMediaTime()
                    if goingIn { model.open(item.id) } else { model.goUp() }
                    try? await Task.sleep(for: .seconds(0.9))
                    guard stamps.count > 3 else { print("no frames"); continue }
                    let gaps = zip(stamps.dropFirst(), stamps).map { ($0 - $1) * 1000 }
                    let during = zip(stamps, gaps).filter { $0.0 - start < 0.8 }.map(\.1)
                    // The change itself is made before or between the first frames.
                    let first = max((stamps[0] - start) * 1000, during.prefix(6).max() ?? 0)
                    all += during.dropFirst(6)
                    firsts.append(first)
                    print("round \(round) zoom \(number) \(goingIn ? "in " : "out") orbs \(stage.shownIDs.count) start \(ms(first)) then longest \(ms(during.dropFirst(6).max() ?? 0)) frames \(during.count)")
                }
            }
        }
        link.invalidate()
        all.sort(); firsts.sort()
        guard !all.isEmpty else { return }
        print("start: median \(ms(firsts[firsts.count / 2])) worst \(ms(firsts.last!))")
        print("while moving: median \(ms(all[all.count / 2])) 99th \(ms(all[all.count * 99 / 100])) worst \(ms(all.last!)), over 8 ms: \(all.count { $0 > 8 }) of \(all.count)")
    }
    private func ms(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + " ms" }
}
#endif
