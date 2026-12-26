import SwiftUI

struct MapView: View {
    let model: AppModel
    var body: some View {
        GeometryReader { space in
            let panel = Self.panelWidth(in: space.size.width)
            ZStack {
                StageView(model: model, leftInset: Double(panel) + 20)
                HStack(spacing: 0) {
                    SidePanel(model: model).frame(width: panel).padding(10)
                    StageArea(model: model, leftInset: Double(panel) + 20)
                }
            }
        }
    }
    /// 340 points, and less only in a window that is narrower than 1080.
    static func panelWidth(in window: CGFloat) -> CGFloat {
        let extra: CGFloat = (window - WindowSize.smallest.width) * 70 / 220
        return min(340, max(270, 270 + extra)).rounded()
    }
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
        .outline(RoundedRectangle(cornerRadius: 18), Theme.hairline)
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField("Search names", text: $model.search).textFieldStyle(.plain)
        }
        .font(.system(size: 13)).padding(.horizontal, 11).frame(height: 32)
        .background(Theme.raised, in: .rect(cornerRadius: 9))
        .outline(RoundedRectangle(cornerRadius: 9), Theme.hairline)
    }

    private var accessNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.askedForAccess && model.addsAppByHand ? "In Full Disk Access, click + and add \(AppInfo.name). Choose Bypass System Protections. Then open \(AppInfo.name) again."
                 : "\(AppInfo.name) can’t open every folder yet. Turn on Full Disk Access to look inside.").font(.system(size: 12)).foregroundStyle(Theme.sand).fixedSize(horizontal: false, vertical: true)
            if model.askedForAccess { Button("Relaunch \(AppInfo.name)") { model.relaunch() }.buttonStyle(QuietButton(filled: true)) }
            else { Button("Open Settings") { model.openAccessSettings() }.buttonStyle(QuietButton(filled: true)) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: .rect(cornerRadius: 14)).noted("note").padding(.bottom, 14)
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
            // Only the checkbox takes clicks of its own. All others go to the button behind the row.
            ItemIcon(model: model, item: item, thumbnail: model.tab == .biggest).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                // Visible scroll bars leave less room: then "changed" goes first, so that the folder stays readable.
                ViewThatFits(in: .horizontal) {
                    place(details.first, details.date).fixedSize()
                    place(details.first, details.age).fixedSize()
                    place(details.first, details.age, enough: 70)
                    Text(details.first).truncationMode(.middle)
                }
                .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .allowsHitTesting(false)
            Spacer(minLength: 6)
            Text(item.size.bytes).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().fixedSize().allowsHitTesting(false)
        }
        .padding(.horizontal, 8).frame(height: 46)
        .overlay(alignment: .bottomLeading) { share.padding(.leading, 65).padding(.trailing, 8).allowsHitTesting(false) }
        .background { ClickArea { model.open(item.id) } }
        .background(hovered ? Theme.sand.opacity(0.08) : .clear, in: .rect(cornerRadius: 10))
        .overlay { if hovered, model.hoverSource == .list { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.sand.opacity(0.28)).allowsHitTesting(false) } }
        .contentShape(.rect).noted("row")
        .onHover { if $0 { model.hover(item.id, from: .list); model.hoverCircle = nil } else { model.unhover(item.id) } }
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
    /// `enough`: the folder may be shortened, but not below this width.
    private func place(_ first: String, _ date: String?, enough: CGFloat? = nil) -> some View {
        HStack(spacing: 0) {
            Text(first).truncationMode(.middle).frame(idealWidth: enough)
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
            .buttonStyle(.plain).noted("check").padding(-6)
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
    /// How much of the window is to the left of this.
    let leftInset: Double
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
                    Tooltip(model: model, item: item, total: model.levelSize).modifier(BesideOrb(circle: Disc(x: circle.x - leftInset, y: circle.y, r: circle.r), space: space.size)).allowsHitTesting(false)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    // The filter chips already explain the colours there. In a narrow window it makes way for the basket.
                    ViewThatFits(in: .horizontal) {
                        if model.tab == .folders { Legend(model: model).padding(.trailing, 20) }
                        Color.clear.frame(width: 0, height: 24)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                let all = "\(model.biggestTotal.count.formatted()) files and apps, \(model.biggestTotal.size.bytes)"
                ViewThatFits(in: .horizontal) {
                    if model.biggestTotal.count > model.biggest.count { Text("Top \(model.biggest.count.formatted()) of \(all)") }
                    Text(all)
                }
                .font(.system(size: 13, weight: .bold)).lineLimit(1).padding(.leading, 6)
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
        let count = model.breadcrumb.count
        // Long trails keep the start and the last three, and fewer where there is no room for them.
        return ViewThatFits(in: .horizontal) {
            trail(last: count > 5 ? 3 : count - 1)
            if count > 3 { trail(last: 2) }
            if count > 2 { trail(last: 1) }
        }
        .font(.system(size: 13))
    }
    private func trail(last: Int) -> some View {
        let trail = model.breadcrumb, shown = trail.prefix(1) + trail.dropFirst().suffix(last)
        return HStack(spacing: 5) {
            ForEach(Array(shown.enumerated()), id: \.element) { index, level in
                if index > 0 {
                    Text(index == 1 && shown.count < trail.count ? "›  …  ›" : "›").foregroundStyle(Theme.muted.opacity(0.7))
                }
                let last = index == shown.count - 1
                let title = Text(model.title(level)).fontWeight(last ? .bold : .regular).foregroundStyle(last ? Theme.text : Theme.muted)
                if last { title.lineLimit(1).truncationMode(.middle).layoutPriority(1) }
                else { Button { model.go(to: level) } label: { title.lineLimit(1).truncationMode(.middle).contentShape(.rect) }.buttonStyle(.plain).noted("crumb") }
            }
        }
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
        .padding(3).background(Theme.raised, in: .capsule).outline(Capsule(), Theme.hairline)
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
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).noted(title)
    }
}

struct FilterRow: View {
    let model: AppModel
    var body: some View {
        // Without the sizes in a narrow window. Never in a ScrollView: under the toolbar, one takes the clicks from
        // the buttons above it on macOS 26.
        ViewThatFits(in: .horizontal) {
            chips(short: false)
            chips(short: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func chips(short: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(model.chipTotals, id: \.kind) { entry in
                let on = model.kinds.contains(entry.kind)
                Button {
                    if on { model.kinds.remove(entry.kind) } else { model.kinds.insert(entry.kind) }
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(entry.kind.color).frame(width: 7, height: 7)
                        Text(short && entry.kind.legendKind == .other ? "Other" : entry.kind.title).fontWeight(.medium)
                        if !short { Text(entry.size.shortBytes).foregroundStyle(on ? Theme.base.opacity(0.75) : Theme.muted) }
                    }
                    .font(.system(size: 11.5)).foregroundStyle(on ? Theme.base : Theme.text).lineLimit(1).fixedSize()
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(on ? Theme.sand : Theme.raised, in: .capsule).outline(Capsule(), Theme.hairline).contentShape(.capsule)
                }
                .buttonStyle(.plain).help(short ? "\(entry.kind.title), \(entry.size.bytes)" : "")
                .accessibilityLabel("\(entry.kind.title), \(entry.size.bytes)").accessibilityAddTraits(on ? .isSelected : []).noted("chip")
            }
        }
    }
}

struct FilterMenus: View {
    @Bindable var model: AppModel
    var body: some View {
        ViewThatFits(in: .horizontal) {
            menus(ageTitle(model.age))
            menus(model.age == .halfYear ? "Idle 6 months" : model.age == .year ? "Idle 1 year" : ageTitle(model.age))
        }
    }
    private func menus(_ age: String) -> some View {
        HStack(spacing: 6) {
            menu(age) { ForEach(AppModel.Age.allCases, id: \.self) { age in Button(ageTitle(age)) { model.age = age } } }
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
                .padding(.horizontal, 11).frame(height: 28).background(Theme.raised, in: .capsule).outline(Capsule(), Theme.hairline)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().noted("menu")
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
                .background(Theme.raised, in: .capsule).outline(Capsule(), Theme.hairlineStrong)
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
        .outline(RoundedRectangle(cornerRadius: 13), Theme.hairlineStrong).noted("card")
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
    }
    private var kinds: [(FileKind, Int64)] {
        var sums: [FileKind: Int64] = [:]
        for (index, size) in item.kindBytes.enumerated() { sums[FileKind.allCases[index].legendKind, default: 0] += size }
        return Array(sums.filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }.prefix(4))
    }
}
