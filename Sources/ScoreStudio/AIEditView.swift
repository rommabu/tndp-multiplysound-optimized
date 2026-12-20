import SwiftUI
import AppKit

/// AI Edit: footage bin on the left, picture and timeline in the middle, chat with the AI editor on the right.
struct AIEditView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    @StateObject private var session = AIEditSession.shared
    @State private var cursor: Double = 0
    @State private var binTargeted = false

    var body: some View {
        HSplitView {
            footageBin
                .frame(minWidth: 210, idealWidth: 250, maxWidth: 340)
            VStack(spacing: 0) {
                monitor
                Divider()
                timeline
            }
            .frame(minWidth: 440)
            chat
                .frame(minWidth: 300, idealWidth: 360, maxWidth: 520)
        }
    }

    // MARK: Footage bin

    private var footageBin: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Footage", systemImage: "film.stack").font(.headline)
                Spacer()
                Button { session.openFootagePanel() } label: { Image(systemName: "plus") }
                    .help("Thêm file video")
            }
            .padding(10)
            Divider()
            if session.footage.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Thả các file video vào đây").foregroundStyle(.secondary)
                    Button("Chọn file…") { session.openFootagePanel() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(session.footage) { f in
                        footageRow(f)
                    }
                }
                .listStyle(.inset)
            }
        }
        .background(binTargeted ? Color.orange.opacity(0.08) : Color.clear)
        .dropDestination(for: URL.self) { urls, _ in
            session.addFootage(urls)
            return urls.contains { LibraryStore.isVideoFile($0) }
        } isTargeted: { binTargeted = $0 }
    }

    private func footageRow(_ f: Footage) -> some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.4))
                if let img = f.analysis?.filmstrip.first?.image {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                } else if f.analysis == nil && !f.status.hasPrefix("Lỗi") {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 56, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(f.id).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.orange)
                    Text(f.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                }
                Text(f.status).font(.system(size: 10)).foregroundStyle(f.status.hasPrefix("Lỗi") ? .red : .secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contextMenu {
            Button("Nối cả file vào cuối timeline") { store.addVideoClips([f.url]) }
            Button("Hiện trong Finder") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
            Divider()
            Button("Bỏ khỏi danh sách", role: .destructive) { session.removeFootage(f.id) }
        }
        .onTapGesture(count: 2) { store.addVideoClips([f.url]) }
        .help("Bấm đúp để nối cả file vào cuối timeline")
    }

    // MARK: Monitor + transport

    private var monitor: some View {
        VStack(spacing: 8) {
            ZStack {
                VideoPlayerSurface(player: audio.videoPlayer)
                if store.videoClips.isEmpty {
                    Text("Ra lệnh cho AI ở khung chat bên phải để dựng timeline")
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 8) {
                Button {
                    if audio.isStackPlaying { audio.stopStack() } else { store.playStack(from: cursor >= store.timelineDuration - 0.1 ? 0 : cursor) }
                } label: {
                    Label(audio.isStackPlaying ? "Dừng" : "Phát", systemImage: audio.isStackPlaying ? "stop.fill" : "play.fill")
                        .frame(minWidth: 60)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(store.videoClips.isEmpty)

                LiveTime(cursor: cursor) { t in
                    Text("\(formatTimePrecise(t)) / \(formatTimePrecise(store.timelineDuration))")
                        .font(.system(size: 11.5, design: .monospaced))
                }

                Spacer()

                Button { store.undoVideoTimelineEdit() } label: { Label("Hoàn tác", systemImage: "arrow.uturn.backward") }
                    .disabled(store.videoTimelineUndo.isEmpty)
                    .help("Hoàn tác bước dựng gần nhất của AI hoặc của bạn (⌥⌘Z ở Video AI SFX)")

                Button { store.selection = .videoSFX } label: { Label("Thêm SFX…", systemImage: "film.stack.fill") }
                    .disabled(store.videoClips.isEmpty)
                    .help("Mở bản dựng này trong Video AI SFX để AI thêm âm thanh")

                Button { store.exportVideoWithSFX() } label: { Label("Xuất video", systemImage: "square.and.arrow.up") }
                    .disabled(store.videoClips.isEmpty || store.isExporting)
            }
            .controlSize(.small)
        }
        .padding(10)
    }

    // MARK: Timeline (same clip track as the Video studio, fitted to the width)

    private var timeline: some View {
        GeometryReader { geo in
            let dur = max(1, store.timelineDuration)
            let pps = max(8, Double(geo.size.width - 24) / dur)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Timeline").font(.caption.bold()).foregroundStyle(.secondary)
                    Text("\(store.videoClips.count) clip").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("Kéo mép để cắt bớt · kéo thân để đổi thứ tự · ⌘B tách ở Video AI SFX")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                VideoClipTrack(
                    clips: store.videoClips,
                    selectedID: store.selectedVideoClipID,
                    pps: pps,
                    width: CGFloat(dur * pps) + 4,
                    onSelect: { store.selectedVideoClipID = $0 },
                    onSeek: { t in cursor = t; audio.seekVideo(to: t) },
                    onTrim: { id, s, e in store.trimVideoClip(id, sourceStart: s, sourceEnd: e) },
                    onMove: { id, pos in store.moveVideoClip(id, to: pos) }
                )
                .frame(height: 34)
                if let id = store.selectedVideoClipID, store.videoClips.contains(where: { $0.id == id }) {
                    HStack {
                        Button("Xoá clip") { store.deleteVideoClip(id) }.disabled(store.videoClips.count < 2)
                        Button("Nhân bản") { store.duplicateVideoClip(id) }
                        Button("Tách ở đầu phát") { store.splitVideoClip(at: audio.isStackPlaying ? audio.clock.stackTime : cursor) }
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(height: 96)
    }

    // MARK: Chat

    private var chat: some View {
        VStack(spacing: 0) {
            HStack {
                Label("AI Editor", systemImage: "wand.and.rays").font(.headline)
                Spacer()
                Text(store.hasClaudeCLI ? "Claude · \(store.claudeModel)" : "Offline")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(session.messages) { m in
                            bubble(m).id(m.id)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: session.messages.count) { _, _ in
                    if let last = session.messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            Divider()
            if session.isWorking {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(session.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button("Huỷ") { session.cancel() }.controlSize(.small)
                }
                .padding(.horizontal, 10).padding(.top, 6)
            }
            HStack(alignment: .bottom, spacing: 6) {
                TextField("Ra lệnh cho AI, ví dụ: dựng bản 20 giây nhịp nhanh", text: $session.draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)
                    .onSubmit { session.send(store: store) }
                Button { session.send(store: store) } label: { Image(systemName: "paperplane.fill") }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(session.isWorking || session.draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(10)
        }
    }

    @ViewBuilder
    private func bubble(_ m: AIEditMessage) -> some View {
        switch m.role {
        case .system:
            Text(m.text).font(.callout).foregroundStyle(.secondary)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(m.text).font(.callout)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.22)))
                    .textSelection(.enabled)
            }
        case .ai:
            VStack(alignment: .leading, spacing: 6) {
                Text(m.text).font(.callout).textSelection(.enabled)
                if !m.clipNotes.isEmpty {
                    DisclosureGroup("Vì sao chọn \(m.clipNotes.count) đoạn này") {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(m.clipNotes, id: \.self) { Text($0).font(.caption) }
                        }
                        .textSelection(.enabled)
                    }
                    .font(.caption)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
            .padding(.trailing, 30)
        }
    }
}
