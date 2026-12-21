import Foundation
import SwiftUI

// MARK: - "Why did the AI pick this?"
//
// Every engine (offline rules, ChatGPT, Gemini, DeepSeek, Claude) returns layers with a free-text
// reason the app cannot check. LaneExplainer re-derives, from data the app measured itself, what each
// layer is anchored to on the video, how well the sound's tags fit the scene, how it ranks against the
// other sounds of the same kind, and which sounds would be the next picks.

struct LaneWhy: Codable, Hashable {
    var engine: String
    /// Role of the sound (Hit, Riser, Whoosh…), as the app classifies it from its folder and name.
    var role: String
    var isBed: Bool = false
    /// The moment the sound's key point lands on (start of a hit, end of a riser, middle of a whoosh).
    var hitTime: Double
    /// Nearest detected video moment to `hitTime` (nil: a bed, or nothing close).
    var anchorKind: String?
    var anchorTime: Double?
    var anchorStrength: Double?
    var anchorDetail: String?
    var shotIndex: Int?
    var sceneTags: [String]
    /// Tags the scene asks for, tags the sound has, and the overlap.
    var wantedTags: [String]
    var soundTags: [String]
    var matchedTags: [String]
    var keyFit: String
    var fromUserLibrary: Bool
    /// Seconds of this layer that play over detected dialogue.
    var overSpeech: Double = 0
    /// Rank of this sound among same-role sounds by tag fit (1 = best), out of `poolSize`.
    var rank: Int
    var poolSize: Int
    var alternatives: [String]

    var anchorLabel: String? {
        anchorKind.flatMap { VideoEvent.Kind(rawValue: $0)?.label }
    }
}

extension SoundRole {
    /// Short Vietnamese name for the UI (`label` is the English one sent to the AI).
    var viLabel: String {
        switch self {
        case .pad: return "Pad"
        case .melody: return "Giai điệu"
        case .rhythm: return "Nhịp"
        case .drumLoop: return "Loop trống"
        case .drumHit: return "Boom/Trống"
        case .hit: return "Hit"
        case .riser: return "Riser"
        case .transition: return "Whoosh"
        case .texture: return "Texture"
        }
    }

    var isBed: Bool { self == .pad || self == .melody || self == .rhythm || self == .drumLoop }
}

enum LaneExplainer {
    /// How far (s) a sound's key point may sit from a detected moment and still count as anchored to it.
    static let anchorTolerance = 0.6

    static func keyPoint(of lane: StackLane, item: SoundItem) -> Double {
        let len = lane.effectiveLength(fileDuration: item.duration)
        let role = SoundRole.of(item)
        // With a measurement, the key point is the file's real loudest moment (inside the part that plays).
        if !role.isBed, let p = SoundProfiler.shared.cached(item), p.loudness > -90 {
            return lane.offset + min(p.peak, len)
        }
        switch role {
        case .riser: return lane.offset + len
        case .transition: return lane.offset + min(1.15, len * 0.45)
        default: return lane.offset
        }
    }

    static func keyFit(_ it: SoundItem, key: MusicalKey) -> (ok: Bool, text: String) {
        if !it.hasKeys || it.tonality == .atonal || it.tonality == .anyKey { return (true, "Không cao độ, hợp mọi tông") }
        if it.variants.count > 1 { return (true, "Có đủ bản theo tông, app tự lấy bản \(key.shortName)") }
        guard let only = it.availableRoots.first else { return (true, "Không rõ tông") }
        let target = ((it.tonality == .major && key.mode == .minor) || (it.tonality == .minor && key.mode == .major))
            ? key.relative.root : key.root
        return only == target
            ? (true, "Đúng tông \(key.shortName)")
            : (false, "Lệch tông: file chỉ có \(PitchClass.name(only)), cue đang ở \(key.shortName)")
    }

    /// Tag-fit score, the deterministic part of the offline picker (without its random spread).
    static func score(_ it: SoundItem, wanted: Set<String>, preferUser: Bool) -> Double {
        var sc = Double(SoundTags.of(it).intersection(wanted).count) * 2.2
        if preferUser && it.id.hasPrefix("my:") { sc += 1.9 }
        return sc
    }

    static func explain(_ lane: StackLane, item: SoundItem, analysis a: VideoAnalysis, pool: [SoundItem],
                        key: MusicalKey, engine: String, preferUser: Bool) -> LaneWhy {
        let role = SoundRole.of(item)
        let t = keyPoint(of: lane, item: item)
        // A long texture is a bed too (ambience under the whole scene), not an accent on a moment.
        let isBed = role.isBed || (role == .texture && lane.effectiveLength(fileDuration: item.duration) >= 4)
        let anchor: VideoEvent? = isBed ? nil : a.events
            .filter { abs($0.time - t) <= anchorTolerance }
            .min(by: { abs($0.time - t) < abs($1.time - t) })
        let shot = a.shots.first(where: { t >= $0.start && t <= $0.end })
        let wanted = VideoSFXComposer.desiredTags(at: t, in: a)
        let tags = SoundTags.of(item)

        let sameRole = pool.filter { SoundRole.of($0) == role && keyFit($0, key: key).ok }
        let ranked = sameRole
            .map { ($0, score($0, wanted: wanted, preferUser: preferUser)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
        let mine = score(item, wanted: wanted, preferUser: preferUser)
        let rank = (ranked.firstIndex(where: { $0.1 <= mine }) ?? ranked.count) + 1
        let alts = ranked.lazy.filter { $0.0.id != item.id && abs($0.0.duration - item.duration) < max(2.5, item.duration) }
            .prefix(3).map(\.0.id)

        return LaneWhy(
            engine: engine,
            role: role.viLabel,
            isBed: isBed,
            hitTime: t,
            anchorKind: anchor?.kind.rawValue,
            anchorTime: anchor?.time,
            anchorStrength: anchor?.strength,
            anchorDetail: anchor?.detail,
            shotIndex: shot?.index,
            sceneTags: shot?.viTags ?? [],
            wantedTags: wanted.sorted(),
            soundTags: tags.sorted(),
            matchedTags: tags.intersection(wanted).sorted(),
            keyFit: keyFit(item, key: key).text,
            fromUserLibrary: item.id.hasPrefix("my:"),
            overSpeech: a.speechOverlap(lane.offset, lane.offset + lane.effectiveLength(fileDuration: item.duration)),
            rank: min(rank, max(1, ranked.count)),
            poolSize: ranked.count,
            alternatives: Array(alts)
        )
    }

    static func annotate(_ lanes: [StackLane], analysis: VideoAnalysis, items: [SoundItem], key: MusicalKey,
                         engine: String, preferUser: Bool) -> [StackLane] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return lanes.map { lane in
            guard let it = byID[lane.itemID] else { return lane }
            var l = lane
            l.why = explain(lane, item: it, analysis: analysis, pool: items, key: key, engine: engine, preferUser: preferUser)
            return l
        }
    }
}

// MARK: - Store actions

extension LibraryStore {
    /// Swaps a layer's sound for another, keeping its key point on the same video moment.
    func swapLaneSound(_ laneID: UUID, to newItemID: String) {
        guard let i = stack.firstIndex(where: { $0.id == laneID }),
              let newItem = item(newItemID), let oldItem = item(stack[i].itemID) else { return }
        audio.stopStack()
        previousStack = stack
        var lane = stack[i]
        let target = lane.why?.anchorTime ?? LaneExplainer.keyPoint(of: lane, item: oldItem)
        let alignment: String
        switch SoundRole.of(newItem) {
        case .riser: alignment = "peak_at_end"
        case .transition: alignment = "center_on_cut"
        case .hit, .drumHit: alignment = "hit_at_start"
        default: alignment = "bed"
        }
        let wasLen = lane.effectiveLength(fileDuration: oldItem.duration)
        let al = VideoSFXComposer.alignOffset(for: newItem, targetTime: target, alignment: alignment,
                                              requestedLength: min(wasLen, newItem.duration),
                                              videoDuration: max(timelineDuration, target + newItem.duration))
        lane.itemID = newItem.id
        lane.keyOverride = nil
        lane.offset = (al.offset * 100).rounded() / 100
        lane.length = al.length
        lane.fadeIn = al.fadeIn
        lane.fadeOut = al.fadeOut
        lane.note = "Bạn đổi sang \(newItem.name) (thay cho \(oldItem.name))."
        if let va = videoAnalysis {
            lane.why = LaneExplainer.explain(lane, item: newItem, analysis: va, pool: composeCandidateItems,
                                             key: projectKey, engine: lane.why?.engine ?? "Bạn chọn",
                                             preferUser: composeSourceMode != .addedOnly)
        }
        stack[i] = lane
        showToast("Đã đổi sang \(newItem.name)")
    }

    /// Fills in the "why" for layers that have none (placed by hand, or from an older session).
    func explainStackIfNeeded() {
        guard let va = videoAnalysis else { return }
        let missing = stack.contains { $0.why == nil }
        guard missing else { return }
        let explained = LaneExplainer.annotate(stack.filter { $0.why == nil }, analysis: va, items: composeCandidateItems,
                                               key: projectKey, engine: "Đặt tay", preferUser: composeSourceMode != .addedOnly)
        let byID = Dictionary(uniqueKeysWithValues: explained.map { ($0.id, $0) })
        stack = stack.map { byID[$0.id] ?? $0 }
    }
}

// MARK: - The "AI giải thích" window

struct AIExplainSheet: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                List(selection: $selected) {
                    ForEach(store.stack) { lane in
                        row(lane).tag(lane.id)
                    }
                }
                .frame(minWidth: 300, idealWidth: 340)

                Group {
                    if let id = selected, let lane = store.stack.first(where: { $0.id == id }) {
                        detail(lane)
                    } else {
                        Text("Chọn một lớp bên trái để xem AI đã dựa vào đâu.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(minWidth: 380)
            }
        }
        .frame(minWidth: 780, minHeight: 520)
        .onAppear {
            store.explainStackIfNeeded()
            if selected == nil { selected = store.stack.first?.id }
        }
    }

    // What the app measured on the video: the inputs every engine got.
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("AI giải thích", systemImage: "questionmark.bubble").font(.title3.bold())
                Spacer()
                Button("Xong") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let va = store.videoAnalysis {
                let anchored = store.stack.filter { $0.why?.anchorKind != nil }.count
                Text(signalSummary(va))
                    .font(.callout)
                Text("\(anchored)/\(store.stack.count) lớp bám đúng một mốc hình ảnh. Âm thanh được chọn theo tên file và thư mục; app đo điểm to nhất và độ to của từng file để đặt đúng khung hình và cân âm lượng.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Chưa có phân tích video.").foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }

    private func signalSummary(_ va: VideoAnalysis) -> String {
        var parts: [String] = ["\(va.shots.count) cảnh", "\(va.events.count) mốc (cắt, chuyển động, chớp sáng, chữ)"]
        if !va.dominantViTags.isEmpty { parts.append("bối cảnh " + va.dominantViTags.prefix(4).joined(separator: ", ")) }
        if va.hasAudio {
            parts.append(va.meanAudioRMS > 0.09 ? "âm gốc to, có thể có thoại" : "âm gốc nhỏ")
        } else {
            parts.append("không có âm gốc")
        }
        if let k = va.detectedMusicKey { parts.append("tông \(k.shortName)") }
        if let b = va.detectedMusicBPM { parts.append("\(b) BPM") }
        if va.speechTotal > 0.5 { parts.append(String(format: "có thoại %.0fs (%d đoạn)", va.speechTotal, va.speechRanges.count)) }
        return "AI nhận từ video: " + parts.joined(separator: ", ") + "."
    }

    private func row(_ lane: StackLane) -> some View {
        let it = store.item(lane.itemID)
        return HStack(spacing: 8) {
            Text(formatTimePrecise(lane.why?.hitTime ?? lane.offset))
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(it?.name ?? lane.itemID).lineLimit(1).font(.system(size: 12, weight: .medium))
                HStack(spacing: 4) {
                    if let w = lane.why {
                        Text(w.role).font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Theme.accent.opacity(0.18)))
                        if let label = w.anchorLabel {
                            Text("bám \(label)").font(.system(size: 9.5)).foregroundStyle(.secondary)
                        } else {
                            Text(w.isBed ? "nền xuyên suốt" : "không bám mốc").font(.system(size: 9.5))
                                .foregroundStyle(w.isBed ? Color.secondary : Color.orange)
                        }
                    }
                }
            }
            Spacer()
            if let w = lane.why, w.poolSize > 0 {
                Text("#\(w.rank)").font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(w.rank <= 3 ? .green : (w.rank <= 10 ? .secondary : .orange))
                    .help("Hạng \(w.rank)/\(w.poolSize) trong nhóm \(w.role) theo độ khớp nhãn với cảnh")
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func detail(_ lane: StackLane) -> some View {
        let it = store.item(lane.itemID)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(it?.name ?? lane.itemID).font(.headline)
                    Spacer()
                    if let it {
                        Button { store.play(it) } label: { Label("Nghe", systemImage: "play.fill") }
                            .controlSize(.small)
                    }
                    Button { store.selection = .videoSFX; audio.seekVideo(to: max(0, lane.offset - 1)) } label: {
                        Label("Tới chỗ này", systemImage: "arrow.right.to.line")
                    }
                    .controlSize(.small)
                }
                if let w = lane.why {
                    section("Mốc trên video") {
                        if let label = w.anchorLabel, let at = w.anchorTime {
                            Text("\(label) tại \(formatTimePrecise(at)), độ mạnh \(Int(((w.anchorStrength ?? 0) * 100).rounded()))%. "
                                 + "Điểm nhấn của âm rơi vào \(formatTimePrecise(w.hitTime)), "
                                 + (abs(w.hitTime - at) < 0.05 ? "đúng khung hình."
                                    : (w.hitTime < at ? "sớm \(String(format: "%.2f", at - w.hitTime))s để dẫn vào mốc."
                                       : "trễ \(String(format: "%.2f", w.hitTime - at))s sau mốc.")))
                            if let d = w.anchorDetail, !d.isEmpty { Text(d).foregroundStyle(.secondary) }
                        } else {
                            Text("Không có mốc nào trong ±\(String(format: "%.1f", LaneExplainer.anchorTolerance))s quanh \(formatTimePrecise(w.hitTime)). "
                                 + (w.isBed ? "Đây là lớp nền nên không cần bám mốc." : "Lớp này có thể đang lệch khỏi cú cắt."))
                        }
                    }
                    section("Cảnh") {
                        Text(w.shotIndex.map { "Cảnh #\($0)" } ?? "Không rõ cảnh")
                            + Text(w.sceneTags.isEmpty ? "" : ": \(w.sceneTags.joined(separator: ", "))")
                        Text("Cảnh cần âm có nhãn: \(w.wantedTags.joined(separator: ", "))").foregroundStyle(.secondary)
                    }
                    section("Âm thanh") {
                        Text("Nhóm \(w.role), nhãn đoán từ tên file: \(w.soundTags.isEmpty ? "không có" : w.soundTags.joined(separator: ", "))")
                        Text(w.matchedTags.isEmpty ? "Không trùng nhãn nào với cảnh." : "Trùng với cảnh: \(w.matchedTags.joined(separator: ", "))")
                            .foregroundStyle(w.matchedTags.isEmpty ? .orange : .green)
                        if let it, let p = SoundProfiler.shared.cached(it), p.loudness > -90 {
                            Text("Đo được: điểm to nhất ở giây \(String(format: "%.2f", p.peak)) của file, độ to \(Int(p.loudness.rounded())) dB. "
                                 + "App đặt điểm này vào mốc và chỉnh âm lượng \(String(format: "%+.1f", 20 * log10(Double(SoundProfiler.shared.levelGain(it))))) dB cho đều với các file khác.")
                                .foregroundStyle(.secondary)
                        }
                        Text(w.keyFit)
                        if w.fromUserLibrary { Text("Lấy từ thư viện của bạn.") }
                        if w.overSpeech > 0.3 {
                            Text(String(format: "Phát đè lên lời thoại %.1fs; nên để nhỏ (hiện %d%%).", w.overSpeech, Int(lane.volume * 100)))
                                .foregroundStyle(lane.volume > 0.45 ? .orange : .secondary)
                        }
                        Text("Hạng \(w.rank)/\(w.poolSize) trong nhóm \(w.role) theo độ khớp nhãn.")
                            .foregroundStyle(.secondary)
                    }
                    section("AI nói") {
                        Text(lane.note?.isEmpty == false ? lane.note! : "Không có ghi chú.")
                        Text("Engine: \(w.engine)").font(.caption).foregroundStyle(.secondary)
                    }
                    if !w.alternatives.isEmpty {
                        section("Âm thay thế (cùng nhóm, khớp cảnh nhất)") {
                            ForEach(w.alternatives, id: \.self) { altID in
                                if let alt = store.item(altID) {
                                    HStack {
                                        Text(alt.name).lineLimit(1)
                                        Text(SoundTags.of(alt).intersection(Set(w.wantedTags)).sorted().joined(separator: ", "))
                                            .font(.caption).foregroundStyle(.green)
                                        Spacer()
                                        Button { store.play(alt) } label: { Image(systemName: "play.fill") }
                                            .buttonStyle(.borderless)
                                        Button("Dùng") { store.swapLaneSound(lane.id, to: altID) }
                                            .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Text("Chưa có dữ liệu giải thích cho lớp này.").foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary).textCase(.uppercase)
            content().font(.callout)
        }
    }
}
