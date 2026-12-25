import SwiftUI

struct MapView: View {
    let model: AppModel
    var body: some View {
        ZStack {
            StageView(model: model, leftInset: Self.panelSpace)
            HStack(spacing: 0) {
                SidePanel(model: model).frame(width: 340).padding(10)
                StageArea(model: model)
            }
        }
    }
    /// The panel with its margins.
    static let panelSpace = 360.0
}

// MARK: Left

struct SidePanel: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let usage = model.usage {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(usage.containerUsed.bytes).font(.system(size: 30, weight: .heavy)).tracking(-0.8)
                    Text("used").font(.system(size: 27, design: .serif).italic()).foregroundStyle(Theme.sand)
                }
                Text("\(usage.containerFree.bytes) free of \(usage.containerTotal.bytes)").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 2)
                StorageBar(usage: usage, purgeable: model.purgeable, selected: model.selectedSize).padding(.top, 14)
            }
            if model.tab == .biggest { search.padding(.top, 8); FilterMenus(model: model).padding(.top, 8) }
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.top, 14)
            list
            if !model.hasFullAccess, model.tab == .folders, model.items.contains(where: \.isHidden) { accessNote }
        }
        .padding(.top, 54).padding(.horizontal, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.panel, in: .rect(cornerRadius: 18))
        .clipShape(.rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.hairline))
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField("Search names", text: $model.search).textFieldStyle(.plain)
        }
        .font(.system(size: 13)).padding(.horizontal, 11).frame(height: 32)
        .background(Theme.raised, in: .rect(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.hairline))
    }

    private var accessNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(AppInfo.name) can’t open every folder yet. Turn on Full Disk Access to look inside.").font(.system(size: 12)).foregroundStyle(Theme.sand).fixedSize(horizontal: false, vertical: true)
            if model.askedForAccess { Button("Relaunch \(AppInfo.name)") { model.relaunch() }.buttonStyle(QuietButton(filled: true)) }
            else { Button("Open Settings") { model.openAccessSettings() }.buttonStyle(QuietButton(filled: true)) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: .rect(cornerRadius: 14)).padding(.bottom, 14)
    }

    private var list: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(model.visibleItems) { item in ItemRow(model: model, item: item, total: model.levelSize).id(item.id) }
                }
                .padding(.vertical, 8)
                if model.visibleItems.isEmpty { empty }
            }
            .scrollIndicators(.automatic)
            .padding(.horizontal, -8)
            .onChange(of: model.hovered) { _, id in if model.hoverSource == .list || model.tab == .folders, let id { scroller.scrollTo(id) } }
        }
    }

    private var empty: some View {
        Text(model.tab == .biggest ? "Nothing matches. Try a smaller size or another kind." : "Nothing in here uses any space.")
            .font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(30)
    }
}

struct StorageBar: View {
    let usage: VolumeUsage
    let purgeable: Int64
    let selected: Int64
    @State private var hovered: String?

    private var parts: [(name: String, size: Int64, color: Color)] {
        let selected = min(selected, usage.containerUsed), purgeable = min(purgeable, usage.containerUsed - selected)
        return [("Used", usage.containerUsed - selected - purgeable, Theme.sand), ("Selected", selected, Theme.accent),
                ("Purgeable", purgeable, Theme.sand.opacity(0.45)), ("Free", usage.containerFree, Theme.sand.opacity(0.22))].filter { $0.1 > 0 }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { space in
                let width = space.size.width - CGFloat(parts.count - 1) * 2
                HStack(spacing: 2) {
                    ForEach(parts, id: \.name) { part in
                        RoundedRectangle(cornerRadius: 2.5).fill(part.color)
                            .frame(width: max(3, width * Double(part.size) / Double(max(usage.containerTotal, 1))))
                            .contentShape(.rect)
                            .onHover { inside in if inside { hovered = part.name } else if hovered == part.name { hovered = nil } }
                    }
                }
            }
            .frame(height: 10).clipShape(.capsule)
            // The legend. Pointing at a part swaps it for that part's amount.
            let named = parts.first { $0.name == hovered }
            HStack(spacing: 11) {
                ForEach(named.map { [$0] } ?? parts, id: \.name) { part in
                    HStack(spacing: 5) {
                        Circle().fill(part.color).frame(width: 6, height: 6)
                        Text(named == nil ? part.name : "\(part.name) \(part.size.bytes)").foregroundStyle(named == nil ? Theme.muted : Theme.text)
                    }
                }
            }
            .font(.system(size: 11, weight: .medium)).lineLimit(1).frame(height: 13)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.map { "\($0.name) \($0.size.bytes)" }.joined(separator: ", "))
    }
}

struct ItemRow: View {
    let model: AppModel
    let item: StageItem
    let total: Int64

    var body: some View {
        let selected = model.isSelected(item), hovered = model.hovered == item.id
        HStack(spacing: 9) {
            check(selected)
            ItemIcon(model: model, item: item, thumbnail: model.tab == .biggest)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                // Visible scroll bars leave less room: then "changed" goes first, so that the folder stays readable.
                ViewThatFits(in: .horizontal) {
                    place(details.first, details.date).fixedSize()
                    place(details.first, details.age)
                }
                .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(item.size.bytes).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().fixedSize()
        }
        .padding(.horizontal, 8).frame(height: 46)
        .overlay(alignment: .bottomLeading) { share.padding(.leading, 65).padding(.trailing, 8) }
        .background(hovered ? Theme.sand.opacity(0.08) : .clear, in: .rect(cornerRadius: 10))
        .overlay { if hovered, model.hoverSource == .list { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.sand.opacity(0.28)) } }
        .contentShape(.rect)
        .onHover { if $0 { model.hover(item.id, from: .list); model.hoverCircle = nil } else { model.unhover(item.id) } }
        .onTapGesture { model.open(item.id) }
        .contextMenu { ForEach(model.commands(for: item)) { command in Button(command.title, action: command.run) } }
        .help(item.verdict.level == .locked && !item.isRest ? item.verdict.reason : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(item.size.bytes), \(detail)")
        .accessibilityValue(selected ? "Selected" : item.isSelectable || item.isRest ? "" : "Protected")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.open(item.id) }
        .accessibilityActions {
            if model.canToggle(item) { Button(selected ? "Deselect" : "Select") { model.toggle(item.id) } }
        }
    }

    private var detail: String { details.first + (details.date.map { ", " + $0 } ?? "") }
    private func place(_ first: String, _ date: String?) -> some View {
        HStack(spacing: 0) {
            Text(first).truncationMode(.middle)
            if let date { Text(" · " + date).fixedSize() }
        }
    }
    private var details: (first: String, date: String?, age: String?) {
        guard model.tab == .biggest, let node = item.node else { return (item.detail, nil, nil) }
        let folder = node.parent.map { model.title(Level(node: $0)) } ?? ""
        let opened = model.lastOpened(item)
        let age = (opened ?? item.modified).map { $0.formatted(.relative(presentation: .named, unitsStyle: .wide)) }
        return (folder, age.map { (opened == nil ? "changed " : "opened ") + $0 }, age)
    }

    @ViewBuilder private func check(_ selected: Bool) -> some View {
        if item.isRest {
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.muted).frame(width: 15)
        } else if !item.isSelectable {
            Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Theme.muted).frame(width: 15)
        } else {
            Button { model.toggle(item.id) } label: {
                RoundedRectangle(cornerRadius: 4.5).fill(selected ? Theme.accent : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 4.5).strokeBorder(selected ? .clear : Theme.sand.opacity(0.45), lineWidth: 1.3))
                    .overlay { if selected { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white) } }
                    .frame(width: 15, height: 15).padding(6).contentShape(.rect)
            }
            .buttonStyle(.plain).padding(-6)
        }
    }

    /// Share of this folder, split by kind.
    private var share: some View {
        GeometryReader { space in
            let width = space.size.width * Double(item.size) / Double(max(total, 1))
            let kinds = split
            HStack(spacing: 0) {
                ForEach(kinds, id: \.0) { kind, size in kind.color.frame(width: width * Double(size) / Double(max(item.size, 1))) }
            }
            .clipShape(.capsule)
        }
        .frame(height: 2).padding(.bottom, 2)
    }
    private var split: [(FileKind, Int64)] {
        guard !item.kindBytes.isEmpty else { return [(item.kind.legendKind, item.size)] }
        var sums: [FileKind: Int64] = [:]
        for kind in FileKind.allCases { sums[kind.legendKind, default: 0] += item.kindBytes[Int(kind.rawValue)] }
        return sums.filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
    }
}

// MARK: Right

struct StageArea: View {
    @Bindable var model: AppModel
    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .topLeading) {
                if model.stage.items.isEmpty { emptyNote.frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false) }
                VStack(spacing: 0) {
                    topBar
                    if model.tab == .biggest { FilterRow(model: model).padding(.top, 10) }
                }
                .padding(.top, 16).padding(.leading, 10).padding(.trailing, 22)
                if model.hoverSource == .stage, let circle = model.hoverCircle, let item = model.item(model.hovered) {
                    Tooltip(model: model, item: item, total: model.levelSize).modifier(BesideOrb(circle: Disc(x: circle.x - MapView.panelSpace, y: circle.y, r: circle.r), space: space.size)).allowsHitTesting(false)
                }
                HStack(alignment: .bottom) {
                    // The filter chips already explain the colours there.
                    if model.tab == .folders { Legend(model: model) }
                    Spacer(minLength: 20)
                    Basket(model: model)
                }
                .padding(.leading, 14).padding(.trailing, 22).padding(.bottom, 20)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    private var emptyNote: some View {
        VStack(spacing: 8) {
            Text(model.tab == .biggest ? "Nothing this heavy" : "This folder is empty").font(.system(size: 22, weight: .bold))
            Text(model.tab == .biggest ? "Try a smaller size, another kind or any age." : "Nothing in here uses any space.").font(.system(size: 13)).foregroundStyle(Theme.muted)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            if model.tab == .folders {
                Button { model.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!model.canGoBack).accessibilityLabel("Back")
                Button { model.goForward() } label: { Image(systemName: "chevron.right") }.disabled(!model.canGoForward).accessibilityLabel("Forward")
                crumbs.padding(.leading, 6)
            } else {
                Text((model.biggestTotal.count > model.biggest.count ? "Top \(model.biggest.count.formatted()) of " : "") + "\(model.biggestTotal.count.formatted()) files and apps, \(model.biggestTotal.size.bytes)").font(.system(size: 13, weight: .bold)).padding(.leading, 6)
            }
            Spacer(minLength: 12)
            Button { model.rescan() } label: { Image(systemName: model.isRescanning ? "hourglass" : "arrow.clockwise") }
                .disabled(model.isRescanning).help("Scan this folder again").accessibilityLabel("Rescan")
            TabSwitch(model: model)
        }
        .buttonStyle(RoundButton())
        .frame(height: 32)
    }

    private var crumbs: some View {
        let trail = model.breadcrumb
        // Long trails keep the start and the last three.
        let shown = trail.count > 5 ? [trail[0]] + trail.suffix(3) : trail
        return HStack(spacing: 5) {
            ForEach(Array(shown.enumerated()), id: \.element) { index, level in
                if index > 0 {
                    Text(index == 1 && trail.count > 5 ? "›  …  ›" : "›").foregroundStyle(Theme.muted.opacity(0.7))
                }
                let last = index == shown.count - 1
                let title = Text(model.title(level)).fontWeight(last ? .bold : .regular).foregroundStyle(last ? Theme.text : Theme.muted)
                if last { title.lineLimit(1).truncationMode(.middle).layoutPriority(1) }
                else { Button { model.go(to: level) } label: { title.lineLimit(1).truncationMode(.middle).contentShape(.rect) }.buttonStyle(.plain) }
            }
        }
        .font(.system(size: 13))
    }
}

struct TabSwitch: View {
    let model: AppModel
    @Namespace private var space
    var body: some View {
        HStack(spacing: 0) {
            part("Folders", .folders)
            part("Biggest files", .biggest)
        }
        .padding(3).background(Theme.raised, in: .capsule).overlay(Capsule().strokeBorder(Theme.hairline))
        .animation(Motion.settle, value: model.tab)
    }
    private func part(_ title: String, _ tab: AppModel.Tab) -> some View {
        let on = model.tab == tab
        return Button { model.choose(tab) } label: {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(on ? Theme.base : Theme.sand)
                .padding(.horizontal, 13).frame(height: 26)
                .background { if on { Capsule().fill(Theme.sand).matchedGeometryEffect(id: "on", in: space) } }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct FilterRow: View {
    let model: AppModel
    var body: some View {
        // Scrolls sideways in a narrow window, and only then.
        ViewThatFits(in: .horizontal) {
            chips
            ScrollView(.horizontal) { chips.padding(.trailing, 28) }.scrollIndicators(.never)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var chips: some View {
        HStack(spacing: 5) {
            ForEach(model.chipTotals, id: \.kind) { entry in
                let on = model.kinds.contains(entry.kind)
                Button {
                    if on { model.kinds.remove(entry.kind) } else { model.kinds.insert(entry.kind) }
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(entry.kind.color).frame(width: 7, height: 7)
                        Text(entry.kind.title).fontWeight(.medium)
                        Text(entry.size.shortBytes).foregroundStyle(on ? Theme.base.opacity(0.75) : Theme.muted)
                    }
                    .font(.system(size: 11.5)).foregroundStyle(on ? Theme.base : Theme.text).lineLimit(1).fixedSize()
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(on ? Theme.sand : Theme.raised, in: .capsule).overlay(Capsule().strokeBorder(Theme.hairline)).contentShape(.capsule)
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct FilterMenus: View {
    @Bindable var model: AppModel
    var body: some View {
        HStack(spacing: 6) {
            menu(ageTitle(model.age)) { ForEach(AppModel.Age.allCases, id: \.self) { age in Button(ageTitle(age)) { model.age = age } } }
            menu("Over " + model.minimumSize.bytes) { ForEach([50, 100, 500, 1000] as [Int64], id: \.self) { size in Button("Over " + (size * 1_000_000).bytes) { model.minimumSize = size * 1_000_000 } } }
        }
    }
    private func ageTitle(_ age: AppModel.Age) -> String {
        switch age { case .any: "Any age"; case .halfYear: "Not opened in 6 months"; case .year: "Not opened in 1 year" }
    }
    private func menu(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        Menu(content: content) {
            HStack(spacing: 5) { Text(title); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.text).fixedSize()
                .padding(.horizontal, 11).frame(height: 28).background(Theme.raised, in: .capsule).overlay(Capsule().strokeBorder(Theme.hairline))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

struct Legend: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 13) {
            ForEach(model.legend, id: \.self) { kind in
                HStack(spacing: 6) {
                    Circle().fill(kind.color).frame(width: 8, height: 8)
                    Text(kind.title).font(.system(size: 11.5)).foregroundStyle(model.highlightedKind == kind ? Theme.text : Theme.muted).lineLimit(1).fixedSize()
                }
                .frame(height: 24).contentShape(.rect)
                .onHover { inside in if inside { model.highlightedKind = kind } else if model.highlightedKind == kind { model.highlightedKind = nil } }
            }
        }
    }
}

struct Basket: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        let count = model.selection.count
        ZStack {
            if count > 0 {
                HStack(spacing: 4) {
                    Text("\(count) \(count == 1 ? "item" : "items") · \(model.selectedSize.bytes)")
                        .font(.system(size: 13.5, weight: .semibold)).monospacedDigit().fixedSize().padding(.leading, 20).padding(.trailing, 4)
                    Button("Clear") { model.clearSelection() }.buttonStyle(QuietButton())
                    Button("Review") { model.openReview() }.buttonStyle(AccentButton(height: 42))
                }
                .padding(.trailing, 5).frame(height: 52)
                .background(Theme.raised, in: .capsule).overlay(Capsule().strokeBorder(Theme.hairlineStrong))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
                .transition(calm ? .opacity : .move(edge: .bottom))
            }
        }
        // Slides up from behind an edge just below it; the padding leaves room for the shadow.
        .padding(20).mask(Rectangle()).padding(-20)
        .animation(calm ? Motion.reduced : Motion.settle, value: count > 0)
    }
}

/// Puts the card on whichever side of the orb has room, and always inside the stage.
struct BesideOrb: ViewModifier {
    let circle: Disc
    let space: CGSize
    @State private var size = CGSize(width: 250, height: 130)
    func body(content: Content) -> some View {
        // In small steps with types, because Xcode 26 can't work out the whole expression.
        let centerX = CGFloat(circle.x), centerY = CGFloat(circle.y), radius = CGFloat(circle.r)
        let right: CGFloat = centerX + radius + 12
        let left: CGFloat = centerX - radius - 12 - size.width
        let farthest: CGFloat = space.width - size.width - 12
        let middle: CGFloat = min(max(centerX - size.width / 2, 12), farthest)
        let x: CGFloat = right < farthest ? right : left > 12 ? left : middle
        let lowest: CGFloat = space.height - size.height - 60
        let y: CGFloat = min(max(centerY - size.height / 2, 60), lowest)
        content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }.offset(x: x, y: y)
    }
}

struct Tooltip: View {
    let model: AppModel
    let item: StageItem
    let total: Int64
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(2).truncationMode(.middle)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.size.bytes).font(.system(size: 19, weight: .bold)).tracking(-0.4)
                Text("\((Double(item.size) / Double(max(total, 1))).formatted(.percent.precision(.fractionLength(0...1)))) of \(model.tab == .folders ? model.level.map(model.title) ?? "" : "these files")").lineLimit(1).truncationMode(.middle)
                    .font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
            if item.isHidden {
                Text(model.hasFullAccess ? "Backups macOS keeps on this disk, and folders that belong to the system or to other users."
                     : "Backups macOS keeps on this disk, and folders \(AppInfo.name) isn’t allowed to open. Turn on Full Disk Access to look inside.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.sand).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(item.detail).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
            let mix = kinds
            if mix.count > 1 {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(mix, id: \.0) { kind, size in
                        HStack(spacing: 6) {
                            Circle().fill(kind.color).frame(width: 7, height: 7)
                            Text(kind.title)
                            Spacer()
                            Text(size.bytes).monospacedDigit().foregroundStyle(Theme.muted)
                        }
                    }
                }
                .font(.system(size: 11.5)).padding(.top, 2)
            }
            if let date = item.modified {
                Text("Changed \(date.formatted(date: .abbreviated, time: .omitted))").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
        }
        .padding(13).frame(width: 250, alignment: .leading)
        .background(Theme.raised, in: .rect(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.hairlineStrong))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
    }
    private var kinds: [(FileKind, Int64)] {
        var sums: [FileKind: Int64] = [:]
        for (index, size) in item.kindBytes.enumerated() { sums[FileKind.allCases[index].legendKind, default: 0] += size }
        return Array(sums.filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }.prefix(4))
    }
}
