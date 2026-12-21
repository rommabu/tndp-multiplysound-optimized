import SwiftUI

/// How much room a sound row has, so rows can drop their least important columns
/// (waveform first, then the pills) instead of running off the right edge.
enum SoundRowDensity {
    case full, medium, compact
    init(width: CGFloat) {
        self = width >= 760 ? .full : width >= 600 ? .medium : .compact
    }
}

private struct SoundRowDensityKey: EnvironmentKey {
    static let defaultValue = SoundRowDensity.full
}

extension EnvironmentValues {
    var soundRowDensity: SoundRowDensity {
        get { self[SoundRowDensityKey.self] }
        set { self[SoundRowDensityKey.self] = newValue }
    }
}

struct SoundListView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    @State private var density = SoundRowDensity.full

    private struct Group: Identifiable {
        let id: String
        let title: String
        let color: Color
        let icon: String
        let items: [SoundItem]
    }

    private var groups: [Group] {
        let list = store.filteredItems
        guard store.sortOrder == .pack, store.selection != .recents else {
            return [Group(id: "all", title: "", color: .clear, icon: "", items: list)]
        }
        var result: [Group] = []
        var currentKey: String? = nil
        var bucket: [SoundItem] = []
        func flush() {
            guard let k = currentKey, let first = bucket.first else { return }
            let title = first.subcategory.map { "\(first.category) · \($0)" } ?? first.category
            result.append(Group(id: k, title: title, color: CategoryStyle.color(for: first.category),
                                icon: CategoryStyle.icon(for: first.category), items: bucket))
        }
        for it in list {
            let k = it.categoryID + "|" + (it.subcategory ?? "")
            if k != currentKey { flush(); currentKey = k; bucket = [] }
            bucket.append(it)
        }
        flush()
        return result
    }

    var body: some View {
        let gs = groups
        if gs.allSatisfy({ $0.items.isEmpty }) {
            emptyState
        } else {
            ScrollViewReader { proxy in
                List(selection: $store.selectedItemID) {
                    ForEach(gs) { g in
                        if g.title.isEmpty {
                            rows(g.items)
                        } else {
                            Section {
                                rows(g.items)
                            } header: {
                                HStack(spacing: 6) {
                                    Image(systemName: g.icon).foregroundStyle(g.color)
                                    Text(g.title)
                                    Text("\(g.items.count)").foregroundStyle(.tertiary)
                                }
                                .font(.system(size: 12, weight: .semibold))
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .environment(\.soundRowDensity, density)
                .background {
                    GeometryReader { g in
                        Color.clear
                            .onAppear { density = SoundRowDensity(width: g.size.width) }
                            .onChange(of: g.size.width) { _, w in
                                let d = SoundRowDensity(width: w)
                                if d != density { density = d }
                            }
                    }
                }
                .contextMenu(forSelectionType: String.self) { ids in
                    if let id = ids.first, let it = store.item(id) { ItemMenu(item: it) }
                } primaryAction: { ids in
                    if let id = ids.first, let it = store.item(id) { store.toggle(it) }
                }
                .onKeyPress(.space) {
                    store.togglePlaySelected()
                    return .handled
                }
                .onKeyPress(.return) {
                    store.togglePlaySelected()
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "fF")) { _ in
                    if let it = store.selectedItem { store.toggleFavorite(it) }
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "aA")) { _ in
                    if let it = store.selectedItem { store.addToStack(it) }
                    return .handled
                }
                .onKeyPress(.leftArrow) {
                    if let it = store.selectedItem, it.hasKeys {
                        let cur = store.resolved(it).root ?? 0
                        store.audition(it, root: (cur + 11) % 12)
                    }
                    return .handled
                }
                .onKeyPress(.rightArrow) {
                    if let it = store.selectedItem, it.hasKeys {
                        let cur = store.resolved(it).root ?? 0
                        store.audition(it, root: (cur + 1) % 12)
                    }
                    return .handled
                }
                .onChange(of: store.selectedItemID) { _, new in
                    guard store.autoPlayOnSelect, let it = store.item(new) else { return }
                    if !store.isPlaying(it) { store.play(it) }
                }
                .onChange(of: store.selection) { _, _ in
                    if let first = gs.first?.items.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
        }
    }

    @ViewBuilder
    private func rows(_ items: [SoundItem]) -> some View {
        ForEach(items) { it in
            SoundRow(item: it)
                .tag(it.id)
                .id(it.id)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: store.selection == .favorites ? "star" : "magnifyingglass")
                .font(.system(size: 38)).foregroundStyle(.secondary)
            Text(store.selection == .favorites ? "Chưa có âm thanh yêu thích" :
                    store.isScanning ? "Đang quét thư viện…" : "Không có kết quả")
                .font(.title3.bold())
            Text(store.selection == .favorites ? "Bấm ☆ trên một âm thanh hoặc nhấn F để thêm." : "Thử bỏ bớt bộ lọc hoặc đổi từ khoá.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SoundRow: View {
    let item: SoundItem
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    @Environment(\.soundRowDensity) private var density
    @State private var hover = false

    var body: some View {
        let r = store.resolved(item)
        let playing = store.isPlaying(item)
        let color = CategoryStyle.color(for: item.category)
        HStack(spacing: 10) {
            Button { store.selectedItemID = item.id; store.toggle(item) } label: {
                ZStack {
                    Circle().fill(playing ? color : color.opacity(0.16))
                    Image(systemName: playing ? "stop.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(playing ? .white : color)
                        .offset(x: playing ? 0 : 1)
                }
                .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: CategoryStyle.icon(for: item.category)).font(.system(size: 9)).foregroundStyle(color)
                    Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(minWidth: 110, alignment: .leading)
            .layoutPriority(1)

            Spacer(minLength: 6)

            if density != .compact {
                HStack(spacing: 5) {
                    Pill(text: item.tonality.label, color: item.tonality.color)
                    if let b = item.bpm { Pill(text: "\(b) BPM", color: .mint, systemImage: "metronome") }
                    if item.isOneShot { Pill(text: "One-shot", color: .pink) }
                }
                .frame(width: 190, alignment: .trailing)
            }

            KeyBadge(item: item, resolved: r, projectMode: store.projectKey.mode)
                .frame(width: 58)

            if density == .full {
                LivePreviewWaveform(url: r.url, color: color, barWidth: 1.6, gap: 1)
                    .frame(width: 150, height: 26)
            }

            Text(formatTime(item.duration))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)

            Button { store.toggleFavorite(item) } label: {
                Image(systemName: store.favorites.contains(item.id) ? "star.fill" : "star")
                    .foregroundStyle(store.favorites.contains(item.id) ? .yellow : .secondary)
            }
            .buttonStyle(.plain)
            .help("Yêu thích (F)")

            Button { store.addToStack(item) } label: {
                Image(systemName: "plus.square.on.square")
                    .foregroundStyle(hover ? Theme.accent : .secondary)
            }
            .buttonStyle(.plain)
            .help("Thêm vào Stack (A)")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .fileDragSource(r.url)
        .help("Kéo thả thẳng vào CapCut / Premiere / Resolve / Final Cut / Finder")
    }
}

struct ItemMenu: View {
    let item: SoundItem
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        Button("Phát / Dừng") { store.toggle(item) }
        Button(store.favorites.contains(item.id) ? "Bỏ yêu thích" : "Yêu thích") { store.toggleFavorite(item) }
        Button("Thêm vào Stack") { store.addToStack(item) }
        if item.hasKeys {
            Menu("Nghe thử ở tông…") {
                ForEach(item.availableRoots, id: \.self) { r in
                    Button(PitchClass.longName(r)) { store.audition(item, root: r) }
                }
                Divider()
                Button("Theo tông dự án") { store.clearOverride(item) }
            }
        }
        Divider()
        Button("Copy file (dán vào Finder / phần mềm dựng)") { store.copyFileToPasteboard(item) }
        Button("Hiện trong Finder") { store.revealInFinder(item) }
        Button("Sao chép file tới…") { store.exportCurrent(item) }
        if item.hasKeys { Button("Xuất cả 12 tông tới…") { store.exportAllKeys(item) } }
        Button("Copy đường dẫn") { store.copyPath(item) }
    }
}
