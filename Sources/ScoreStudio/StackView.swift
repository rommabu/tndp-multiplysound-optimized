import SwiftUI

struct StackView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    @State private var pps: Double = 40   // pixels per second
    @State private var cursor: Double = 0

    private let rulerH: CGFloat = 26
    private let laneH: CGFloat = 66
    private let headerW: CGFloat = 250

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            if store.stack.isEmpty {
                emptyState
            } else {
                timeline
            }
        }
    }

    // MARK: Header

    private var header: some View {
        AdaptiveRow { compact in headerRow(compact: compact) }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
    }

    private func headerRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Stack").font(.title3.bold())
                Text("\(store.projectKey.shortName) · \(formatTime(store.stackLength))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize()
            .help("Xếp lớp như Lego – mọi lớp tự đổi sang tông \(store.projectKey.name)")
            Spacer()
            if store.videoURL != nil {
                Button {
                    store.selection = .videoSFX
                } label: {
                    Label("Xem cùng Video", systemImage: "film.stack").compactLabel(compact)
                }
                .buttonStyle(.bordered)
                .tint(Color.cyan)
                .help("Mở giao diện Stack nằm ngay dưới khung hình Video")
            }
            Button {
                if audio.isStackPlaying { audio.stopStack() } else { store.playStack(from: cursor) }
            } label: {
                Label(audio.isStackPlaying ? "Dừng" : "Phát", systemImage: audio.isStackPlaying ? "stop.fill" : "play.fill")
                    .frame(width: compact ? nil : 64)
            }
            .buttonStyle(.borderedProminent)
            .help("Phát / dừng Stack (⇧⌘P)")
            .disabled(store.stack.isEmpty)
            Button { cursor = 0; if audio.isStackPlaying { store.playStack(from: 0) } } label: {
                Image(systemName: "backward.end.fill")
            }
            .help("Về đầu")
            Toggle(isOn: $audio.loopStack) { Image(systemName: "repeat") }
                .toggleStyle(.button)
                .help("Lặp Stack")
            Divider().frame(height: 22)
            Toggle("Bắt lưới", isOn: $store.stackSnap).toggleStyle(.checkbox)
            Stepper(value: $store.stackGridBPM, in: 40...220) {
                Text("\(store.stackGridBPM) BPM").font(.caption.monospacedDigit())
            }
            .help("Lưới theo nhịp – kéo lớp sẽ bắt vào phách")
            Divider().frame(height: 22)
            Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
            Slider(value: $pps, in: 10...160).frame(width: compact ? 60 : 80)
            Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
            Divider().frame(height: 22)
            if store.isExporting {
                ProgressView(value: store.exportProgress).frame(width: 80)
            } else {
                Button { store.exportStack() } label: { Label("Xuất WAV", systemImage: "square.and.arrow.up").compactLabel(compact) }
                    .fixedSize()
                    .disabled(store.stack.isEmpty)
                Button { store.exportFCPXML() } label: { Label("FCPXML", systemImage: "film").compactLabel(compact) }
                    .fixedSize()
                    .disabled(store.stack.isEmpty)
                    .help("Xuất timeline nhiều lớp sang Final Cut Pro / DaVinci Resolve")
            }
            Menu {
                Button("Xoá tất cả lớp", role: .destructive) { audio.stopStack(); store.stack.removeAll() }
                Button("Dồn tất cả về 0s") { for i in store.stack.indices { store.stack[i].offset = 0 } }
                Button("Xếp nối tiếp nhau") {
                    var t = 0.0
                    for i in store.stack.indices {
                        store.stack[i].offset = t
                        let it = store.item(store.stack[i].itemID)
                        t += it.map { store.stack[i].effectiveLength(fileDuration: $0.duration) } ?? 0
                    }
                }
                Button("Bỏ tắt tiếng tất cả") { for i in store.stack.indices { store.stack[i].muted = false } }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 52))
                .foregroundStyle(Theme.accent)
            Text("Stack đang trống").font(.title2.bold())
            Text("Chồng Pad + Riff + Rhythm + Drums + Hit để dựng một đoạn nhạc phim riêng.\nTất cả lớp luôn cùng tông dự án – đổi tông là cả Stack đổi theo.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Label("Bấm ⊕ trên một âm hoặc nhấn A trong danh sách", systemImage: "plus.square.on.square")
                Label("Hoặc kéo âm từ danh sách thả vào mục “Stack” ở sidebar", systemImage: "hand.draw")
                Label("Xuất ra một file WAV đã mix (có limiter) để dùng trong timeline", systemImage: "square.and.arrow.up")
            }
            .font(.callout)
            .padding(14)
            .panel()
            Button("Đi tới thư viện") { store.selection = .all }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Timeline

    private var contentWidth: CGFloat {
        CGFloat(max(store.stackLength + 12, 40) * pps)
    }

    private var gridStep: Double { 60.0 / Double(max(40, store.stackGridBPM)) }

    private var timeline: some View {
        ScrollView(.vertical) {
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Text("\(store.stack.count) lớp").font(.caption.bold()).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: rulerH)
                    ForEach($store.stack) { $lane in
                        LaneHeader(lane: $lane)
                            .frame(height: laneH)
                        Divider().opacity(0.3)
                    }
                }
                .frame(width: headerW)
                .background(Color.black.opacity(0.15))

                Divider()

                ScrollView(.horizontal) {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            Ruler(pps: pps, width: contentWidth, gridStep: store.stackSnap ? gridStep : nil, cursor: cursor)
                                .frame(width: contentWidth, height: rulerH)
                                .contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                                    cursor = max(0, Double(v.location.x) / pps)
                                    if audio.isStackPlaying { store.playStack(from: cursor) }
                                })
                            ForEach($store.stack) { $lane in
                                LaneTrack(lane: $lane, pps: pps, width: contentWidth,
                                          gridStep: store.stackSnap ? gridStep : nil)
                                    .frame(width: contentWidth, height: laneH)
                                Divider().opacity(0.3)
                            }
                        }
                        StackPlayhead(pps: pps, cursor: cursor)
                            .allowsHitTesting(false)
                    }
                    .frame(width: contentWidth, alignment: .topLeading)
                    .dropDestination(for: URL.self) { urls, loc in
                        var ok = false
                        for u in urls {
                            if let (it, r) = store.item(forURL: u) {
                                var off = max(0, Double(loc.x) / pps)
                                if store.stackSnap { off = (off / gridStep).rounded() * gridStep }
                                let ov: Int? = (r != nil && r != store.resolved(it).root) ? r : nil
                                store.addToStack(it, at: off, keyOverride: ov)
                                ok = true
                            }
                        }
                        return ok
                    }
                }
            }
        }
    }
}

// MARK: - Lane header

struct LaneHeader: View {
    @Binding var lane: StackLane
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        if let (item, r) = store.resolved(lane: lane) {
            let color = CategoryStyle.color(for: item.category)
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(item.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        if item.hasKeys {
                            Menu {
                                Button("Theo tông dự án") { lane.keyOverride = nil }
                                Divider()
                                ForEach(item.availableRoots, id: \.self) { root in
                                    Button(PitchClass.longName(root)) { lane.keyOverride = root }
                                }
                            } label: {
                                Text((r.root.map { PitchClass.name($0) } ?? "–") + (lane.keyOverride != nil ? " •" : ""))
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .help("Tông của lớp này")
                        }
                    }
                    HStack(spacing: 6) {
                        Button { lane.muted.toggle() } label: {
                            Text("M").font(.system(size: 10, weight: .heavy))
                                .frame(width: 18, height: 16)
                                .background(RoundedRectangle(cornerRadius: 3).fill(lane.muted ? Color.orange : Color.primary.opacity(0.1)))
                                .foregroundStyle(lane.muted ? .black : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Tắt tiếng lớp")
                        Slider(value: $lane.volume, in: 0...1.2)
                            .controlSize(.mini)
                        Text(String(format: "%.1fs", lane.offset))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                        Menu {
                            Button("Nghe riêng lớp này") { store.audio.playPreview(url: r.url) }
                            Button("Nhân đôi") { store.duplicateLane(lane.id) }
                            Button("Về 0s") { lane.offset = 0 }
                            Menu("Fade in") {
                                ForEach([0.0, 0.5, 1, 2, 4], id: \.self) { v in
                                    Button(v == 0 ? "Tắt" : "\(v.formatted())s") { lane.fadeIn = v == 0 ? nil : v }
                                }
                            }
                            Menu("Fade out") {
                                ForEach([0.0, 0.5, 1, 2, 4], id: \.self) { v in
                                    Button(v == 0 ? "Tắt" : "\(v.formatted())s") { lane.fadeOut = v == 0 ? nil : v }
                                }
                            }
                            if lane.length != nil { Button("Phát hết file (bỏ cắt)") { lane.length = nil } }
                            Divider()
                            Button("Xoá lớp", role: .destructive) { store.removeLane(lane.id) }
                        } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
            .padding(.horizontal, 8)
            .opacity(lane.muted ? 0.5 : 1)
        } else {
            HStack {
                Text("Âm không còn trong thư viện").font(.caption).foregroundStyle(.secondary)
                Button("Xoá") { store.removeLane(lane.id) }.controlSize(.small)
            }
        }
    }
}

// MARK: - Lane track

struct LaneTrack: View {
    @Binding var lane: StackLane
    let pps: Double
    let width: CGFloat
    let gridStep: Double?
    var snapPoints: [Double] = []
    @EnvironmentObject var store: LibraryStore
    @GestureState private var dragDX: CGFloat = 0
    @GestureState private var trimDX: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            GridBackground(pps: pps, gridStep: gridStep, markerTimes: snapPoints)
            if let (item, r) = store.resolved(lane: lane) {
                let color = CategoryStyle.color(for: item.category)
                let effLen = lane.effectiveLength(fileDuration: item.duration)
                let liveLen = max(0.3, min(item.duration, effLen + Double(trimDX) / pps))
                let w = max(8, CGFloat(liveLen * pps))
                let fullW = max(8, CGFloat(item.duration * pps))
                let liveOffset = snapped(lane.offset + Double(dragDX) / pps)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(color.opacity(lane.muted ? 0.08 : 0.22))
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(color.opacity(dragDX != 0 ? 1 : 0.6), lineWidth: dragDX != 0 ? 2 : 1)
                    AsyncWaveform(url: r.url, color: color, baseOpacity: lane.muted ? 0.3 : 0.85, barWidth: 1.5, gap: 1)
                        .frame(width: fullW - 6, alignment: .leading)
                        .padding(.horizontal, 3)
                        .padding(.top, 16)
                        .padding(.bottom, 4)
                        .frame(width: w, alignment: .leading)
                        .clipped()
                    FadeOverlay(fadeIn: (lane.fadeIn ?? 0) * pps, fadeOut: (lane.fadeOut ?? 0) * pps)
                        .allowsHitTesting(false)
                    Text(item.name + (r.root.map { " · \(PitchClass.name($0))" } ?? ""))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.top, 3)
                    // trim handle
                    Rectangle()
                        .fill(color.opacity(0.001))
                        .frame(width: 8)
                        .overlay(Rectangle().fill(color.opacity(0.7)).frame(width: 2).padding(.vertical, 14))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .updating($trimDX) { v, s, _ in s = v.translation.width }
                                .onEnded { v in
                                    let nl = max(0.3, min(item.duration, effLen + Double(v.translation.width) / pps))
                                    lane.length = nl >= item.duration - 0.02 ? nil : nl
                                }
                        )
                        .help("Kéo để cắt ngắn / kéo dài lớp")
                }
                .frame(width: w, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .offset(x: CGFloat(liveOffset * pps), y: 5)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .updating($dragDX) { v, s, _ in s = v.translation.width }
                        .onEnded { v in lane.offset = snapped(lane.offset + Double(v.translation.width) / pps) }
                )
                .help(lane.note ?? item.name)
            }
        }
        .clipped()
    }

    private func snapped(_ t: Double) -> Double {
        let v = max(0, t)
        // Magnetic snap to video cuts/events first (within ~9 pixels)
        if !snapPoints.isEmpty {
            let tol = max(0.06, 9.0 / max(10, pps))
            if let nearest = snapPoints.min(by: { abs($0 - v) < abs($1 - v) }), abs(nearest - v) <= tol {
                return (nearest * 100).rounded() / 100
            }
        }
        guard let g = gridStep, g > 0 else { return (v * 100).rounded() / 100 }
        return (v / g).rounded() * g
    }
}

struct FadeOverlay: View {
    let fadeIn: Double
    let fadeOut: Double
    var body: some View {
        Canvas { ctx, size in
            if fadeIn > 1 {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: 0))
                p.addLine(to: CGPoint(x: min(fadeIn, size.width), y: 0))
                p.addLine(to: CGPoint(x: 0, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(.black.opacity(0.35)))
            }
            if fadeOut > 1 {
                var p = Path()
                p.move(to: CGPoint(x: size.width, y: 0))
                p.addLine(to: CGPoint(x: max(0, size.width - fadeOut), y: 0))
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(.black.opacity(0.35)))
            }
        }
    }
}

struct GridBackground: View {
    let pps: Double
    let gridStep: Double?
    var markerTimes: [Double] = []
    var body: some View {
        Canvas { ctx, size in
            let secStep = pps >= 30 ? 1.0 : 5.0
            var t = 0.0
            while CGFloat(t * pps) < size.width {
                let x = CGFloat(t * pps)
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(.primary.opacity(0.06)), lineWidth: 1)
                t += secStep
            }
            if let g = gridStep, g * pps >= 6 {
                var b = 0
                var tt = 0.0
                while CGFloat(tt * pps) < size.width {
                    let x = CGFloat(tt * pps)
                    let bar = b % 4 == 0
                    var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(p, with: .color(Theme.accent.opacity(bar ? 0.16 : 0.05)), lineWidth: 1)
                    b += 1
                    tt += g
                }
            }
            for mt in markerTimes {
                let x = CGFloat(mt * pps)
                guard x >= 0, x <= size.width else { continue }
                var p = Path()
                p.move(to: CGPoint(x: x, y: 0))
                p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(Color.cyan.opacity(0.18)),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
    }
}

struct Ruler: View {
    let pps: Double
    let width: CGFloat
    let gridStep: Double?
    let cursor: Double
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.25)))
            let labelEvery: Double = pps >= 60 ? 1 : pps >= 25 ? 2 : 5
            var t = 0.0
            while CGFloat(t * pps) < size.width {
                let x = CGFloat(t * pps)
                let major = t.truncatingRemainder(dividingBy: labelEvery) == 0
                var p = Path(); p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x, y: size.height - (major ? 10 : 5)))
                ctx.stroke(p, with: .color(.primary.opacity(major ? 0.5 : 0.25)), lineWidth: 1)
                if major {
                    ctx.draw(Text(formatTime(t)).font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary),
                             at: CGPoint(x: x + 3, y: 8), anchor: .leading)
                }
                t += 1
            }
            let cx = CGFloat(cursor * pps)
            var tri = Path()
            tri.move(to: CGPoint(x: cx - 5, y: size.height - 8))
            tri.addLine(to: CGPoint(x: cx + 5, y: size.height - 8))
            tri.addLine(to: CGPoint(x: cx, y: size.height))
            tri.closeSubpath()
            ctx.fill(tri, with: .color(Theme.accent))
        }
        .help("Bấm để đặt điểm bắt đầu phát")
    }
}

struct StackPlayhead: View {
    let pps: Double
    let cursor: Double
    @EnvironmentObject var audio: AudioManager
    @EnvironmentObject var clock: PlaybackClock
    var body: some View {
        GeometryReader { geo in
            let t = audio.isStackPlaying ? clock.stackTime : cursor
            Rectangle()
                .fill(audio.isStackPlaying ? Color.white : Theme.accent.opacity(0.7))
                .frame(width: 1.5, height: geo.size.height)
                .offset(x: CGFloat(t * pps))
        }
    }
}
