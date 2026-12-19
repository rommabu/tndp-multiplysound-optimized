import SwiftUI

struct InspectorView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager

    var body: some View {
        if let item = store.selectedItem {
            ScrollView {
                ItemDetail(item: item)
                    .padding(16)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "waveform.circle").font(.system(size: 44)).foregroundStyle(Theme.accent.opacity(0.7))
                Text("Chọn một âm thanh").font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    tip("space / ↩", "Phát / dừng")
                    tip("↑ ↓", "Chuyển âm (tự phát)")
                    tip("← →", "Nghe thử tông khác")
                    tip("F", "Yêu thích")
                    tip("A", "Thêm vào Stack")
                    tip("⌥⌘ ↑↓", "Đổi tông dự án")
                    tip("Kéo hàng", "Thả vào Premiere/Resolve")
                }
                .padding(12)
                .panel()
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func tip(_ k: String, _ d: String) -> some View {
        HStack {
            Text(k).font(.system(size: 11, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.1)))
                .frame(width: 92, alignment: .leading)
            Text(d).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ItemDetail: View {
    let item: SoundItem
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager

    var body: some View {
        let r = store.resolved(item)
        let color = CategoryStyle.color(for: item.category)
        let playing = store.isPlaying(item)

        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [color, color.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: CategoryStyle.icon(for: item.category))
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.75))
                }
                .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).font(.title2.bold()).lineLimit(2)
                    Text(item.subtitle).font(.callout).foregroundStyle(.secondary)
                    Text(item.pack).font(.caption).foregroundStyle(.tertiary)
                }
                Spacer()
                Button { store.toggleFavorite(item) } label: {
                    Image(systemName: store.favorites.contains(item.id) ? "star.fill" : "star")
                        .font(.title2)
                        .foregroundStyle(store.favorites.contains(item.id) ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
            }

            // Tags
            FlowTags(item: item, resolved: r)

            // Waveform + transport
            VStack(spacing: 10) {
                LivePreviewWaveform(url: r.url, color: color, barWidth: 2.2, gap: 1.2, interactive: true) { frac in
                    if store.isPlaying(item) { audio.seekPreview(fraction: frac) }
                    else { audio.playPreview(url: r.url, fromFraction: frac); store.selectedItemID = item.id }
                }
                .frame(height: 84)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.35)))

                HStack(spacing: 12) {
                    Button { store.toggle(item) } label: {
                        Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(color)
                    }
                    .buttonStyle(.plain)
                    TimeReadout(url: r.url, total: item.duration)
                    Spacer()
                    Toggle(isOn: $audio.loopPreview) { Image(systemName: "repeat") }
                        .toggleStyle(.button)
                        .help("Lặp (⌘L)")
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(.secondary)
                    Slider(value: $audio.previewVolume, in: 0...1).frame(width: 80)
                }
            }

            // Key selection
            if item.hasKeys {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        SectionHeader(title: "Chọn tông", systemImage: "pianokeys")
                        Spacer()
                        if r.isOverride {
                            Button("Về tông dự án") { store.clearOverride(item) }
                                .controlSize(.small)
                        }
                    }
                    PianoKeyboard(
                        available: Set(item.availableRoots),
                        highlighted: r.root,
                        outlined: store.projectKey.root,
                        onTap: { pc in store.audition(item, root: pc) }
                    )
                    .frame(height: 86)
                    Text(explanation(r))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Ô vàng = file đang dùng · Viền cam = tông gốc dự án · ← → để nghe các tông khác")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(12)
                .panel()
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    Text("Âm này không có cao độ cố định – dùng được với mọi tông nhạc.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel()
            }

            // Drag card
            DragCard(url: r.url, color: color)

            // Actions
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Thao tác", systemImage: "bolt.fill")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    action("Thêm vào Stack", "square.stack.3d.up.fill") { store.addToStack(item) }
                    action("Copy file", "doc.on.doc") { store.copyFileToPasteboard(item) }
                    action("Hiện trong Finder", "folder") { store.revealInFinder(item) }
                    action("Sao chép tới…", "square.and.arrow.down") { store.exportCurrent(item) }
                    if item.hasKeys { action("Xuất 12 tông…", "square.grid.3x3.fill") { store.exportAllKeys(item) } }
                    action("Copy đường dẫn", "link") { store.copyPath(item) }
                }
            }

            // Usage hint
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "Gợi ý sử dụng", systemImage: "lightbulb.fill")
                Text(usageHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .panel()

            Text(r.url.lastPathComponent)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)
        }
    }

    private func explanation(_ r: ResolvedSound) -> String {
        guard let root = r.root else { return "" }
        let pk = store.projectKey
        if r.isOverride { return "Bạn đang nghe bản \(PitchClass.longName(root)) (chọn thủ công). Tông dự án là \(pk.name)." }
        if r.isRelative {
            let fileMode = item.tonality == .major ? "Major" : "Minor"
            return "Dự án ở \(pk.name). Âm này thuộc nhóm \(fileMode), nên app dùng bản \(PitchClass.longName(root)) – tông tương đối, cùng bộ nốt với \(pk.shortName) nên ghép không bị chỏi."
        }
        return "Đang dùng bản \(PitchClass.longName(root)) – khớp đúng tông dự án \(pk.name)."
    }

    private var usageHint: String {
        let c = item.category.lowercased()
        let s = (item.subcategory ?? "").lowercased()
        if s.contains("foley") || c.contains("foley") {
            return "Âm thanh môi trường tự nhiên (mưa, rừng, biển, gió) – lót nhẹ dưới lớp nhạc nền để cảnh phim có chiều sâu không gian thật."
        }
        if s.contains("boom") {
            return "Cú nổ trầm điện ảnh (sub-boom) dùng được với mọi tông – đặt đúng điểm cắt, logo reveal hoặc chồng dưới Tonal Hit để tăng lực rung."
        }
        if c.contains("story loop") {
            return "Vòng lặp 16 khuôn nhạc (\(item.bpm.map { "\($0) BPM" } ?? "đồng bộ nhịp")): nửa đầu tối giản để dẫn chuyện/lồng thoại, nửa sau tự thêm lớp phát triển cao trào."
        }
        if c.contains("progression") {
            return "Vòng hoà thanh dựng sẵn theo tông – làm xương sống cảm xúc cho cảnh thoại, b-roll hoặc intro, rất hợp khi chồng thêm Melody và Pad cùng tông."
        }
        if c.contains("chptrs") {
            return "Bản nhạc ambient điện ảnh hoàn chỉnh ở đủ 12 tông – có thể dùng độc lập hoặc cắt nối mượt với các lớp Texture, Chord, Hit cùng tông."
        }
        if c.contains("pad") || c.contains("drone") || c.contains("texture") {
            return "Đặt dưới intro, đoạn thoại hoặc cảnh cần cảm xúc. Kéo dài/fade in-out để nối các đoạn nhạc, hoặc kéo dài phần kết của bài nhạc có bản quyền."
        }
        if c.contains("riff") || (c.contains("melod") && !c.contains("hit") && !c.contains("riser") && !c.contains("transition")) {
            return "Dùng làm giai điệu chủ đạo cho đoạn mở đầu/kết, hoặc chồng lên pad và vòng hợp âm để có cảm giác “nhạc phim” thật sự."
        }
        if c.contains("rhythm") {
            return "Pattern có nhịp (\(item.bpm.map { "\($0) BPM" } ?? "")) – đặt nhịp timeline theo BPM này để cắt cảnh khớp phách. Kết hợp với Drums cùng BPM."
        }
        if c.contains("drum") {
            if s == "fx" { return "Hiệu ứng chuyển cảnh không cao độ (cymbal riser, wind swell) – dùng được với mọi tông nhạc để đẩy nhịp qua điểm cắt." }
            return item.isOneShot ? "Đặt đúng điểm cắt/hiện chữ để tạo lực. Chồng với Tonal Hit cho cú “boom” điện ảnh." : "Loop/nhịp gõ \(item.bpm.map { "\($0) BPM" } ?? "") – dựng cao trào, montage hành động."
        }
        if c.contains("hit") { return "Đặt ngay điểm cắt, title card, logo reveal. Vì khớp tông nên vang lên như một phần của bản nhạc." }
        if c.contains("riser") || c.contains("swell") { return "Đặt trước điểm cắt sao cho đỉnh riser/swell trùng khung hình chuyển cảnh, sau đó tiếp bằng một cú Hit cùng tông." }
        if c.contains("transition") { return "Nối hai cảnh/hai đoạn nhạc. Đặt giữa điểm cắt, fade nhẹ hai đầu." }
        if c.contains("click") || c.contains("clock") { return "Tạo căng thẳng, đếm ngược, cảm giác thời gian trôi. Dùng được với mọi tông." }
        return "Kéo vào timeline và chồng cùng nhạc nền đúng tông."
    }

    private func action(_ title: String, _ icon: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }
}

struct TimeReadout: View {
    let url: URL
    let total: Double
    @EnvironmentObject var audio: AudioManager
    @EnvironmentObject var clock: PlaybackClock
    var body: some View {
        let active = audio.previewURL == url && audio.isPreviewPlaying
        Text("\(formatTimePrecise(active ? clock.previewTime : 0)) / \(formatTime(total))")
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}

struct FlowTags: View {
    let item: SoundItem
    let resolved: ResolvedSound
    var body: some View {
        HStack(spacing: 6) {
            Pill(text: item.tonality.label, color: item.tonality.color)
            if let b = item.bpm { Pill(text: "\(b) BPM", color: .mint, systemImage: "metronome") }
            Pill(text: item.isOneShot ? "One-shot" : item.isLoop ? "Loop" : "Âm dài", color: .pink)
            Pill(text: formatTime(item.duration), color: .secondary, systemImage: "clock")
            if item.sampleRate > 0 { Pill(text: String(format: "%.1f kHz", item.sampleRate / 1000), color: .secondary) }
            if item.hasKeys { Pill(text: "\(item.variants.count) tông", color: Theme.accent) }
        }
    }
}

struct DragCard: View {
    let url: URL
    let color: Color
    @State private var hover = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.draw.fill")
                .font(.system(size: 22))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text("Kéo thẻ này vào timeline").font(.callout.weight(.semibold))
                Text("Premiere · Resolve · Final Cut · CapCut · Finder").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(color.opacity(hover ? 0.22 : 0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(color.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        )
        .onHover { hover = $0 }
        .onDrag { fileDragProvider(url) }
        .help(url.lastPathComponent)
    }
}
