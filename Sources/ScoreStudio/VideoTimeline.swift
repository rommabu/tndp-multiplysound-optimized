import Foundation
import AVFoundation
import CoreMedia
import SwiftUI
import AppKit

// MARK: - Multi-clip video timeline
//
// The Video studio used to hold exactly one file. A timeline is now an ordered list of clips, each
// playing a range of its source file, laid end to end (a magnetic primary storyline, like Final Cut).
// Playback, AI analysis and export all run on one AVComposition built from that list, so the rest of
// the app keeps seeing "one video" with a single time axis.

struct VideoClip: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: URL
    /// Range of the source file that plays, in source seconds.
    var sourceStart: Double
    var sourceEnd: Double
    /// Full length of the source file (upper bound for trimming).
    var sourceDuration: Double
    /// Colour look (LUTLibrary id) and how strongly it is applied, 0…1.
    var lutID: String? = nil
    var lutIntensity: Double = 1

    var length: Double { max(0, sourceEnd - sourceStart) }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var withoutLUT: VideoClip { var c = self; c.lutID = nil; return c }
    var isUntrimmed: Bool { sourceStart < 0.001 && sourceEnd > sourceDuration - 0.001 }

    static let minLength = 0.2
}

extension Array where Element == VideoClip {
    var totalDuration: Double { reduce(0) { $0 + $1.length } }

    /// Timeline start of every clip, same order.
    var startTimes: [Double] {
        var t = 0.0
        return map { c in defer { t += c.length }; return t }
    }

    /// Clip index under a timeline time (the last clip owns the very end).
    func index(at time: Double) -> Int? {
        guard !isEmpty else { return nil }
        var t = 0.0
        for (i, c) in enumerated() {
            if time < t + c.length { return i }
            t += c.length
        }
        return count - 1
    }

    /// Timeline time → (clip, time inside its source file).
    func sourceLocation(at time: Double) -> (clip: VideoClip, sourceTime: Double)? {
        guard let i = index(at: time) else { return nil }
        let start = startTimes[i]
        let c = self[i]
        return (c, c.sourceStart + Swift.min(c.length, Swift.max(0, time - start)))
    }

    /// Source location → timeline time in this layout. Prefers the clip with the same id (an edit
    /// that kept the clip), then any clip of the same file whose range still contains that moment
    /// (a clip that was split). nil when that footage is no longer on the timeline.
    func timelineTime(clipID: UUID, url: URL, sourceTime: Double) -> Double? {
        let starts = startTimes
        let candidates = indices.sorted { a, b in
            (self[a].id == clipID ? 0 : 1) < (self[b].id == clipID ? 0 : 1)
        }
        for i in candidates {
            let c = self[i]
            guard c.url == url else { continue }
            if sourceTime >= c.sourceStart - 0.0005 && sourceTime <= c.sourceEnd + 0.0005 {
                return starts[i] + (sourceTime - c.sourceStart)
            }
        }
        return nil
    }
}

enum VideoTimelineBuilder {
    struct Built {
        let asset: AVAsset
        let videoComposition: AVVideoComposition?
        let layout: Layout?
        let renderSize: CGSize
        let fps: Double

        /// The same picture at a small size, for fast frame analysis.
        func smallVideoComposition(maxWidth: CGFloat = 320) -> AVVideoComposition? {
            layout?.videoComposition(maxWidth: maxWidth)
        }
    }

    /// Where each clip sits and how its frame is turned upright; enough to render at any size.
    struct Layout {
        let trackID: CMPersistentTrackID
        struct Segment {
            let range: CMTimeRange
            let transform: CGAffineTransform
            let orientedSize: CGSize
            let sourceSize: CGSize
            let lutID: String?
            let lutIntensity: Double
        }
        let segments: [Segment]
        let renderSize: CGSize
        let fps: Double

        /// Letterboxes every clip into the first clip's frame, so mixed sizes and orientations play.
        func videoComposition(maxWidth: CGFloat? = nil) -> AVVideoComposition {
            let k = maxWidth.map { min(1, $0 / max(1, renderSize.width)) } ?? 1
            let out = CGSize(width: max(2, (renderSize.width * k / 2).rounded() * 2),
                             height: max(2, (renderSize.height * k / 2).rounded() * 2))
            func fit(_ seg: Segment) -> CGAffineTransform {
                let scale = min(out.width / max(1, seg.orientedSize.width),
                                out.height / max(1, seg.orientedSize.height))
                let dx = (out.width - seg.orientedSize.width * scale) / 2
                let dy = (out.height - seg.orientedSize.height * scale) / 2
                return seg.transform
                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(translationX: dx, y: dy))
            }
            // Any clip with a LUT: the custom compositor places and grades every frame.
            if segments.contains(where: { $0.lutID != nil }) {
                let vc = AVMutableVideoComposition()
                vc.customVideoCompositorClass = LUTCompositor.self
                vc.renderSize = out
                vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, Int(fps.rounded()))))
                vc.instructions = segments.map { seg in
                    LUTInstruction(timeRange: seg.range, trackID: trackID, transform: fit(seg), sourceSize: seg.sourceSize,
                                   renderSize: out, lutID: seg.lutID, intensity: seg.lutIntensity)
                }
                return vc
            }
            let instructions: [AVMutableVideoCompositionInstruction] = segments.map { seg in
                let t = fit(seg)
                let layer = AVMutableVideoCompositionLayerInstruction()
                layer.trackID = trackID
                layer.setTransform(t, at: seg.range.start)
                let ins = AVMutableVideoCompositionInstruction()
                ins.timeRange = seg.range
                ins.layerInstructions = [layer]
                return ins
            }
            let vc = AVMutableVideoComposition()
            vc.renderSize = out
            vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, Int(fps.rounded()))))
            vc.instructions = instructions
            return vc
        }
    }

    enum BuildError: LocalizedError {
        case empty
        case noVideo(String)
        var errorDescription: String? {
            switch self {
            case .empty: return "Timeline chưa có clip nào."
            case .noVideo(let n): return "Clip “\(n)” không có hình ảnh video."
            }
        }
    }

    static func makeClip(url: URL) async throws -> VideoClip {
        let asset = AVURLAsset(url: url)
        let d = CMTimeGetSeconds(try await asset.load(.duration))
        guard d.isFinite, d > 0.05 else { throw VideoAnalyzer.AnalyzeError.unreadable("Thời lượng không hợp lệ: \(url.lastPathComponent)") }
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw BuildError.noVideo(url.lastPathComponent) }
        return VideoClip(url: url, sourceStart: 0, sourceEnd: d, sourceDuration: d)
    }

    /// One composition for the whole timeline. A single clip that plays its whole file is returned as
    /// the plain file asset, so the common case decodes exactly as before.
    static func build(_ clips: [VideoClip]) async throws -> Built {
        guard !clips.isEmpty else { throw BuildError.empty }

        if clips.count == 1, clips[0].isUntrimmed, clips[0].lutID == nil {
            let asset = AVURLAsset(url: clips[0].url)
            let fps = Double((try? await asset.loadTracks(withMediaType: .video).first?.load(.nominalFrameRate)) ?? 30)
            return Built(asset: asset, videoComposition: nil, layout: nil, renderSize: .zero, fps: fps > 1 ? fps : 30)
        }

        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw BuildError.empty
        }
        var aTrack: AVMutableCompositionTrack? = nil

        typealias Segment = Layout.Segment
        var segments: [Segment] = []
        var renderSize: CGSize = .zero
        var fps: Double = 30
        var cursor = CMTime.zero
        var assets: [URL: AVURLAsset] = [:]

        for (i, clip) in clips.enumerated() {
            let asset = assets[clip.url] ?? AVURLAsset(url: clip.url)
            assets[clip.url] = asset
            guard let src = try await asset.loadTracks(withMediaType: .video).first else {
                throw BuildError.noVideo(clip.name)
            }
            let srcRange = CMTimeRange(
                start: CMTime(seconds: clip.sourceStart, preferredTimescale: 600),
                end: CMTime(seconds: clip.sourceEnd, preferredTimescale: 600)
            )
            try vTrack.insertTimeRange(srcRange, of: src, at: cursor)

            if let srcAudio = try await asset.loadTracks(withMediaType: .audio).first {
                if aTrack == nil {
                    aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                }
                try? aTrack?.insertTimeRange(srcRange, of: srcAudio, at: cursor)
            }

            let nat = try await src.load(.naturalSize)
            let pref = try await src.load(.preferredTransform)
            let oriented = nat.applying(pref)
            let size = CGSize(width: abs(oriented.width), height: abs(oriented.height))
            if i == 0 {
                renderSize = size
                let f = Double(try await src.load(.nominalFrameRate))
                fps = f > 1 ? f : 30
            }
            // Where an off-axis transform maps the frame (rotated phone footage), shift it back to the origin.
            let box = CGRect(origin: .zero, size: nat).applying(pref)
            let normalized = pref.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
            segments.append(Segment(range: CMTimeRange(start: cursor, duration: srcRange.duration),
                                    transform: normalized, orientedSize: size, sourceSize: nat,
                                    lutID: clip.lutID, lutIntensity: clip.lutIntensity))
            cursor = cursor + srcRange.duration
        }

        renderSize = CGSize(width: max(2, (renderSize.width / 2).rounded() * 2),
                            height: max(2, (renderSize.height / 2).rounded() * 2))
        let layout = Layout(trackID: vTrack.trackID, segments: segments, renderSize: renderSize, fps: fps)
        let vc = layout.videoComposition()

        return Built(asset: comp.copy() as! AVComposition, videoComposition: vc, layout: layout, renderSize: renderSize, fps: fps)
    }
}

// MARK: - Clip track (the editable storyline above the filmstrip)


struct VideoClipTrack: View {
    let clips: [VideoClip]
    let selectedID: UUID?
    let pps: Double
    let width: CGFloat
    let onSelect: (UUID) -> Void
    let onSeek: (Double) -> Void
    /// New played range of a clip, in source seconds.
    let onTrim: (UUID, Double, Double) -> Void
    /// Clip id and its position in the new order.
    let onMove: (UUID, Int) -> Void

    private enum TrimEdge { case leading, trailing }
    private struct TrimState { let id: UUID; let edge: TrimEdge; var delta: Double }
    private struct DragState { let id: UUID; var dx: CGFloat }

    @State private var trim: TrimState? = nil
    @State private var drag: DragState? = nil

    private static let palette: [Color] = [.blue, .indigo, .purple, .teal, .pink, .orange, .green, .brown]

    private func color(for c: VideoClip) -> Color {
        var h = 5381
        for u in c.url.path.unicodeScalars { h = (h &* 33) &+ Int(u.value) }
        return Self.palette[abs(h) % Self.palette.count]
    }

    /// Clips with the in-progress trim applied (so later clips slide live, like a magnetic timeline).
    private var shownClips: [VideoClip] {
        guard let t = trim, let i = clips.firstIndex(where: { $0.id == t.id }) else { return clips }
        var out = clips
        var c = out[i]
        switch t.edge {
        case .leading:
            c.sourceStart = min(max(0, c.sourceStart + t.delta), c.sourceEnd - VideoClip.minLength)
        case .trailing:
            c.sourceEnd = max(min(c.sourceDuration, c.sourceEnd + t.delta), c.sourceStart + VideoClip.minLength)
        }
        out[i] = c
        return out
    }

    var body: some View {
        let shown = shownClips
        let starts = shown.startTimes
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.black.opacity(0.28))
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { p in onSeek(max(0, Double(p.x) / pps)) }

            ForEach(Array(shown.enumerated()), id: \.element.id) { i, clip in
                let x = CGFloat(starts[i] * pps)
                let w = max(6, CGFloat(clip.length * pps))
                let isDragged = drag?.id == clip.id
                clipBlock(clip, width: w, selected: clip.id == selectedID)
                    .frame(width: w, height: 28)
                    .offset(x: x + (isDragged ? (drag?.dx ?? 0) : 0), y: 3)
                    .zIndex(isDragged ? 2 : 0)
                    .opacity(isDragged ? 0.85 : 1)
                    .gesture(moveGesture(clip, start: starts[i], shown: shown))
                    .simultaneousGesture(TapGesture().onEnded {
                        onSelect(clip.id)
                    })
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    @ViewBuilder
    private func clipBlock(_ clip: VideoClip, width w: CGFloat, selected: Bool) -> some View {
        let col = color(for: clip)
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(col.opacity(selected ? 0.75 : 0.5))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(selected ? Color.white : col.opacity(0.9), lineWidth: selected ? 2 : 1)
            if w > 44 {
                HStack(spacing: 4) {
                    Image(systemName: clip.lutID == nil ? "film" : "camera.filters").font(.system(size: 9, weight: .bold))
                    Text(clip.name).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 2)
                    if w > 120 {
                        Text(formatTimePrecise(clip.length))
                            .font(.system(size: 9.5, design: .monospaced))
                            .opacity(0.8)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
            }
            // Trim handles
            HStack(spacing: 0) {
                trimHandle(clip, edge: .leading)
                Spacer(minLength: 0)
                trimHandle(clip, edge: .trailing)
            }
        }
        .help("\(clip.name)\nDùng: \(formatTimePrecise(clip.sourceStart)) → \(formatTimePrecise(clip.sourceEnd)) của file gốc\nKéo hai mép để cắt bớt, kéo thân clip để đổi thứ tự")
    }

    private func trimHandle(_ clip: VideoClip, edge: TrimEdge) -> some View {
        let active = trim?.id == clip.id && trim?.edge == edge
        return Rectangle()
            .fill(Color.white.opacity(active ? 0.9 : 0.001))
            .frame(width: 7)
            .overlay(
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(0.75))
                    .frame(width: 2, height: 12)
            )
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        trim = TrimState(id: clip.id, edge: edge, delta: Double(v.translation.width) / pps)
                    }
                    .onEnded { _ in
                        defer { trim = nil }
                        guard let t = trim, let c = shownClips.first(where: { $0.id == t.id }) else { return }
                        onSelect(clip.id)
                        onTrim(c.id, c.sourceStart, c.sourceEnd)
                    }
            )
    }

    private func moveGesture(_ clip: VideoClip, start: Double, shown: [VideoClip]) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { v in
                guard clips.count > 1 else { return }
                drag = DragState(id: clip.id, dx: v.translation.width)
            }
            .onEnded { v in
                defer { drag = nil }
                guard clips.count > 1 else { return }
                let mid = start + clip.length / 2 + Double(v.translation.width) / pps
                let starts = shown.startTimes
                let position = shown.indices.filter { shown[$0].id != clip.id && starts[$0] + shown[$0].length / 2 < mid }.count
                onMove(clip.id, position)
            }
    }
}
