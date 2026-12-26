import SwiftUI

/// The Apps section: every installed app on the left, the chosen one with the files it left around on the right.
struct AppsView: View {
    let model: AppModel
    var body: some View {
        GeometryReader { space in
            let panel = MapView.panelWidth(in: space.size.width)
            HStack(spacing: 0) {
                AppsPanel(model: model, apps: model.apps).frame(width: panel).padding(10)
                AppsSide(model: model, apps: model.apps)
            }
        }
    }
}

// MARK: Left

private struct AppsPanel: View {
    let model: AppModel
    @Bindable var apps: AppsModel
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(apps.isLoading ? "–" : apps.installed.count.formatted()).font(.system(size: 30, weight: .heavy)).tracking(-0.8)
                Text(apps.installed.count == 1 ? "app" : "apps").font(.system(size: 27, design: .serif).italic()).foregroundStyle(Theme.sand)
            }
            Text(summary).font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 2)
            search.padding(.top, 14)
            sortMenu.padding(.top, 8)
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.top, 14)
            list
        }
        .padding(.top, 54).padding(.horizontal, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.panel, in: .rect(cornerRadius: 18))
        .clipShape(.rect(cornerRadius: 18))
        .outline(RoundedRectangle(cornerRadius: 18), Theme.hairline)
    }

    private var summary: String {
        if apps.isLoading { return "Finding apps…" }
        return apps.isCounting ? "Counting sizes…" : "\(apps.knownTotal.bytes) in all"
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            // With a colour of its own: from macOS 26 on, the usual one is as bright as typed text.
            TextField("Search apps", text: $apps.search, prompt: Text("Search apps").foregroundStyle(Theme.muted)).textFieldStyle(.plain)
        }
        .font(.system(size: 13)).padding(.horizontal, 11).frame(height: 32)
        .background(Theme.raised, in: .rect(cornerRadius: 9))
        .outline(RoundedRectangle(cornerRadius: 9), Theme.hairline)
    }

    private var sortMenu: some View {
        Menu {
            ForEach(AppsModel.Sort.allCases, id: \.self) { sort in Button(sort.title) { apps.sort = sort } }
        } label: {
            HStack(spacing: 5) { Text("Sort: " + apps.sort.title); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.text).fixedSize()
                .padding(.horizontal, 11).frame(height: 28).background(Theme.raised, in: .capsule(style: .circular)).outline(Capsule(style: .circular), Theme.hairline)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().noted("menu")
    }

    private var list: some View {
        let shown = apps.shown, demo = model.isDemo
        return ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(shown) { app in AppsRow(apps: apps, app: app, demo: demo).id(app.id) }
                }
                .padding(.vertical, 8)
                .animation(calm ? Motion.reduced : Motion.settle, value: apps.orderStamp)
                if shown.isEmpty, !apps.isLoading {
                    Text(apps.search.isEmpty ? "No apps here that can be moved." : "No app has that name.")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(30)
                }
            }
            .scrollIndicators(.automatic)
            .padding(.horizontal, -8)
            .onHover { apps.pointerInList = $0 }
            .onChange(of: apps.chosen?.id) { _, id in if let id { scroller.scrollTo(id) } }
        }
    }
}

private struct AppsRow: View {
    let apps: AppsModel
    let app: InstalledApp
    let demo: Bool
    @State private var hovered = false

    var body: some View {
        let chosen = apps.chosen?.id == app.id, size = apps.sizes[app.path], detail = apps.detail(app)
        HStack(spacing: 9) {
            // Nothing in here takes clicks: they go to the button behind the row.
            AppIcon(app: app, demo: demo, size: 28)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(app.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(detail.isEmpty ? " " : detail).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(size?.bytes ?? "–").font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                .foregroundStyle(size == nil ? Theme.muted : Theme.text).fixedSize()
        }
        .allowsHitTesting(false)
        .padding(.horizontal, 8).frame(height: 46)
        .background { ClickArea { apps.choose(app) } }
        .background(chosen ? Theme.accent.opacity(0.28) : hovered ? Theme.sand.opacity(0.08) : .clear, in: .rect(cornerRadius: 10))
        .contentShape(.rect).noted("app")
        .onHover { hovered = $0 }
        .contextMenu { if !demo { Button("Show in Finder") { apps.reveal(app.path) } } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(app.name), \(size?.bytes ?? "size not counted yet")" + (detail.isEmpty ? "" : ", " + detail))
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { apps.choose(app) }
    }
}

/// The app's own icon, or a drawn one for the made-up apps in pictures.
private struct AppIcon: View {
    let app: InstalledApp
    let demo: Bool
    let size: CGFloat
    var body: some View {
        #if DEBUG
        if demo { DemoIcon(name: app.name, size: size) } else { real }
        #else
        real
        #endif
    }
    private var real: some View { FileIcon(path: app.path, name: app.fileName + ".app", isFolder: false, demo: demo, size: size) }
}

// MARK: Right

private struct AppsSide: View {
    let model: AppModel
    let apps: AppsModel
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        VStack(spacing: 0) {
            topBar
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 16).padding(.leading, 10).padding(.trailing, 22).padding(.bottom, 20)
        .animation(calm ? Motion.reduced : Motion.settle, value: apps.phase)
        .animation(calm ? Motion.reduced : Motion.settle, value: apps.chosen?.id)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            if model.result == nil {
                Button { model.leaveApps() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(RoundButton()).disabled(apps.isBusy).help("Back to the start").accessibilityLabel("Back")
            }
            Spacer(minLength: 12)
            if model.result != nil { TabSwitch(model: model).disabled(apps.isBusy) }
        }
        .frame(height: 32)
    }

    @ViewBuilder private var content: some View {
        if let app = apps.chosen {
            switch apps.phase {
            case .looking, .ready:
                AppsDetail(model: model, apps: apps, app: app).frame(maxWidth: 680).id(app.id).transition(.opacity)
            case .quitting: busy("Waiting for \(app.name) to quit…", "It may be asking you to save your work.")
            case .moving: busy("Moving to the Trash…")
            case .puttingBack: busy("Putting back…")
            case .done:
                if let done = apps.done { AppsDone(model: model, apps: apps, app: app, done: done).transition(.opacity) }
            }
        } else if apps.isLoading {
            busy("Finding apps…")
        } else {
            VStack(spacing: 8) {
                Text("Pick an app").font(.system(size: 22, weight: .bold))
                Text(apps.problem ?? "See its size and the files it left around your Mac, then move it all to the Trash in one go.")
                    .font(.system(size: 13)).foregroundStyle(apps.problem == nil ? Theme.muted : Theme.sand)
                    .multilineTextAlignment(.center).frame(maxWidth: 360)
            }
            .transition(.opacity)
        }
    }

    private func busy(_ what: String, _ hint: String? = nil) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(what).font(.system(size: 15, weight: .semibold))
            }
            if let hint { Text(hint).font(.system(size: 13)).foregroundStyle(Theme.muted) }
        }
        .transition(.opacity)
    }
}

private struct AppsDetail: View {
    let model: AppModel
    let apps: AppsModel
    let app: InstalledApp
    @Environment(\.accessibilityReduceMotion) private var calm
    /// The row's small icon grows into the big one.
    @State private var grown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            related.padding(.top, 22)
            footer.padding(.top, 14)
        }
        .padding(.top, 18)
        .onAppear { if calm { grown = true } else { withAnimation(Motion.zoom) { grown = true } } }
    }

    private var header: some View {
        HStack(spacing: 16) {
            AppIcon(app: app, demo: model.isDemo, size: 64)
                .scaleEffect(grown ? 1 : 0.45, anchor: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.system(size: 26, weight: .bold)).tracking(-0.6).lineLimit(2).truncationMode(.middle)
                Text(facts).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .opacity(grown ? 1 : 0)
        }
        .accessibilityElement(children: .combine)
    }
    private var facts: String {
        let parts: [String?] = [app.version.map { "Version \($0)" }, apps.appSize?.bytes ?? "Counting size…", apps.isOpen ? "Open now" : nil]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    private var related: some View {
        VStack(alignment: .leading, spacing: 0) {
            if apps.phase == .looking {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for related files…") }
                    .font(.system(size: 13)).foregroundStyle(Theme.muted)
            } else if apps.files.isEmpty {
                Text(app.bundleID == nil ? "Without a readable Info.plist, \(AppInfo.name) can’t tell which files belong to \(app.name). Only the app goes to the Trash."
                     : "No related files found. Only the app goes to the Trash.")
                    .font(.system(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                accessNote.padding(.top, 14)
            } else {
                let files = apps.files, home = model.home
                HStack(spacing: 10) {
                    Button { apps.toggleAll() } label: { TickBox(ticks: apps.ticks) }
                        .buttonStyle(.plain).noted("tick").padding(-6)
                        .accessibilityLabel("All related files")
                        .accessibilityValue(apps.ticks == .off ? "None ticked" : apps.ticks == .all ? "All ticked" : "Some ticked")
                    Text("Related files").font(.system(size: 15, weight: .bold))
                    Spacer(minLength: 8)
                    Text(apps.tickedSize.bytes).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.muted)
                }
                Rectangle().fill(Theme.hairline).frame(height: 1).padding(.top, 10)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        accessNote.padding(.top, 12)
                        ForEach(groups, id: \.self) { group in
                            Text(group.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.sand).padding(.top, 14).padding(.bottom, 2)
                            ForEach(files.filter { $0.group == group }) { file in RelatedRow(apps: apps, file: file, home: home) }
                        }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.automatic)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
    private var groups: [RelatedGroup] { RelatedGroup.allCases.filter { group in apps.files.contains { $0.group == group } } }

    @ViewBuilder private var accessNote: some View {
        if apps.needsFullDiskAccess {
            AccessNote(model: model, text: "Some app data can’t be checked yet. Turn on Full Disk Access for \(AppInfo.name) to include it.")
        } else if apps.isPartlyClosed {
            Text("macOS keeps some app data closed to other apps. This list may not be complete.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Always in view, never scrolled away.
    private var footer: some View {
        VStack(spacing: 0) {
            if let line = note {
                Text(line).font(.system(size: 12.5)).foregroundStyle(Theme.sand).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12)
            }
            if apps.refused, !apps.isGone {
                HStack(spacing: 8) {
                    Button("Open Settings") { apps.openManagementSettings() }
                    Button("Show in Finder") { apps.reveal(app.path) }
                    Spacer(minLength: 0)
                }
                .buttonStyle(QuietButton(filled: true)).padding(.bottom, 12)
            }
            if apps.isGone {
                Button(apps.ticks == .off ? "Move related files to Trash" : "Move related files to Trash · \(apps.tickedSize.bytes)") { apps.moveRelatedFiles() }
                    .buttonStyle(AccentButton(height: 48, fullWidth: true)).disabled(apps.ticks == .off || apps.phase != .ready)
            } else if apps.usesFinder {
                Button("Show in Finder") { apps.reveal(app.path) }.buttonStyle(AccentButton(height: 48, fullWidth: true))
            } else {
                Button(buttonTitle) { apps.uninstall() }.buttonStyle(AccentButton(height: 48, fullWidth: true)).disabled(apps.phase != .ready)
            }
            Text("Everything goes to the Trash. You can put it back until you empty it.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 10)
        }
    }
    private var buttonTitle: String {
        let verb = apps.isOpen ? "Quit and uninstall" : "Uninstall"
        return apps.appSize == nil ? verb : "\(verb) · \(apps.total.bytes)"
    }
    private var note: String? {
        if let problem = apps.problem { return problem }
        if apps.isGone { return "\(app.name) isn’t in its place any more. The files it left are still here." }
        if apps.refused { return "macOS didn’t let \(AppInfo.name) move this app. Allow it under App Management in System Settings and try again, or move the app in Finder." }
        if apps.usesFinder { return "macOS wants an administrator for this app. Move it to the Trash in Finder, and come back here for its related files." }
        return nil
    }
}

private struct RelatedRow: View {
    let apps: AppsModel
    let file: RelatedFile
    let home: String

    var body: some View {
        HStack(spacing: 10) {
            if file.needsAdministrator {
                Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Theme.muted).frame(width: 15).allowsHitTesting(false).accessibilityLabel("Locked")
            } else {
                Button { apps.toggle(file) } label: { TickBox(ticks: file.ticked ? .all : .off) }
                    .buttonStyle(.plain).noted("tick").padding(-6)
                    .accessibilityLabel(file.name).accessibilityValue(file.ticked ? "Ticked" : "Not ticked")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(folder).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                if !file.note.isEmpty { Text(file.note).font(.system(size: 11.5)).foregroundStyle(Theme.sand).lineLimit(2) }
            }
            .allowsHitTesting(false)
            Spacer(minLength: 6)
            Text(file.size?.bytes ?? "–").font(.system(size: 12.5, weight: .semibold)).monospacedDigit().fixedSize().allowsHitTesting(false)
            Button { apps.reveal(file.path) } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 24, height: 24).contentShape(.rect)
            }
            .buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show \(file.name) in Finder").noted("finder")
        }
        .padding(.vertical, 7)
        // VoiceOver has the checkbox for this.
        .background { ClickArea { apps.toggle(file) }.accessibilityHidden(true) }
        .contentShape(.rect).noted("related")
        .contextMenu {
            Button("Show in Finder") { apps.reveal(file.path) }
            Button("Copy Path") { apps.copyPath(file.path) }
        }
    }
    private var folder: String {
        let parent = (file.path as NSString).deletingLastPathComponent
        return parent.hasPrefix(home + "/") ? "~" + String(parent.dropFirst(home.count)) : parent
    }
}

private struct TickBox: View {
    let ticks: AppsModel.Ticks
    var body: some View {
        let on = ticks != .off
        RoundedRectangle(cornerRadius: 4.5).fill(on ? Theme.accent : .clear)
            .overlay(RoundedRectangle(cornerRadius: 4.5).strokeBorder(on ? .clear : Theme.sand.opacity(0.45), lineWidth: 1.3))
            .overlay { if on { Image(systemName: ticks == .all ? "checkmark" : "minus").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white) } }
            .frame(width: 15, height: 15).padding(6).contentShape(.rect)
    }
}

private struct AppsDone: View {
    let model: AppModel
    let apps: AppsModel
    let app: InstalledApp
    let done: AppsModel.Done
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        VStack(spacing: 0) {
            if done.trashed.isEmpty {
                Text("Nothing was moved").font(.system(size: 26, weight: .bold)).tracking(-0.6)
            } else {
                DrawnCheck(animated: !calm && model.showsThumbnails)
                Text("\(done.size.bytes) is in the Trash").font(.system(size: 26, weight: .bold)).tracking(-0.6).padding(.top, 16)
                Text((done.appMoved ? "\(app.name) is gone. " : "") + "The space comes back when you empty the Trash." + (done.hadBackgroundItems ? " Its background items stop when you log out." : ""))
                    .font(.system(size: 13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
            }
            if !done.leftovers.isEmpty { stayed.padding(.top, 18) }
            Button("Done") { apps.choose(nil) }.buttonStyle(AccentButton(height: 48, fullWidth: true)).padding(.top, 22)
            if !done.trashed.isEmpty {
                HStack(spacing: 6) {
                    Button("Put back") { apps.putBack() }
                    Button("Open Trash") { NSWorkspace.shared.open(URL(filePath: model.home + "/.Trash")) }
                }
                .buttonStyle(QuietButton()).padding(.top, 8).padding(.bottom, -8)
            }
        }
        .padding(24).frame(maxWidth: 520)
        .background(Theme.panel, in: .rect(cornerRadius: 24))
        .clipShape(.rect(cornerRadius: 24))
        .outline(RoundedRectangle(cornerRadius: 24), Theme.hairlineStrong)
    }

    private var stayed: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(done.leftovers.count == 1 ? "One item stayed where it was" : "\(done.leftovers.count) items stayed where they were").font(.system(size: 13, weight: .semibold))
            ViewThatFits(in: .vertical) {
                rows
                ScrollView { rows }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: .rect(cornerRadius: 14))
    }
    private var rows: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(done.leftovers.prefix(5)) { one in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(one.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Text(one.reason).font(.system(size: 11.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Show in Finder") { apps.reveal(one.path) }.buttonStyle(QuietButton())
                }
            }
            if done.leftovers.count > 5 { Text("and \(done.leftovers.count - 5) more").font(.system(size: 11.5)).foregroundStyle(Theme.muted) }
        }
    }
}
