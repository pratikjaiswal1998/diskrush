import QuickLook
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var isDropping = false
    /// Starts high: too low, and a small window would grow while it opens.
    @State private var titleBar: CGFloat = 66

    var body: some View {
        ZStack {
            background
            Group {
                switch model.screen {
                case .start: StartView(model: model)
                case .scanning: ScanView(model: model)
                case .map: MapView(model: model)
                case .apps: AppsView(model: model)
                }
            }
            .transition(.opacity)
            .disabled(model.review != nil)
            .accessibilityHidden(model.review != nil)
            if model.review != nil { ReviewView(model: model).transition(.opacity) }
            if isDropping {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.accent, lineWidth: 3).padding(6).allowsHitTesting(false)
            }
        }
        .animation(calm ? Motion.reduced : .easeOut(duration: 0.2), value: model.screen)
        .animation(calm ? Motion.reduced : .easeOut(duration: 0.18), value: model.review != nil)
        .overlay(alignment: .top) { if let message = model.message { MessageBar(text: message) { model.message = nil } } }
        .foregroundStyle(Theme.text)
        .ignoresSafeArea()
        // macOS adds the title bar's height to the smallest height, although this view is under it.
        .frame(minWidth: WindowSize.smallest.width, minHeight: WindowSize.smallest.height - titleBar)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { if $0 > 40 { titleBar = $0 } } // Less is only for a moment, before the toolbar, or in full screen.
        .background(WindowReader())
        .preferredColorScheme(.dark)
        .quickLookPreview($model.previewURL)
        .dropDestination(for: URL.self) { urls, _ in
            guard model.review == nil, !model.apps.isBusy, let folder = urls.first(where: { $0.hasDirectoryPath }) else { return false }
            model.scan(folder.path(percentEncoded: false).trimmedSlash)
            return true
        } isTargeted: { isDropping = $0 }
    }

    private var background: some View {
        GeometryReader { space in
            RadialGradient(colors: [Theme.stage, Theme.base], center: UnitPoint(x: model.screen == .map || model.screen == .apps ? 0.63 : 0.5, y: 0.35), startRadius: 0, endRadius: max(620, space.size.height * 0.72))
        }
        .background(Theme.base)
    }
}

extension String {
    var trimmedSlash: String { count > 1 && hasSuffix("/") ? String(dropLast()) : self }
}

struct MessageBar: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.sand)
            Text(text).font(.system(size: 13, weight: .medium))
            Button("OK", action: close).buttonStyle(QuietButton())
        }
        .padding(.leading, 16).padding(.trailing, 4).frame(height: 44)
        .background(Theme.raised, in: .capsule(style: .circular))
        .outline(Capsule(style: .circular), Theme.hairlineStrong)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .padding(.top, 58)
    }
}

/// Asks for Full Disk Access where something is missing without it, and after Open Settings says what to do there.
struct AccessNote: View {
    let model: AppModel
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.askedForAccess && model.addsAppByHand ? "In Full Disk Access, click + and add \(AppInfo.name). Choose Bypass System Protections. Then open \(AppInfo.name) again." : text)
                .font(.system(size: 12)).foregroundStyle(Theme.sand).fixedSize(horizontal: false, vertical: true)
            if model.askedForAccess { Button("Relaunch \(AppInfo.name)") { model.relaunch() }.buttonStyle(QuietButton(filled: true)) }
            else { Button("Open Settings") { model.openAccessSettings() }.buttonStyle(QuietButton(filled: true)) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: .rect(cornerRadius: 14))
    }
}

struct StartView: View {
    let model: AppModel

    var body: some View {
        // Everything has its full size from a height of 700 points.
        GeometryReader { space in content(small: Self.shrink(space.size.height)) }
    }
    /// 0 at full size, 1 in the smallest window. With types, because Xcode 26 can't tell which division is meant.
    private static func shrink(_ height: CGFloat) -> CGFloat {
        let missing: CGFloat = (700 - height) / 180
        return min(1, max(0, missing))
    }

    private func content(small: CGFloat) -> some View {
        let orb: CGFloat = 300 - 116 * small
        return VStack(spacing: 0) {
            Theme.headline("See what’s", accent: "heavy", size: 52 - 12 * small)
            if let usage = model.usage {
                LiquidOrb(fraction: Double(usage.containerUsed) / Double(max(usage.containerTotal, 1)), used: usage.containerUsed, free: usage.containerFree)
                    .frame(width: orb, height: orb).padding(.vertical, 30 - 14 * small)
            }
            Button("Scan Macintosh HD") { model.scan(nil) }.buttonStyle(AccentButton(height: 52)).keyboardShortcut(.defaultAction)
            HStack(spacing: 6) {
                Button("Scan home folder") { model.scan(model.home) }
                Button("Choose a folder…", action: choose)
                Button("Uninstall apps") { model.openApps() }
            }
            .buttonStyle(QuietButton()).padding(.top, 10)
            if !model.hasFullAccess { AccessCard(model: model).padding(.top, 26 - 6 * small).padding(.horizontal, 24) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let url = panel.url { model.scan(url.path(percentEncoded: false).trimmedSlash) }
    }
}

struct AccessCard: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "lock.fill").font(.system(size: 18)).foregroundStyle(Theme.sand)
            VStack(alignment: .leading, spacing: 3) {
                Text(!model.askedForAccess ? "Some folders can’t be counted yet"
                     : model.addsAppByHand ? "In System Settings, open Full Disk Access" : "Did you turn on Full Disk Access?").font(.system(size: 13.5, weight: .semibold))
                Text(!model.askedForAccess ? "Turn on Full Disk Access for \(AppInfo.name) to include Mail, Photos and app data. \(AppInfo.name) only reads sizes."
                     : model.addsAppByHand ? "Click + and add \(AppInfo.name). Choose Bypass System Protections, click OK for each item and confirm. Then open \(AppInfo.name) again."
                     : "\(AppInfo.name) has to open again before it can use it.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if model.askedForAccess {
                Button("Relaunch \(AppInfo.name)") { model.relaunch() }.buttonStyle(QuietButton(filled: true))
            } else {
                Button("Open Settings") { model.openAccessSettings() }.buttonStyle(QuietButton(filled: true))
            }
        }
        .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 14)
        .frame(maxWidth: 640)
        .background(Theme.panel, in: .rect(cornerRadius: 16))
        .outline(RoundedRectangle(cornerRadius: 16), Theme.hairline)
    }
}

/// A glass orb filled to the used share of the disk.
struct LiquidOrb: View {
    let fraction: Double
    let used: Int64
    let free: Int64
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var level = 0.0
    @State private var textHeight: CGFloat = 92

    /// As close to its usual place as possible without the waterline running through the words.
    private func textCentre(_ r: CGFloat) -> CGFloat {
        let water = 2 * r * (1 - fraction), clear = textHeight / 2 + 12, usual = 0.88 * r
        guard abs(water - usual) < clear else { return usual }
        let above = water - clear, below = water + clear
        return above >= 0.5 * r && (usual - above <= below - usual || below > 1.45 * r) ? above : below
    }

    private struct Liquid: Shape {
        var level: Double
        var animatableData: Double { get { level } set { level = newValue } }
        func path(in rect: CGRect) -> Path {
            let y = rect.maxY - rect.height * level, wave = rect.height * 0.018
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addCurve(to: CGPoint(x: rect.maxX, y: y), control1: CGPoint(x: rect.minX + rect.width * 0.33, y: y - wave * 3), control2: CGPoint(x: rect.minX + rect.width * 0.66, y: y + wave * 3))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)); path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }

    var body: some View {
        GeometryReader { space in
            // The words shrink less than the glass.
            let r: CGFloat = space.size.width / 2
            let words: CGFloat = 0.4 + 0.6 * min(1, r / 150)
            ZStack {
                Liquid(level: level)
                    .fill(LinearGradient(colors: [Theme.sand.opacity(0.36), Theme.sand.opacity(0.16)], startPoint: UnitPoint(x: 0.5, y: 1 - fraction), endPoint: .bottom))
                    .clipShape(.circle).padding(4)
                if let glass = OrbArt.image(.glass, radius: r, scale: 2) { Image(decorative: glass, scale: 2).resizable().frame(width: r * 2, height: r * 2) }
                VStack(spacing: 2) {
                    Text(used.bytes).font(.system(size: 34 * words, weight: .bold)).tracking(-0.8)
                    Text("used").font(.system(size: 17 * words, design: .serif).italic())
                    Text("\(free.bytes) free").font(.system(size: max(11, 13 * words), weight: .medium)).padding(.top, 6 * words)
                }
                .shadow(color: .black.opacity(0.5), radius: 6)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
                .offset(y: textCentre(r) - r)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(used.bytes) used, \(free.bytes) free")
        .onChange(of: fraction) { withAnimation(calm ? nil : .spring(duration: 0.8, bounce: 0.2)) { level = fraction } }
        .onAppear { if calm { level = fraction } else { withAnimation(.spring(duration: 0.8, bounce: 0.2)) { level = fraction } } }
    }
}

struct ScanView: View {
    let model: AppModel
    var body: some View {
        ZStack(alignment: .bottom) {
            StageView(model: model).padding(.bottom, 110).accessibilityHidden(true)
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(model.progress.bytes.bytes).font(.system(size: 44, weight: .bold)).monospacedDigit().tracking(-1.1)
                    Text("found").font(.system(size: 36, design: .serif).italic()).foregroundStyle(Theme.sand)
                }
                Text("\(model.progress.files.formatted()) files").font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(Theme.text)
                Text(model.progress.currentFolder.isEmpty ? " " : model.progress.currentFolder)
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle).frame(width: 520)
                HStack(spacing: 14) {
                    if let fraction = model.progress.fraction {
                        Capsule(style: .circular).fill(Theme.sand.opacity(0.14)).frame(width: 360, height: 4)
                            .overlay(alignment: .leading) { Capsule(style: .circular).fill(Theme.sand).frame(width: max(4, 360 * fraction), height: 4) }
                            .accessibilityElement().accessibilityLabel("Progress").accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
                    }
                    Button("Cancel") { model.cancelScan() }.buttonStyle(QuietButton(filled: true))
                }
                .padding(.top, 4)
            }
            .padding(.bottom, 34)
        }
    }
}
