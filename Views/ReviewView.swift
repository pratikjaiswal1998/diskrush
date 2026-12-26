import SwiftUI

struct ReviewView: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        ZStack {
            if let backdrop = model.backdrop { Image(decorative: backdrop, scale: 1).resizable() }
            Theme.base.opacity(0.62)
            ClickArea { if model.review?.isBusy != true { model.closeReview() } }.accessibilityHidden(true)
            VStack(spacing: 0) {
                switch model.review {
                case .confirm: ConfirmCard(model: model).transition(.opacity)
                case .moving: busy("Moving to the Trash…").transition(.opacity)
                case .puttingBack: busy("Putting back…").transition(.opacity)
                case .done(let finished): DoneCard(model: model, finished: finished).transition(.opacity)
                case nil: EmptyView()
                }
            }
            .padding(26).frame(width: 520)
            .background(Theme.panel, in: .rect(cornerRadius: 24))
            .clipShape(.rect(cornerRadius: 24))
            .outline(RoundedRectangle(cornerRadius: 24), Theme.hairlineStrong)
            .shadow(color: .black.opacity(0.5), radius: 40, y: 18)
            .animation(calm ? Motion.reduced : Motion.settle, value: phase)
            .accessibilityAddTraits(.isModal)
            // In a low window the card's list gives way, never its buttons.
            .padding(.vertical, 16)
        }
    }
    private var phase: Int {
        switch model.review { case .confirm: model.selection.count; case .moving: -1; case .done: -2; case nil: -3; case .puttingBack: -4 }
    }
    private func busy(_ what: String) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(what).font(.system(size: 15, weight: .semibold))
        }
        .frame(maxWidth: .infinity).padding(.vertical, 50)
    }
}

private struct ConfirmCard: View {
    let model: AppModel
    var body: some View {
        let items = model.selectedItems, count = items.count, demo = model.isDemo
        VStack(alignment: .leading, spacing: 0) {
            Theme.headline("Move", accent: model.selectedSize.bytes, after: "to Trash?", size: 30)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        row(item, demo: demo)
                        if item.id != items.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) }
                    }
                }
            }
            .frame(maxHeight: min(340, listHeight(items)))
            .padding(.top, 14).padding(.bottom, 20)
            if let back = model.comesBack, Double(model.selectedSize - back) > Double(model.selectedSize) * 0.02 {
                Text("About \(back.bytes) comes back once the Trash is empty. The rest is shared with copies or snapshots.")
                    .font(.system(size: 12)).foregroundStyle(Theme.sand).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
            }
            Button("Move \(count) \(count == 1 ? "item" : "items") to Trash") { model.moveToTrash() }.buttonStyle(AccentButton(height: 48, fullWidth: true))
            Text("You can put them back until you empty the Trash.").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).padding(.top, 10)
            Button("Cancel") { model.closeReview() }.buttonStyle(QuietButton()).frame(maxWidth: .infinity).padding(.top, 4).padding(.bottom, -8)
        }
    }

    private func listHeight(_ items: [Selected]) -> CGFloat {
        items.reduce(CGFloat(0)) { sum, item in sum + (item.verdict.level == .caution ? 76 : 54) }
    }
    private func row(_ item: Selected, demo: Bool) -> some View {
        HStack(spacing: 11) {
            FileIcon(path: item.path, name: item.name, isFolder: isFolder(item), demo: demo, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text((item.path as NSString).deletingLastPathComponent).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                if item.verdict.level == .caution {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Color(hex: 0xE9A63A))
                        Text(item.verdict.reason).font(.system(size: 11.5)).foregroundStyle(Theme.sand)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 8)
            Text(item.size.bytes).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
            Button { model.deselect(item.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted).frame(width: 24, height: 24).contentShape(.rect) }
                .buttonStyle(.plain).help("Keep this item").accessibilityLabel("Keep \(item.name)").noted("keep")
        }
        .frame(height: item.verdict.level == .caution ? 75 : 53)
    }
    private func isFolder(_ item: Selected) -> Bool { if case .node(let node) = item.source { node.isDirectory && !node.isPackage } else { false } }
}

/// The blue circle whose check draws itself, with one small pulse. Also ends an uninstall.
struct DrawnCheck: View {
    var animated = true
    @State private var drawn = 0.0
    @State private var pulse = false

    private struct Check: Shape {
        func path(in r: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: r.minX + r.width * 0.29, y: r.minY + r.height * 0.52))
            path.addLine(to: CGPoint(x: r.minX + r.width * 0.44, y: r.minY + r.height * 0.67))
            path.addLine(to: CGPoint(x: r.minX + r.width * 0.72, y: r.minY + r.height * 0.36))
            return path
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(Theme.accent).frame(width: 68, height: 68).scaleEffect(pulse ? 1.07 : 1)
            Check().trim(from: 0, to: drawn).stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)).frame(width: 68, height: 68)
        }
        .accessibilityHidden(true)
        .onAppear {
            guard animated else { drawn = 1; return }
            withAnimation(.easeOut(duration: 0.3).delay(0.08)) { drawn = 1 }
            withAnimation(.easeOut(duration: 0.12).delay(0.36)) { pulse = true }
            withAnimation(.easeOut(duration: 0.18).delay(0.48)) { pulse = false }
        }
    }
}

private struct DoneCard: View {
    let model: AppModel
    let finished: [AppModel.Finished]
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let moved = finished.filter { $0.trashed != nil }, failed = finished.filter { $0.trashed == nil }
        let size = moved.reduce(Int64(0)) { $0 + $1.item.size }
        VStack(spacing: 0) {
            if !moved.isEmpty {
                DrawnCheck(animated: !calm && model.showsThumbnails).padding(.top, 6)
                Text("\(size.bytes) is in the Trash").font(.system(size: 26, weight: .bold)).tracking(-0.6).padding(.top, 16)
                Text("The space comes back when you empty the Trash.").font(.system(size: 13)).foregroundStyle(Theme.muted).padding(.top, 5)
            } else {
                Text("Nothing was moved").font(.system(size: 26, weight: .bold)).tracking(-0.6)
            }
            if !failed.isEmpty { failures(failed).padding(.top, 18) }
            Button("Done") { model.closeReview() }.buttonStyle(AccentButton(height: 48, fullWidth: true)).padding(.top, 24).keyboardShortcut(.defaultAction)
            if !moved.isEmpty {
                HStack(spacing: 6) {
                    Button("Put back") { model.putBack(finished) }
                    Button("Open Trash") { NSWorkspace.shared.open(URL(filePath: model.home + "/.Trash")) }
                }
                .buttonStyle(QuietButton()).padding(.top, 8).padding(.bottom, -8)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func failures(_ failed: [AppModel.Finished]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(failed.count == 1 ? "One item stayed where it was" : "\(failed.count) items stayed where they were").font(.system(size: 13, weight: .semibold))
            ViewThatFits(in: .vertical) {
                failureRows(failed)
                ScrollView { failureRows(failed) }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: .rect(cornerRadius: 14))
    }
    private func failureRows(_ failed: [AppModel.Finished]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(failed.prefix(5)) { one in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(one.item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Text(one.failure?.explanation ?? "").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: one.item.path)]) }.buttonStyle(QuietButton())
                }
            }
            if failed.count > 5 { Text("and \(failed.count - 5) more").font(.system(size: 11.5)).foregroundStyle(Theme.muted) }
        }
    }
}
