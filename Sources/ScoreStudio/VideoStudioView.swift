import SwiftUI
import AVFoundation
import AppKit

// MARK: - Native AVPlayer Layer View (zero-chrome crisp video surface)

struct VideoPlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerContainerView {
        let v = PlayerLayerContainerView()
        v.playerLayer.player = player
        return v
    }

    func updateNSView(_ nsView: PlayerLayerContainerView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
    }

    final class PlayerLayerContainerView: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
            playerLayer.videoGravity = .resizeAspect
            playerLayer.backgroundColor = NSColor.black.cgColor
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }
}

// MARK: - Video AI SFX Studio View (Video on Top + Stack Timeline Directly Underneath)

struct VideoStudioView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    // No PlaybackClock here on purpose: it ticks 30×/s during playback, and observing it would
    // re-render this whole studio (timeline, waveforms, AI panel) every frame. Time-dependent
    // bits are wrapped in `LiveTime`, which re-renders alone.

    @State private var pps: Double = 46
    @State private var cursor: Double = 0
    @State private var showAISettings = false
    @State private var showQuickInsert = false
    @State private var showExplain = false
    @State private var timelineViewportWidth: CGFloat = 820
    @State private var isDropTargeted = false

    private let rulerH: CGFloat = 26
    private let filmstripH: CGFloat = 56
    private let clipTrackH: CGFloat = 34
    private let origAudioH: CGFloat = 44
    private let laneH: CGFloat = 66
    private let headerW: CGFloat = 250
    private let videoCyan = Color.cyan

    /// Current time for actions (not observed: read once when a button is pressed).
    private var activeTime: Double {
        audio.isStackPlaying ? audio.clock.stackTime : cursor
    }

    private var videoDuration: Double {
        let d = store.timelineDuration
        return d > 0 ? d : max(store.stackLength, 15)
    }

    private var contentWidth: CGFloat {
        CGFloat(max(max(videoDuration, store.stackLength) + 6, 20) * pps)
    }

    private var gridStep: Double {
        60.0 / Double(max(40, store.stackGridBPM))
    }

    var body: some View {
        Group {
            if store.videoURL == nil {
                emptyDropWorkspace
            } else {
                VSplitView {
                    topVideoAndAIDeck
                        .frame(minHeight: 265, idealHeight: 315, maxHeight: 460)
                    bottomStackTimelineDeck
                        .frame(minHeight: 240, maxHeight: .infinity)
                }
            }
        }
        .sheet(isPresented: $showAISettings) {
            AISettingsSheet().environmentObject(store)
        }
        .sheet(isPresented: $showExplain) {
            AIExplainSheet().environmentObject(store).environmentObject(audio)
        }
        .onChange(of: store.videoAnalysis?.duration) { _, newDur in
            // Re-analysis after an edit keeps the zoom and playhead; only a newly opened video resets them.
            if let d = newDur, d > 1, store.videoTimelineUndo.isEmpty {
                fitZoom(for: d)
                cursor = 0
            }
        }
    }

    private func fitZoom(for dur: Double) {
        let avail = max(420, Double(timelineViewportWidth) - 36)
        pps = min(140, max(14, avail / max(4, dur + 1.5)))
    }

    private func scrub(to time: Double) {
        let clamped = max(0, min(max(videoDuration, store.stackLength + 2), time))
        cursor = clamped
        if audio.isStackPlaying {
            store.playStack(from: clamped)
        } else {
            audio.seekVideo(to: clamped)
        }
    }

    private func stepFrame(_ delta: Int) {
        let fps = store.videoAnalysis?.fps ?? 30.0
        let dt = Double(delta) / max(10.0, fps)
        if audio.isStackPlaying { audio.stopStack() }
        scrub(to: activeTime + dt)
    }

    // MARK: - Empty Drop State

    private var emptyDropWorkspace: some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(isDropTargeted ? videoCyan.opacity(0.14) : Color.primary.opacity(0.03))
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(isDropTargeted ? videoCyan : videoCyan.opacity(0.35),
                                      style: StrokeStyle(lineWidth: isDropTargeted ? 2.5 : 1.5, dash: [8, 5]))
                    VStack(spacing: 14) {
                        ZStack {
                            Circle().fill(videoCyan.opacity(0.16)).frame(width: 72, height: 72)
                            Image(systemName: "film.stack.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(videoCyan)
                        }
                        Text("Thả Video vào đây để Tự nhận dạng & Ghép AI SFX")
                            .font(.title2.bold())
                        Text("Hỗ trợ .MP4, .MOV, .M4V — App tự quét cảnh cắt, chuyển động, chớp sáng & chữ/logo,\nrồi dùng AI đặt SFX khớp từng khung hình và hiện toàn bộ các lớp Stack ngay bên dưới video.")
                            .multilineTextAlignment(.center)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 640)

                        HStack(spacing: 12) {
                            Button {
                                store.openVideoPanel()
                            } label: {
                                Label("Chọn Video từ máy…", systemImage: "video.badge.plus")
                                    .fontWeight(.semibold)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(videoCyan)
                            .foregroundStyle(.white)
                            .controlSize(.large)

                            Button {
                                showAISettings = true
                            } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(store.hasActiveCloudAI ? Color.green : Color.orange)
                                        .frame(width: 8, height: 8)
                                    Text("AI: \(store.effectiveEngineLabel)")
                                    Image(systemName: "gearshape")
                                }
                            }
                            .controlSize(.large)
                        }

                        HStack(spacing: 18) {
                            featureBadge("eye.fill", "Apple Vision nhận diện bối cảnh & chữ/logo")
                            featureBadge("scissors", "Bắt chính xác từng điểm cắt & chuyển động")
                            featureBadge("square.stack.3d.up.fill", "Stack đa lớp nằm trực quan ngay dưới Video")
                            featureBadge("square.and.arrow.up", "Xuất thẳng Video MP4/MOV kèm SFX hoặc FCPXML")
                        }
                        .padding(.top, 6)
                    }
                    .padding(28)
                }
                .frame(maxWidth: 920, maxHeight: 380)
                .dropDestination(for: URL.self) { urls, _ in
                    let vids = urls.filter { LibraryStore.isVideoFile($0) }
                    guard !vids.isEmpty else { return false }
                    store.addVideoClips(vids)
                    return true
                } isTargeted: { targeted in
                    isDropTargeted = targeted
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !store.stack.isEmpty {
                Divider().opacity(0.4)
                bottomStackTimelineDeck
                    .frame(height: 260)
            }
        }
    }

    private func featureBadge(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(videoCyan).font(.caption)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Top Deck (Video Monitor + AI Analysis Controls)

    private var topVideoAndAIDeck: some View {
        HStack(alignment: .top, spacing: 14) {
            videoMonitorColumn
                .frame(minWidth: 250, idealWidth: 470, maxWidth: 580)
            aiRecognitionAndControlsCard
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.18))
    }

    private var videoMonitorColumn: some View {
        VStack(spacing: 8) {
            ZStack {
                VideoPlayerSurface(player: audio.videoPlayer)
                if LibraryStore.suspendPersistence, let va = store.videoAnalysis {
                    LiveTime(cursor: cursor) { t in
                        if let nearest = va.filmstrip.min(by: { abs($0.time - t) < abs($1.time - t) }) {
                            Image(nsImage: nearest.image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.black)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)

                // HUD Overlays
                LiveTime(cursor: cursor) { t in
                VStack {
                    HStack(alignment: .top) {
                        if let shotCaption = currentShotHUDText(at: t) {
                            Text(shotCaption)
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.68), in: Capsule())
                                .foregroundStyle(.white)
                        }
                        Spacer()
                        if let va = store.videoAnalysis {
                            Text("\(va.width)×\(va.height) · \(Int(va.fps.rounded()))fps")
                                .font(.system(size: 10, design: .monospaced))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.62), in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    HStack {
                        if let nearEv = currentNearbyEvent(at: t) {
                            HStack(spacing: 4) {
                                Image(systemName: nearEv.kind.icon)
                                Text(nearEv.kind.label)
                            }
                            .font(.system(size: 10.5, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(nearEv.kind.color.opacity(0.88), in: Capsule())
                            .foregroundStyle(.white)
                        }
                        Spacer()
                        Text("\(formatTimePrecise(t)) / \(formatTimePrecise(videoDuration))")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.72), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
                .padding(8)
                }
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dropDestination(for: URL.self) { urls, _ in
                let vids = urls.filter { LibraryStore.isVideoFile($0) }
                guard !vids.isEmpty else { return false }
                store.addVideoClips(vids)
                return true
            }

            // Transport & Video Audio Controls
            AdaptiveRow { compact in
            HStack(spacing: compact ? 5 : 8) {
                Button {
                    scrub(to: 0)
                } label: { Image(systemName: "backward.end.fill") }
                .help("Về đầu video (0:00)")

                Button { stepFrame(-1) } label: { Image(systemName: "backward.frame.fill") }
                    .help("Lùi 1 khung hình")

                Button {
                    if audio.isStackPlaying {
                        audio.stopStack()
                    } else {
                        let startFrom = cursor >= videoDuration - 0.15 ? 0 : cursor
                        cursor = startFrom
                        store.playStack(from: startFrom)
                    }
                } label: {
                    Label(audio.isStackPlaying ? "Dừng" : "Phát",
                          systemImage: audio.isStackPlaying ? "stop.fill" : "play.fill")
                        .frame(minWidth: compact ? 0 : 64)
                }
                .buttonStyle(.borderedProminent)
                .help("Phát đồng bộ Video + các lớp Stack bên dưới (⇧⌘P)")

                Button { stepFrame(1) } label: { Image(systemName: "forward.frame.fill") }
                    .help("Tiến 1 khung hình")

                Toggle(isOn: $audio.loopStack) { Image(systemName: "repeat") }
                    .toggleStyle(.button)
                    .help("Lặp Video + Stack")

                Divider().frame(height: 18)

                // Original video audio control
                Button {
                    audio.videoMuted.toggle()
                } label: {
                    Image(systemName: audio.videoMuted || audio.videoVolume < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(audio.videoMuted ? .orange : .secondary)
                }
                .buttonStyle(.plain)
                .help("Bật/tắt tiếng gốc của video")

                if !compact {
                    Slider(value: $audio.videoVolume, in: 0...1)
                        .controlSize(.mini)
                        .frame(width: 64)
                        .disabled(audio.videoMuted)
                        .help("Âm lượng tiếng gốc video")
                }

                Spacer(minLength: 4)

                Button { store.openAddVideoClipsPanel() } label: {
                    Label("Thêm clip", systemImage: "plus.rectangle.on.rectangle").compactLabel(compact)
                }
                    .controlSize(.small)
                    .help("Nối thêm video vào cuối timeline")

                Button("Đổi…") { store.openVideoPanel() }
                    .controlSize(.small)
                    .help("Mở video khác (bắt đầu timeline mới)")

                Button {
                    store.clearVideo()
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .help("Đóng video hiện tại (giữ nguyên các lớp Stack)")
            }
            }
        }
    }

    private func currentShotHUDText(at t: Double) -> String? {
        guard let va = store.videoAnalysis else { return store.videoURL?.lastPathComponent }
        if let s = va.shots.first(where: { t >= $0.start && t <= $0.end }) {
            let tagStr = s.viTags.isEmpty ? "" : " · \(s.viTags.prefix(2).joined(separator: ", "))"
            return "Cảnh \(s.index)/\(va.shots.count)\(tagStr)"
        }
        return va.url.lastPathComponent
    }

    private func currentNearbyEvent(at t: Double) -> VideoEvent? {
        guard let va = store.videoAnalysis else { return nil }
        return va.events.first { abs($0.time - t) <= 0.22 }
    }

    // MARK: - Right Panel: Auto Video Recognition & AI SFX Controls

    private var aiRecognitionAndControlsCard: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(store.videoURL?.lastPathComponent ?? "Nhận dạng Video & AI SFX", systemImage: "sparkles.tv.fill")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Button { showAISettings = true } label: {
                        HStack(spacing: 5) {
                            Circle().fill(store.hasActiveCloudAI ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text(store.effectiveEngineLabel).font(.caption)
                            Image(systemName: "gearshape").font(.caption)
                        }
                    }
                    .controlSize(.small)
                    .help("Cài đặt AI (ChatGPT Vision / DeepSeek 4.1 Flash / Gemini Vision)")
                }

                // 1. Video Auto-Recognition Box
                if store.isAnalyzingVideo {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(store.videoAnalyzeStatus.isEmpty ? "Đang tự động nhận dạng video…" : store.videoAnalyzeStatus)
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text("\(Int((store.videoAnalyzeProgress * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(videoCyan)
                        }
                        ProgressView(value: store.videoAnalyzeProgress)
                            .tint(videoCyan)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(videoCyan.opacity(0.08)))
                } else if let err = store.videoError {
                    HStack {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Quét lại") {
                            if let u = store.videoURL { store.loadVideo(u, switchToStudio: false) }
                        }.controlSize(.small)
                    }
                } else if let va = store.videoAnalysis {
                    VStack(alignment: .leading, spacing: 7) {
                        FlowLayout(spacing: 6, lineSpacing: 5) {
                            Pill(text: "\(va.shots.count) cảnh quay", color: videoCyan, filled: true)
                            Pill(text: "\(va.cutTimes.count) điểm cắt", color: VideoEvent.Kind.cut.color, systemImage: "scissors")
                            let mCount = va.events.filter { $0.kind == .motionPeak }.count
                            if mCount > 0 {
                                Pill(text: "\(mCount) chuyển động mạnh", color: VideoEvent.Kind.motionPeak.color, systemImage: "bolt.fill")
                            }
                            let tCount = va.events.filter { $0.kind == .titleCard }.count
                            if tCount > 0 {
                                Pill(text: "\(tCount) tiêu đề/logo", color: VideoEvent.Kind.titleCard.color, systemImage: "textformat")
                            }
                            ForEach(va.dominantViTags.prefix(3), id: \.self) { tag in
                                Pill(text: tag, color: .secondary)
                            }
                        }

                        if !va.events.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    Text("Nhảy tới:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    ForEach(va.events.prefix(24)) { ev in
                                        Button {
                                            scrub(to: ev.time)
                                        } label: {
                                            HStack(spacing: 3) {
                                                Image(systemName: ev.kind.icon).font(.system(size: 9))
                                                Text(formatTimePrecise(ev.time))
                                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2.5)
                                            .background(Capsule().fill(ev.kind.color.opacity(0.16)))
                                            .overlay(Capsule().strokeBorder(ev.kind.color.opacity(0.45)))
                                            .foregroundStyle(ev.kind.color)
                                        }
                                        .buttonStyle(.plain)
                                        .help("\(ev.kind.label) (\(formatTimePrecise(ev.time))): \(ev.detail)")
                                    }
                                }
                            }
                        }
                    }
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.035)))
                }

                // 2. Sound Design Mode & Density (side by side when there is room, stacked when not;
                // as plain pop-up menus when even one segmented row would not fit)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { modePicker(); densityPicker() }
                    VStack(alignment: .leading, spacing: 8) { modePicker(); densityPicker() }
                    VStack(alignment: .leading, spacing: 8) { modePicker(menu: true); densityPicker(menu: true) }
                }

                // 3. Sound Library Source Selector + Optional Direction Note
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    Text("Kho SFX/Nhạc:").font(.caption.bold())
                        .frame(height: 22)
                    Picker("", selection: $store.composeSourceMode) {
                        ForEach(ComposeSourceMode.allCases) { m in Text(m.label).tag(m) }
                    }
                    .labelsHidden()
                    .frame(width: 175)

                    let cands = store.composeCandidateItems
                    let addedN = cands.filter { $0.id.hasPrefix("my:") }.count
                    Pill(text: addedN > 0 ? "\(cands.count) âm (\(addedN) kho riêng)" : "\(cands.count) âm",
                         color: addedN > 0 ? videoCyan : .secondary)

                    Button {
                        store.addPersonalFolder()
                    } label: {
                        Label("Thêm kho…", systemImage: "folder.badge.plus").font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Picker("AI", selection: $store.aiEngine) {
                        ForEach(AIEngine.allCases) { e in Text(e.label).tag(e) }
                    }
                    .labelsHidden()
                    .frame(width: 105)
                    .help("Chọn bộ não AI phân tích video")
                }

                if store.composeSourceMode == .customPacks {
                    let visiblePacks = store.allPacks.filter { !store.hiddenPacks.contains($0.name) }
                    FlowLayout(spacing: 5, lineSpacing: 5) {
                            ForEach(visiblePacks) { p in
                                let on = !store.composeDisabledPacks.contains(p.name)
                                let tint = p.personal ? videoCyan : Theme.accent
                                Button {
                                    store.toggleComposePack(p.name)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(on ? tint : .secondary)
                                        Text(LibraryStore.packDisplayName(p.name))
                                            .font(.system(size: 11, weight: on ? .semibold : .regular))
                                    }
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(Capsule().fill(on ? tint.opacity(0.16) : Color.primary.opacity(0.04)))
                                }
                                .buttonStyle(.plain)
                            }
                    }
                }

                TextField("Ghi chú thêm cho AI (tuỳ chọn: vd nhấn mạnh whoosh chuyển cảnh, thêm hit ở logo cuối…)",
                          text: $store.videoSFXHint)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5))

                // 4. Generate CTA Row (the buttons move under the status line when narrow)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        composeStatus
                        Spacer()
                        composeButtons
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        composeStatus
                        HStack(spacing: 10) {
                            Spacer(minLength: 0)
                            composeButtons
                        }
                    }
                }


                if let arr = store.lastVideoArrangement {
                    VStack(alignment: .leading, spacing: 3) {
                        FlowLayout(spacing: 6, lineSpacing: 4) {
                            Text(arr.title).font(.caption.bold()).foregroundStyle(Theme.accent)
                            Pill(text: arr.engine, color: videoCyan)
                            Pill(text: "\(arr.key.shortName) · \(arr.bpm) BPM", color: .secondary)
                        }
                        Text(arr.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let n = arr.notice {
                            Text(n).font(.caption2).foregroundStyle(.orange)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Theme.accent.opacity(0.07)))
                }
            }
            .padding(12)
        }
        .panel()
    }

    private var composeStatus: some View {
        HStack(spacing: 10) {
            Toggle("Giữ lớp cũ (chồng thêm)", isOn: $store.appendVideoSFXToExistingStack)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.caption)
                .fixedSize()

            if let err = store.composeError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else if store.isComposing {
                ComposeProgressLabel()
            }
        }
    }

    private var composeButtons: some View {
        HStack(spacing: 10) {
            if store.previousStack != nil && !store.isComposing {
                Button("Hoàn tác") { store.undoArrangement() }
                    .controlSize(.small)
            }

            if store.isComposing {
                Button("Huỷ") { store.cancelCompose() }
                    .controlSize(.small)
            }

            Button {
                store.composeVideoSFX(autoplay: true)
            } label: {
                HStack(spacing: 6) {
                    if store.isComposing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "wand.and.stars")
                    }
                    Text(store.isComposing ? "Đang phân tích & ghép…" : "AI Phân tích & Thêm SFX")
                        .fontWeight(.semibold)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isComposing || store.videoURL == nil)
        }
    }

    private func modePicker(menu: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Kiểu ghép âm thanh").font(.caption.bold())
            if menu {
                Picker("", selection: $store.videoSFXMode) {
                    ForEach(VideoSFXMode.allCases) { m in Text(m.label).tag(m) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            } else {
                Picker("", selection: $store.videoSFXMode) {
                    ForEach(VideoSFXMode.allCases) { m in Text(m.label).tag(m) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func densityPicker(menu: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Mật độ SFX").font(.caption.bold())
            if menu {
                Picker("", selection: $store.videoSFXDensity) {
                    ForEach(VideoSFXDensity.allCases) { d in Text(d.label).tag(d) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            } else {
                Picker("", selection: $store.videoSFXDensity) {
                    ForEach(VideoSFXDensity.allCases) { d in Text(d.label).tag(d) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    // MARK: - Bottom Deck: Synchronized Multi-Track Stack Directly Under Video

    private var bottomStackTimelineDeck: some View {
        VStack(spacing: 0) {
            timelineToolbar
            Divider().opacity(0.4)
            synchronizedTimelineTracks
        }
    }

    private var timelineToolbar: some View {
        AdaptiveRow { compact in timelineToolbarRow(compact: compact) }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.black.opacity(0.24))
    }

    private func timelineToolbarRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 7 : 10) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill").foregroundStyle(Theme.accent)
                if !compact {
                    Text("Stack dưới Video")
                        .font(.callout.bold())
                        .fixedSize()
                }
                Pill(text: "\(store.stack.count) lớp", color: Theme.accent)
            }

            Button {
                showQuickInsert.toggle()
            } label: {
                LiveTime(cursor: cursor) { t in
                    Label(compact ? "Thêm SFX" : "Thêm SFX tại \(formatTimePrecise(t))", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .popover(isPresented: $showQuickInsert, arrowEdge: .bottom) {
                QuickInsertSFXPopover(insertTime: activeTime)
                    .environmentObject(store)
                    .environmentObject(audio)
            }

            Button {
                showExplain = true
            } label: {
                Label("Vì sao AI chọn?", systemImage: "questionmark.bubble")
                    .font(.caption.weight(.semibold))
                    .compactLabel(compact)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.stack.isEmpty || store.videoAnalysis == nil)
            .help("Xem từng lớp SFX/nhạc bám vào mốc nào trên video, khớp cảnh ra sao và đổi sang âm khác")

            Divider().frame(height: 18)

            Toggle(compact ? "Điểm cắt" : "Bắt điểm cắt", isOn: $store.snapToVideoCuts)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.caption)
                .help("Khi kéo lớp âm thanh, tự hút chính xác vào các điểm chuyển cảnh / chớp sáng của video")

            Toggle(compact ? "Nhịp" : "Bắt nhịp", isOn: $store.stackSnap)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.caption)

            Divider().frame(height: 18)

            Button("Vừa khung") {
                fitZoom(for: videoDuration)
            }
            .controlSize(.mini)
            .help("Thu phóng timeline vừa khít toàn bộ thời lượng video")

            Image(systemName: "minus.magnifyingglass").font(.caption).foregroundStyle(.secondary)
            Slider(value: $pps, in: 12...180)
                .controlSize(.small)
                .frame(width: compact ? 60 : 82)
            Image(systemName: "plus.magnifyingglass").font(.caption).foregroundStyle(.secondary)

            Spacer()

            if store.isExporting {
                HStack(spacing: 6) {
                    ProgressView(value: store.exportProgress).frame(width: 90)
                    Text("\(Int(store.exportProgress * 100))%").font(.caption.monospacedDigit())
                }
            } else {
                if store.videoURL != nil {
                    Button {
                        store.exportVideoWithSFX()
                    } label: {
                        Label(compact ? "Xuất Video" : "Xuất Video kèm SFX…", systemImage: "film.fill")
                            .fontWeight(.medium)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(videoCyan)
                    .foregroundStyle(.white)
                    .controlSize(.small)
                    .help("Xuất ra file Video MP4/MOV đã ghép hoàn chỉnh các lớp SFX & nhạc")
                }

                Button { store.exportFCPXML() } label: { Label("FCPXML", systemImage: "film").compactLabel(compact) }
                    .controlSize(.small)
                    .disabled(store.stack.isEmpty && store.videoURL == nil)
                    .help("Xuất timeline (gồm cả video + từng lớp SFX riêng lẻ) sang Final Cut Pro / DaVinci Resolve")

                Button { store.exportStack() } label: { Label("Xuất WAV", systemImage: "square.and.arrow.up").compactLabel(compact) }
                    .controlSize(.small)
                    .disabled(store.stack.isEmpty)
                    .help("Xuất WAV")
            }

            Menu {
                Button("Mở bàn Stack toàn màn hình") { store.selection = .stack }
                Button("Bỏ tắt tiếng tất cả lớp") {
                    for i in store.stack.indices { store.stack[i].muted = false }
                }
                if store.previousStack != nil {
                    Button("Hoàn tác bản phối trước") { store.undoArrangement() }
                }
                Divider()
                Button("Xoá tất cả lớp Stack", role: .destructive) {
                    audio.stopStack()
                    store.previousStack = store.stack
                    store.stack.removeAll()
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    // MARK: - Clip editing (split / delete / undo)

    private var clipTrackHeader: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(Color.blue).frame(width: 4, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text("Clip video").font(.system(size: 11.5, weight: .semibold))
                Text("\(store.videoClips.count) clip · \(formatTimePrecise(store.timelineDuration))")
                    .font(.system(size: 9.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 2)
            Group {
                Button { store.openAddVideoClipsPanel() } label: { Image(systemName: "plus") }
                    .help("Thêm clip vào cuối timeline")
                Button { store.splitVideoClip(at: activeTime) } label: { Image(systemName: "scissors") }
                    .keyboardShortcut("b", modifiers: [.command])
                    .help("Tách clip tại đầu phát (⌘B)")
                Button {
                    if let id = store.selectedVideoClipID { store.deleteVideoClip(id) }
                } label: { Image(systemName: "trash") }
                    .keyboardShortcut(.delete, modifiers: [.command])
                    .disabled(store.selectedVideoClipID == nil || store.videoClips.count < 2)
                    .help("Xoá clip đang chọn, phần sau tự dồn lại (⌘⌫)")
                Button {
                    if let id = store.selectedVideoClipID { store.duplicateVideoClip(id) }
                } label: { Image(systemName: "plus.square.on.square") }
                    .disabled(store.selectedVideoClipID == nil)
                    .help("Nhân bản clip đang chọn")
                Button { store.undoVideoTimelineEdit() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(store.videoTimelineUndo.isEmpty)
                    .help("Hoàn tác thao tác dựng gần nhất (⌥⌘Z)")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .font(.system(size: 11))
        }
    }

    private var synchronizedTimelineTracks: some View {
        GeometryReader { outerGeo in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    // Left Pinned Track Headers
                    VStack(spacing: 0) {
                        HStack {
                            Text("Thời gian").font(.caption.bold()).foregroundStyle(.secondary)
                            Spacer()
                            Text(store.projectKey.shortName)
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: rulerH)

                        if store.videoURL != nil {
                            clipTrackHeader
                                .padding(.horizontal, 8)
                                .frame(height: clipTrackH)
                            Divider().opacity(0.35)

                            // Filmstrip track header
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2).fill(videoCyan).frame(width: 4, height: 38)
                                Image(systemName: "film").foregroundStyle(videoCyan)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Hình ảnh & Điểm cắt")
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text(store.videoAnalysis.map { "\($0.shots.count) cảnh · \($0.events.count) mốc" } ?? "Đang nhận dạng…")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .frame(height: filmstripH)
                            Divider().opacity(0.35)

                            // Original Video Audio track header
                            if store.videoAnalysis?.hasAudio == true {
                                HStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 2).fill(Color.mint).frame(width: 4, height: 30)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Âm thanh gốc Video")
                                            .font(.system(size: 11, weight: .semibold))
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            Button { audio.videoMuted.toggle() } label: {
                                                Text("M")
                                                    .font(.system(size: 9.5, weight: .heavy))
                                                    .frame(width: 17, height: 15)
                                                    .background(RoundedRectangle(cornerRadius: 3).fill(audio.videoMuted ? Color.orange : Color.primary.opacity(0.1)))
                                                    .foregroundStyle(audio.videoMuted ? .black : .secondary)
                                            }
                                            .buttonStyle(.plain)
                                            Slider(value: $audio.videoVolume, in: 0...1)
                                                .controlSize(.mini)
                                                .disabled(audio.videoMuted)
                                        }
                                    }
                                }
                                .padding(.horizontal, 8)
                                .frame(height: origAudioH)
                                Divider().opacity(0.35)
                            }
                        }

                        // Stack Lanes Headers
                        ForEach($store.stack) { $lane in
                            LaneHeader(lane: $lane)
                                .frame(height: laneH)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    store.selectedItemID = lane.itemID
                                }
                            Divider().opacity(0.3)
                        }
                    }
                    .frame(width: headerW)
                    .background(Color.black.opacity(0.18))

                    Divider()

                    // Right Scrollable Synchronized Tracks
                    ScrollView(.horizontal) {
                        let markers = store.snapToVideoCuts ? (store.videoAnalysis?.snapTimes ?? []) : []
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                // 1. Time Ruler (scrubbing seeks video live!)
                                Ruler(pps: pps, width: contentWidth, gridStep: store.stackSnap ? gridStep : nil, cursor: cursor)
                                    .frame(width: contentWidth, height: rulerH)
                                    .contentShape(Rectangle())
                                    .gesture(
                                        DragGesture(minimumDistance: 0)
                                            .onChanged { v in
                                                let t = max(0, Double(v.location.x) / pps)
                                                if !audio.isStackPlaying {
                                                    cursor = t
                                                    audio.seekVideo(to: t)
                                                }
                                            }
                                            .onEnded { v in
                                                scrub(to: max(0, Double(v.location.x) / pps))
                                            }
                                    )

                                // 2. Video Filmstrip + Detected Event Pins
                                if store.videoURL != nil {
                                    VideoClipTrack(
                                        clips: store.videoClips,
                                        selectedID: store.selectedVideoClipID,
                                        pps: pps,
                                        width: contentWidth,
                                        onSelect: { store.selectedVideoClipID = $0 },
                                        onSeek: { t in scrub(to: t) },
                                        onTrim: { id, s, e in store.trimVideoClip(id, sourceStart: s, sourceEnd: e) },
                                        onMove: { id, pos in store.moveVideoClip(id, to: pos) }
                                    )
                                    .frame(width: contentWidth, height: clipTrackH)
                                    Divider().opacity(0.35)

                                    VideoFilmstripTrack(
                                        analysis: store.videoAnalysis,
                                        duration: videoDuration,
                                        pps: pps,
                                        width: contentWidth,
                                        onSeek: { t in scrub(to: t) }
                                    )
                                    .frame(width: contentWidth, height: filmstripH)
                                    Divider().opacity(0.35)

                                    // 3. Original Video Audio Envelope
                                    if let va = store.videoAnalysis, va.hasAudio {
                                        VideoOriginalAudioTrack(
                                            peaks: va.audioPeaks,
                                            duration: va.duration,
                                            pps: pps,
                                            muted: audio.videoMuted || audio.videoVolume < 0.01
                                        )
                                        .frame(width: contentWidth, height: origAudioH)
                                        Divider().opacity(0.35)
                                    }
                                }

                                // 4. Stack SFX & Music Lanes
                                if store.stack.isEmpty {
                                    HStack(spacing: 10) {
                                        Image(systemName: "wand.and.stars").foregroundStyle(videoCyan)
                                        Text("Bấm “AI Phân tích & Thêm SFX” phía trên để AI tự đặt các lớp SFX khớp điểm cắt video, hoặc kéo thả âm thanh từ Thư viện vào dòng thời gian này.")
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 18)
                                    .frame(width: max(680, contentWidth), height: 110, alignment: .leading)
                                } else {
                                    ForEach($store.stack) { $lane in
                                        LaneTrack(
                                            lane: $lane,
                                            pps: pps,
                                            width: contentWidth,
                                            gridStep: store.stackSnap ? gridStep : nil,
                                            snapPoints: markers
                                        )
                                        .frame(width: contentWidth, height: laneH)
                                        Divider().opacity(0.3)
                                    }
                                }
                            }

                            // Unified Playhead spanning Filmstrip + Original Audio + all Stack Lanes
                            StackPlayhead(pps: pps, cursor: cursor)
                                .allowsHitTesting(false)
                        }
                        .frame(width: contentWidth, alignment: .topLeading)
                        .dropDestination(for: URL.self) { urls, loc in
                            var ok = false
                            let vids = urls.filter { LibraryStore.isVideoFile($0) }
                            if !vids.isEmpty {
                                // Dropped video goes in at the clip boundary nearest the drop point.
                                let t = max(0, Double(loc.x) / pps)
                                let starts = store.videoClips.startTimes
                                let ends = zip(starts, store.videoClips).map { $0 + $1.length }
                                let edges = [0.0] + ends
                                let at = edges.indices.min(by: { abs(edges[$0] - t) < abs(edges[$1] - t) }) ?? store.videoClips.count
                                store.addVideoClips(vids, at: at)
                                return true
                            }
                            for u in urls {
                                if let (it, r) = store.item(forURL: u) {
                                    var off = max(0, Double(loc.x) / pps)
                                    if store.snapToVideoCuts, let va = store.videoAnalysis {
                                        let tol = max(0.06, 9.0 / max(10, pps))
                                        if let near = va.snapTimes.min(by: { abs($0 - off) < abs($1 - off) }), abs(near - off) <= tol {
                                            off = near
                                        }
                                    } else if store.stackSnap {
                                        off = (off / gridStep).rounded() * gridStep
                                    }
                                    let ov: Int? = (r != nil && r != store.resolved(it).root) ? r : nil
                                    store.addToStack(it, at: (off * 100).rounded() / 100, keyOverride: ov)
                                    ok = true
                                }
                            }
                            return ok
                        }
                    }
                }
            }
            .onAppear {
                timelineViewportWidth = max(420, outerGeo.size.width - headerW)
                if let d = store.videoAnalysis?.duration, d > 1 {
                    fitZoom(for: d)
                }
            }
            .onChange(of: outerGeo.size.width) { _, nw in
                timelineViewportWidth = max(420, nw - headerW)
            }
        }
    }
}

// MARK: - Video Filmstrip + Detected Event Markers Track

struct VideoFilmstripTrack: View {
    let analysis: VideoAnalysis?
    let duration: Double
    let pps: Double
    let width: CGFloat
    let onSeek: (Double) -> Void

    var body: some View {
        let vidW = max(16, CGFloat(duration * pps))
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.black.opacity(0.35))

            // Filmstrip frames
            if let va = analysis, !va.filmstrip.isEmpty {
                let count = va.filmstrip.count
                let cellW = vidW / CGFloat(count)
                HStack(spacing: 0) {
                    ForEach(Array(va.filmstrip.enumerated()), id: \.element.id) { _, thumb in
                        Image(nsImage: thumb.image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: max(2, cellW), height: 50)
                            .clipped()
                            .overlay(Rectangle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5))
                    }
                }
                .frame(width: vidW, height: 50, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.cyan.opacity(0.45), lineWidth: 1)
                )
                .padding(.top, 3)
            } else {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.cyan.opacity(0.12))
                    .frame(width: vidW, height: 50)
                    .overlay(
                        Text("Đang trích xuất dải khung hình…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    )
                    .padding(.top, 3)
            }

            // Event Markers overlaid on exact cut/motion/flash/title timestamps
            if let va = analysis {
                ForEach(va.events) { ev in
                    let x = CGFloat(ev.time * pps)
                    ZStack(alignment: .top) {
                        Rectangle()
                            .fill(ev.kind.color.opacity(0.85))
                            .frame(width: 1.5, height: 52)
                        Image(systemName: ev.kind.icon)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(3)
                            .background(Circle().fill(ev.kind.color))
                            .shadow(radius: 2)
                            .offset(y: 2)
                    }
                    .offset(x: max(0, x - 7), y: 2)
                    .onTapGesture { onSeek(ev.time) }
                    .help("\(ev.kind.label) @ \(formatTimePrecise(ev.time)) — \(ev.detail)")
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onEnded { v in
                    onSeek(max(0, min(duration, Double(v.location.x) / pps)))
                }
        )
    }
}

// MARK: - Original Video Audio Envelope Track

struct VideoOriginalAudioTrack: View {
    let peaks: [Float]
    let duration: Double
    let pps: Double
    let muted: Bool

    var body: some View {
        let vidW = max(16, CGFloat(duration * pps))
        ZStack(alignment: .leading) {
            Rectangle().fill(Color.black.opacity(0.2))
            Canvas { ctx, size in
                guard !peaks.isEmpty else { return }
                let barW = max(1.5, vidW / CGFloat(peaks.count) - 1.0)
                let step = vidW / CGFloat(peaks.count)
                let midY = size.height * 0.5
                let maxH = size.height - 8
                let color = muted ? Color.gray.opacity(0.32) : Color.mint.opacity(0.75)

                for (i, p) in peaks.enumerated() {
                    let x = CGFloat(i) * step
                    guard x <= size.width else { break }
                    let h = max(2, CGFloat(p) * maxH)
                    let rect = CGRect(x: x, y: midY - h * 0.5, width: barW, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
            }
            .frame(width: vidW, height: 40)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.mint.opacity(muted ? 0.03 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.mint.opacity(muted ? 0.12 : 0.3), lineWidth: 1)
            )
        }
    }
}

// MARK: - Quick Insert SFX at Current Video Frame Popover

struct QuickInsertSFXPopover: View {
    let insertTime: Double
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    @State private var query = ""
    @State private var roleFilter = "sfx"

    private var results: [SoundItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return store.items.filter { it in
            if roleFilter == "sfx" {
                let r = SoundRole.of(it)
                if r == .pad || r == .melody || r == .rhythm || r == .drumLoop { return false }
            } else if roleFilter == "added" {
                if !it.id.hasPrefix("my:") { return false }
            }
            if q.isEmpty { return true }
            return it.searchBlob.contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Chèn âm thanh tại \(formatTimePrecise(insertTime))")
                    .font(.headline)
                Spacer()
                Picker("", selection: $roleFilter) {
                    Text("SFX").tag("sfx")
                    Text("Kho riêng").tag("added")
                    Text("Tất cả").tag("all")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 195)
            }

            TextField("Tìm whoosh, hit, boom, riser, transition…", text: $query)
                .textFieldStyle(.roundedBorder)

            List(results.prefix(80)) { it in
                HStack(spacing: 8) {
                    Image(systemName: CategoryStyle.icon(for: it.category))
                        .foregroundStyle(CategoryStyle.color(for: it.category))
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(it.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            if it.id.hasPrefix("my:") {
                                Text(it.pack)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(Color.cyan)
                            }
                        }
                        Text("\(it.category) · \(String(format: "%.1fs", it.duration))")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        audio.togglePreview(url: store.resolved(it).url)
                    } label: {
                        Image(systemName: audio.isPreviewPlaying && audio.previewURL == store.resolved(it).url ? "stop.circle.fill" : "play.circle")
                    }
                    .buttonStyle(.plain)
                    .help("Nghe thử")

                    Button("Chèn") {
                        let role = SoundRole.of(it)
                        let aligned = VideoSFXComposer.alignOffset(
                            for: it,
                            targetTime: insertTime,
                            alignment: "auto",
                            requestedLength: it.duration,
                            videoDuration: max(insertTime + it.duration + 2, store.videoAnalysis?.duration ?? 60)
                        )
                        var lane = StackLane(
                            itemID: it.id,
                            offset: (aligned.offset * 100).rounded() / 100,
                            volume: min(1.2, 0.82 * SoundProfiler.shared.levelGain(it)),
                            length: aligned.length,
                            fadeIn: aligned.fadeIn,
                            fadeOut: aligned.fadeOut,
                            note: role == .riser
                                ? "Riser căn đỉnh trúng mốc \(formatTimePrecise(insertTime))"
                                : "Đặt thủ công tại mốc \(formatTimePrecise(insertTime))"
                        )
                        lane.keyOverride = store.keyOverrides[it.id]
                        store.stack.append(lane)
                        store.showToast("Đã chèn “\(it.name)” tại \(formatTimePrecise(insertTime))")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .listStyle(.plain)
        }
        .padding(12)
        .frame(width: 440, height: 390)
    }
}


/// Re-renders only its own content when the playback clock ticks, so heavy parents don't redraw at 30 fps.
struct LiveTime<Content: View>: View {
    let cursor: Double
    @ViewBuilder let content: (Double) -> Content
    @EnvironmentObject var audio: AudioManager
    @EnvironmentObject var clock: PlaybackClock

    var body: some View {
        content(audio.isStackPlaying ? clock.stackTime : cursor)
    }
}
