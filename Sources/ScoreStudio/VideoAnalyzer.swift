import Foundation
import AVFoundation
import Vision
import AppKit
import CoreGraphics
import SwiftUI

// MARK: - Video analysis models

struct VideoEvent: Identifiable, Codable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case cut
        case motionPeak
        case flash
        case titleCard
        case fade
        case audioPeak

        var label: String {
            switch self {
            case .cut: return "Chuyển cảnh"
            case .motionPeak: return "Chuyển động mạnh"
            case .flash: return "Chớp sáng / Va chạm"
            case .titleCard: return "Tiêu đề / Logo"
            case .fade: return "Fade sáng/tối"
            case .audioPeak: return "Đỉnh âm gốc"
            }
        }

        var icon: String {
            switch self {
            case .cut: return "scissors"
            case .motionPeak: return "bolt.fill"
            case .flash: return "sparkles"
            case .titleCard: return "textformat"
            case .fade: return "circle.lefthalf.filled"
            case .audioPeak: return "waveform.path.ecg"
            }
        }

        var color: Color {
            switch self {
            case .cut: return Color.cyan
            case .motionPeak: return Color.orange
            case .flash: return Color.yellow
            case .titleCard: return Color.pink
            case .fade: return Color.purple
            case .audioPeak: return Color.green
            }
        }
    }

    var id = UUID()
    var time: Double
    var kind: Kind
    var strength: Double      // 0..1
    var detail: String
}

struct VideoShot: Identifiable, Hashable {
    var id = UUID()
    var index: Int
    var start: Double
    var end: Double
    var tags: [String]        // raw Vision identifiers
    var viTags: [String]      // localized Vietnamese scene tags
    var motion: Double        // 0..1
    var brightness: Double    // 0..1
    var ocrText: String?
    var summary: String
    var keyframeTime: Double
    var jpegData: Data?
}

struct VideoThumbnail: Identifiable {
    let id = UUID()
    let time: Double
    let image: NSImage
    let jpegData: Data?
}

struct VideoAnalysis {
    let url: URL
    let duration: Double
    let width: Int
    let height: Int
    let fps: Double
    let hasAudio: Bool
    let audioPeaks: [Float]
    let meanAudioRMS: Double
    let detectedMusicKey: MusicalKey?
    let detectedMusicBPM: Int?
    let events: [VideoEvent]
    let shots: [VideoShot]
    let filmstrip: [VideoThumbnail]
    let dominantViTags: [String]
    let overviewSummary: String
    /// Where someone is talking in the original audio (Apple SoundAnalysis).
    var speechRanges: [ClosedRange<Double>] = []

    var cutTimes: [Double] {
        events.filter { $0.kind == .cut }.map(\.time)
    }

    var snapTimes: [Double] {
        events.map(\.time).sorted()
    }
}

// MARK: - Video Analyzer (AVFoundation + Apple Vision + Audio DSP)

enum VideoAnalyzer {
    enum AnalyzeError: LocalizedError {
        case noVideoTrack
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "Tệp không có luồng hình ảnh video hợp lệ."
            case .unreadable(let m): return "Không thể đọc video: \(m)"
            }
        }
    }

    private struct FrameMetric {
        let time: Double
        let histDiff: Double
        let motion: Double
        let luma: Double
        let lumaDelta: Double
    }

    private static let visionTagMap: [(String, String)] = [
        ("night", "ban đêm"), ("dark", "tối / u ám"), ("shadow", "bóng tối"),
        ("car", "xe cộ"), ("vehicle", "phương tiện"), ("automobile", "ô tô"), ("motorcycle", "xe máy"),
        ("road", "đường sá"), ("highway", "cao tốc"), ("street", "đường phố"),
        ("city", "đô thị"), ("urban", "thành phố"), ("building", "toà nhà"), ("skyscraper", "cao ốc"),
        ("sky", "bầu trời"), ("cloud", "mây"), ("sunset", "hoàng hôn"), ("sunrise", "bình minh"),
        ("ocean", "đại dương"), ("sea", "biển"), ("beach", "bãi biển"), ("water", "mặt nước"), ("river", "sông"), ("rain", "mưa"),
        ("forest", "rừng"), ("tree", "cây cối"), ("woods", "rừng cây"), ("jungle", "rừng rậm"),
        ("mountain", "núi non"), ("cliff", "vách đá"), ("desert", "sa mạc"), ("snow", "tuyết"), ("ice", "băng giá"), ("fog", "sương mù"),
        ("fire", "lửa"), ("flame", "ngọn lửa"), ("smoke", "khói"), ("explosion", "cháy nổ"),
        ("person", "nhân vật"), ("people", "con người"), ("crowd", "đám đông"), ("portrait", "cận cảnh người"),
        ("sport", "thể thao"), ("stadium", "sân vận động"), ("running", "chạy / tốc độ"), ("action", "hành động"),
        ("stage", "sân khấu"), ("concert", "biểu diễn"), ("neon", "ánh đèn neon"), ("light", "ánh sáng"),
        ("indoor", "trong nhà"), ("room", "căn phòng"), ("office", "văn phòng"),
        ("outdoor", "ngoài trời"), ("nature", "thiên nhiên"), ("landscape", "phong cảnh"),
        ("wedding", "lễ cưới"), ("celebration", "lễ hội"), ("food", "ẩm thực"),
        ("computer", "công nghệ"), ("screen", "màn hình"), ("robot", "khoa học viễn tưởng"),
        ("animal", "động vật"), ("bird", "chim"), ("aircraft", "máy bay"), ("drone", "flycam"),
    ]

    static func analyze(url: URL, progress: (@Sendable (String, Double) -> Void)? = nil) async throws -> VideoAnalysis {
        try await analyze(asset: AVURLAsset(url: url), url: url, videoComposition: nil, displaySize: nil, progress: progress)
    }

    /// Analyzes any asset, such as the composition of a multi-clip timeline. `url` only names it;
    /// `videoComposition` (when the timeline needs one, ideally a small one) is used for frames so they
    /// look as they play; `displaySize` is the timeline's real frame size.
    static func analyze(asset: AVAsset, url: URL, videoComposition: AVVideoComposition?, displaySize: CGSize?,
                        progress: (@Sendable (String, Double) -> Void)? = nil) async throws -> VideoAnalysis {
        progress?("Đang đọc thông số video…", 0.05)
        let durCM = try await asset.load(.duration)
        let duration = max(0.2, CMTimeGetSeconds(durCM))
        guard duration.isFinite, duration > 0.1 else {
            throw AnalyzeError.unreadable("Thời lượng video không hợp lệ")
        }

        let vTracks = try await asset.loadTracks(withMediaType: .video)
        guard let vTrack = vTracks.first else { throw AnalyzeError.noVideoTrack }

        let natSize = (try? await vTrack.load(.naturalSize)) ?? CGSize(width: 1920, height: 1080)
        let prefTransform = (try? await vTrack.load(.preferredTransform)) ?? .identity
        let transformed = displaySize ?? natSize.applying(prefTransform)
        let width = max(1, Int(abs(transformed.width).rounded()))
        let height = max(1, Int(abs(transformed.height).rounded()))
        let nomFPS = Double((try? await vTrack.load(.nominalFrameRate)) ?? 30)
        let fps = nomFPS > 1 ? nomFPS : 30.0

        let aTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let hasAudio = !aTracks.isEmpty

        progress?("Đang quét khung hình, phát hiện điểm cắt & chuyển động…", 0.15)
        let metrics = scanVisualMetrics(asset: asset, videoTrack: vTrack, videoComposition: videoComposition, duration: duration)

        progress?("Đang phân tích cảnh quay & tạo dải phim (filmstrip)…", 0.45)
        var detectedEvents = detectVisualEvents(from: metrics, duration: duration)

        let cutTimes = detectedEvents.filter { $0.kind == .cut }.map(\.time).sorted()
        let shotRanges = buildShotRanges(cutTimes: cutTimes, duration: duration)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.videoComposition = videoComposition
        generator.maximumSize = CGSize(width: 384, height: 216)
        let tol = CMTime(seconds: 0.08, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tol
        generator.requestedTimeToleranceAfter = tol

        // Filmstrip thumbnails (10..18 frames evenly across timeline)
        let stripCount = min(18, max(8, Int((duration / 2.0).rounded())))
        var filmstrip: [VideoThumbnail] = []
        for idx in 0..<stripCount {
            let t = min(max(0, (Double(idx) + 0.5) * duration / Double(stripCount)), max(0, duration - 0.05))
            if let cg = copyCGImage(generator: generator, at: t) {
                let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                filmstrip.append(VideoThumbnail(time: t, image: nsImg, jpegData: jpegData(from: cg, quality: 0.55)))
            }
        }

        progress?("Đang nhận dạng nội dung cảnh & chữ/logo bằng Apple Vision…", 0.65)
        var shots: [VideoShot] = []
        var tagCounts: [String: Int] = [:]

        // Pick up to 14 shots for deep Vision classification (evenly distributed if > 14)
        let visionIndices: Set<Int>
        if shotRanges.count <= 14 {
            visionIndices = Set(shotRanges.indices)
        } else {
            var s = Set<Int>([0, shotRanges.count - 1])
            let strideVal = Double(shotRanges.count - 1) / 12.0
            for k in 1...12 { s.insert(min(shotRanges.count - 1, Int((Double(k) * strideVal).rounded()))) }
            visionIndices = s
        }

        for (idx, range) in shotRanges.enumerated() {
            let (sStart, sEnd) = range
            let mid = (sStart + sEnd) * 0.5
            let slice = metrics.filter { $0.time >= sStart && $0.time <= sEnd }
            let avgMotion: Double = slice.isEmpty ? 0.15 : min(1.0, (slice.map(\.motion).reduce(0, +) / Double(slice.count)) * 5.5)
            let avgLuma: Double = slice.isEmpty ? 0.45 : (slice.map(\.luma).reduce(0, +) / Double(slice.count))

            var rawTags: [String] = []
            var viTags: [String] = []
            var ocrText: String? = nil
            var keyframeJPEG: Data? = nil

            if visionIndices.contains(idx), let cg = copyCGImage(generator: generator, at: mid) {
                keyframeJPEG = jpegData(from: cg, quality: 0.62)
                let (vRaw, vVi, textFound) = classifyFrameWithVision(cg)
                rawTags = vRaw
                viTags = vVi
                ocrText = textFound
                for vt in vVi { tagCounts[vt, default: 0] += 1 }

                if let txt = textFound, !txt.isEmpty {
                    let nearExisting = detectedEvents.contains { $0.kind == .titleCard && abs($0.time - sStart) < 1.2 }
                    if !nearExisting {
                        detectedEvents.append(VideoEvent(
                            time: sStart,
                            kind: .titleCard,
                            strength: 0.9,
                            detail: "Xuất hiện chữ/logo: “\(txt)”"
                        ))
                    }
                }
            }

            if avgLuma < 0.18 && !viTags.contains("tối / u ám") {
                viTags.append("tối / u ám")
            } else if avgLuma > 0.72 && !viTags.contains("ánh sáng") {
                viTags.append("sáng rực")
            }
            if avgMotion > 0.62 && !viTags.contains("hành động") {
                viTags.append("nhịp nhanh")
            }

            let motionDesc = avgMotion > 0.6 ? "chuyển động nhanh" : (avgMotion > 0.28 ? "chuyển động vừa" : "khung hình tĩnh/chậm")
            let tagPart = viTags.isEmpty ? "cảnh quay" : viTags.prefix(3).joined(separator: ", ")
            let ocrPart = ocrText.map { " · chữ “\($0)”" } ?? ""
            let summary = "Cảnh \(idx + 1) (\(formatTimePrecise(sStart))–\(formatTimePrecise(sEnd))): \(tagPart), \(motionDesc)\(ocrPart)"

            shots.append(VideoShot(
                index: idx + 1,
                start: sStart,
                end: sEnd,
                tags: rawTags,
                viTags: viTags,
                motion: avgMotion,
                brightness: avgLuma,
                ocrText: ocrText,
                summary: summary,
                keyframeTime: mid,
                jpegData: keyframeJPEG
            ))
        }

        // Also check near-end frame (last 1.2s) for end-card logo if the last shot was long
        if let lastShot = shots.last, lastShot.end - lastShot.start > 3.5, duration > 3.0 {
            let tailT = max(lastShot.start + 1.0, duration - 1.1)
            if let cg = copyCGImage(generator: generator, at: tailT) {
                let (_, _, tailText) = classifyFrameWithVision(cg)
                if let txt = tailText, !txt.isEmpty, txt != lastShot.ocrText {
                    let nearExisting = detectedEvents.contains { $0.kind == .titleCard && abs($0.time - tailT) < 1.5 }
                    if !nearExisting {
                        detectedEvents.append(VideoEvent(
                            time: max(0, tailT - 0.3),
                            kind: .titleCard,
                            strength: 0.92,
                            detail: "Logo / chữ cuối video: “\(txt)”"
                        ))
                    }
                }
            }
        }

        // Audio analysis
        var audioPeaks: [Float] = []
        var speech: [ClosedRange<Double>] = []
        var meanRMS: Double = 0
        var detectedKey: MusicalKey? = nil
        var detectedBPM: Int? = nil

        if hasAudio {
            progress?("Đang phân tích âm thanh gốc của video…", 0.85)
            let audioRes = analyzeAudioTrack(asset: asset, audioTracks: aTracks, duration: duration)
            audioPeaks = audioRes.peaks
            progress?("Đang tìm đoạn có lời thoại…", 0.9)
            speech = SpeechDetector.detect(asset: asset, audioTracks: aTracks)
            meanRMS = audioRes.meanRMS
            detectedKey = audioRes.key
            detectedBPM = audioRes.bpm
            for ap in audioRes.impactEvents {
                // Only add audioPeak if not right on top of an existing visual cut/flash
                if !detectedEvents.contains(where: { abs($0.time - ap.time) < 0.25 }) {
                    detectedEvents.append(ap)
                }
            }
        }

        detectedEvents.sort { $0.time < $1.time }

        let dominantViTags = tagCounts.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key < $1.key
        }.prefix(6).map(\.key)

        let cutCount = detectedEvents.filter { $0.kind == .cut }.count
        let motionCount = detectedEvents.filter { $0.kind == .motionPeak }.count
        let titleCount = detectedEvents.filter { $0.kind == .titleCard }.count
        var summaryParts: [String] = [
            "\(shots.count) cảnh quay",
            "\(cutCount) điểm chuyển cảnh",
        ]
        if motionCount > 0 { summaryParts.append("\(motionCount) cao trào chuyển động") }
        if titleCount > 0 { summaryParts.append("\(titleCount) cảnh tiêu đề/logo") }
        if !dominantViTags.isEmpty { summaryParts.append("bối cảnh: \(dominantViTags.prefix(4).joined(separator: ", "))") }
        if let k = detectedKey { summaryParts.append("âm gốc nghiêng tông \(k.shortName)") }
        let speechSecs = speech.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
        if speechSecs > 0.5 { summaryParts.append(String(format: "có thoại %.0fs", speechSecs)) }

        progress?("Hoàn tất nhận dạng video!", 1.0)
        return VideoAnalysis(
            url: url,
            duration: duration,
            width: width,
            height: height,
            fps: fps,
            hasAudio: hasAudio,
            audioPeaks: audioPeaks,
            meanAudioRMS: meanRMS,
            detectedMusicKey: detectedKey,
            detectedMusicBPM: detectedBPM,
            events: detectedEvents,
            shots: shots,
            filmstrip: filmstrip,
            dominantViTags: dominantViTags,
            overviewSummary: summaryParts.joined(separator: " · "),
            speechRanges: speech
        )
    }

    // MARK: - Visual Frame Reader

    private static func scanVisualMetrics(asset: AVAsset, videoTrack: AVAssetTrack, videoComposition: AVVideoComposition?, duration: Double) -> [FrameMetric] {
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let settings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160,
            kCVPixelBufferHeightKey as String: 90,
        ]
        let output: AVAssetReaderOutput
        if let vc = videoComposition {
            // The composition already renders small; only the pixel format is asked for here.
            let o = AVAssetReaderVideoCompositionOutput(
                videoTracks: [videoTrack],
                videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            o.videoComposition = vc
            o.alwaysCopiesSampleData = false
            output = o
        } else {
            let o = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: settings)
            o.alwaysCopiesSampleData = false
            output = o
        }
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        let minStep = max(0.08, duration / 340.0)
        var lastTime = -10.0
        var prevHist: [Float]? = nil
        var prevGrid: [Float]? = nil
        var prevLuma: Double? = nil
        var out: [FrameMetric] = []

        while reader.status == .reading, let sb = output.copyNextSampleBuffer() {
            let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
            guard pts.isFinite, pts >= 0 else { continue }
            if pts - lastTime < minStep { continue }
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            lastTime = pts

            let (hist, grid, luma) = extractFrameFeatures(pb)
            var hDiff = 0.0
            var mot = 0.0
            var lDelta = 0.0
            if let ph = prevHist, let pg = prevGrid, let pl = prevLuma {
                var hd: Float = 0
                for i in 0..<hist.count { hd += abs(hist[i] - ph[i]) }
                hDiff = Double(hd) * 0.5

                var md: Float = 0
                for i in 0..<grid.count { md += abs(grid[i] - pg[i]) }
                mot = Double(md) / Double(max(1, grid.count))
                lDelta = luma - pl
            }
            prevHist = hist
            prevGrid = grid
            prevLuma = luma
            out.append(FrameMetric(time: pts, histDiff: hDiff, motion: mot, luma: luma, lumaDelta: lDelta))
        }
        if reader.status == .reading { reader.cancelReading() }
        return out
    }

    private static func extractFrameFeatures(_ pb: CVPixelBuffer) -> ([Float], [Float], Double) {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }

        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        guard let base = CVPixelBufferGetBaseAddress(pb), w > 0, h > 0 else {
            return ([Float](repeating: 0, count: 48), [Float](repeating: 0, count: 144), 0)
        }
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        var hist = [Float](repeating: 0, count: 48)
        let gxCount = 16, gyCount = 9
        var grid = [Float](repeating: 0, count: gxCount * gyCount)
        var gridN = [Int](repeating: 0, count: gxCount * gyCount)
        var totalLuma: Double = 0
        var sampleCount = 0

        // Step by 2 pixels for ultra-fast scan (~3,600 samples per frame)
        var y = 0
        while y < h {
            let row = ptr + y * bpr
            let gy = min(gyCount - 1, (y * gyCount) / h)
            var x = 0
            while x < w {
                let px = row + x * 4
                let b = Int(px[0])
                let g = Int(px[1])
                let r = Int(px[2])
                hist[r >> 4] += 1
                hist[16 + (g >> 4)] += 1
                hist[32 + (b >> 4)] += 1

                let l = Float(0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)) / 255.0
                let cell = gy * gxCount + min(gxCount - 1, (x * gxCount) / w)
                grid[cell] += l
                gridN[cell] += 1
                totalLuma += Double(l)
                sampleCount += 1
                x += 2
            }
            y += 2
        }

        let inv = sampleCount > 0 ? 1.0 / Float(sampleCount * 3) : 0
        for i in 0..<48 { hist[i] *= inv * 3.0 }
        for i in 0..<grid.count where gridN[i] > 0 { grid[i] /= Float(gridN[i]) }
        let meanLuma = sampleCount > 0 ? totalLuma / Double(sampleCount) : 0
        return (hist, grid, meanLuma)
    }

    private static func detectVisualEvents(from metrics: [FrameMetric], duration: Double) -> [VideoEvent] {
        guard metrics.count >= 4 else { return [] }
        var events: [VideoEvent] = []

        // 1. Adaptive Hard Cut threshold using median + MAD
        let diffs = metrics.dropFirst().map(\.histDiff).sorted()
        let median = diffs[diffs.count / 2]
        let absDevs = diffs.map { abs($0 - median) }.sorted()
        let mad = max(0.025, absDevs[absDevs.count / 2])
        let cutThresh = max(0.22, min(0.50, median + 3.2 * mad))

        var lastCutT = -5.0
        var cutIndices = Set<Int>()
        for i in 1..<(metrics.count - 1) {
            let m = metrics[i]
            guard m.time > 0.22, m.time < duration - 0.15 else { continue }
            let isLocalPeak = m.histDiff >= metrics[i - 1].histDiff && m.histDiff >= metrics[i + 1].histDiff
            // Also detect sharp visual jump when color stays monochromatic (e.g. black-to-white cut) via motion+luma jump
            let sharpJump = m.histDiff >= cutThresh || (m.motion > 0.26 && abs(m.lumaDelta) > 0.24)
            if isLocalPeak && sharpJump && (m.time - lastCutT >= 0.36) {
                let strength = min(1.0, max(0.3, (m.histDiff - median) / max(0.2, 0.75 - median)))
                events.append(VideoEvent(
                    time: (m.time * 100).rounded() / 100,
                    kind: .cut,
                    strength: strength,
                    detail: strength > 0.72 ? "Cắt cảnh mạnh (đổi khung hình lớn)" : "Chuyển cảnh (hard cut)"
                ))
                lastCutT = m.time
                cutIndices.insert(i)
            }
        }

        // 2. Flash / Impact detection (sudden brightness spike/drop)
        var lastFlashT = -5.0
        for i in 1..<metrics.count {
            let m = metrics[i]
            if abs(m.lumaDelta) >= 0.24 && (m.time - lastFlashT >= 0.75) && !cutIndices.contains(i) {
                events.append(VideoEvent(
                    time: (m.time * 100).rounded() / 100,
                    kind: .flash,
                    strength: min(1.0, abs(m.lumaDelta) * 2.2),
                    detail: m.lumaDelta > 0 ? "Chớp sáng mạnh trên khung hình" : "Sập tối đột ngột (impact drop)"
                ))
                lastFlashT = m.time
            }
        }

        // 3. Fade-in at opening / Fade-out at ending
        if let first = metrics.first, first.luma < 0.08 {
            if let brightIdx = metrics.firstIndex(where: { $0.time <= 4.0 && $0.luma > 0.20 }), brightIdx >= 2 {
                events.append(VideoEvent(
                    time: 0,
                    kind: .fade,
                    strength: 0.65,
                    detail: "Mở màn sáng dần từ nền tối (0s → \(formatTimePrecise(metrics[brightIdx].time)))"
                ))
            }
        }
        if let last = metrics.last, last.luma < 0.08, duration > 3.5 {
            if let dimStart = metrics.last(where: { $0.luma > 0.20 && duration - $0.time <= 4.0 }) {
                events.append(VideoEvent(
                    time: (dimStart.time * 100).rounded() / 100,
                    kind: .fade,
                    strength: 0.65,
                    detail: "Khép cảnh tối dần về cuối video"
                ))
            }
        }

        // 4. Sustained Motion Peaks (smoothed motion excluding single-frame hard-cut spikes)
        var cleanMotion = metrics.enumerated().map { idx, m -> Double in
            cutIndices.contains(idx) ? (idx > 0 ? metrics[idx - 1].motion : 0) : m.motion
        }
        if cleanMotion.count >= 3 {
            var smoothed = cleanMotion
            for i in 1..<(cleanMotion.count - 1) {
                smoothed[i] = (cleanMotion[i - 1] + cleanMotion[i] + cleanMotion[i + 1]) / 3.0
            }
            cleanMotion = smoothed
        }
        let meanMot = cleanMotion.reduce(0, +) / Double(max(1, cleanMotion.count))
        let motThresh = max(0.065, meanMot * 1.65)
        var lastMotT = -5.0
        for i in 1..<(cleanMotion.count - 1) {
            let v = cleanMotion[i]
            let t = metrics[i].time
            if v >= motThresh && v >= cleanMotion[i - 1] && v >= cleanMotion[i + 1] && (t - lastMotT >= 1.25) {
                let nearCut = events.contains { $0.kind == .cut && abs($0.time - t) < 0.28 }
                if !nearCut {
                    events.append(VideoEvent(
                        time: (t * 100).rounded() / 100,
                        kind: .motionPeak,
                        strength: min(1.0, v * 5.0),
                        detail: "Chuyển động nhanh / lia máy mạnh"
                    ))
                    lastMotT = t
                }
            }
        }

        return events.sorted { $0.time < $1.time }
    }

    private static func buildShotRanges(cutTimes: [Double], duration: Double) -> [(Double, Double)] {
        var bounds: [Double] = [0]
        for c in cutTimes where c - (bounds.last ?? 0) >= 0.45 && duration - c >= 0.35 {
            bounds.append(c)
        }
        bounds.append(duration)
        var ranges: [(Double, Double)] = []
        for i in 0..<(bounds.count - 1) {
            ranges.append((bounds[i], bounds[i + 1]))
        }
        // Cap at 24 macro-shots if video has hundreds of micro-cuts
        if ranges.count > 24 {
            let groupSize = Int(ceil(Double(ranges.count) / 20.0))
            var merged: [(Double, Double)] = []
            var idx = 0
            while idx < ranges.count {
                let endIdx = min(ranges.count - 1, idx + groupSize - 1)
                merged.append((ranges[idx].0, ranges[endIdx].1))
                idx = endIdx + 1
            }
            return merged
        }
        return ranges
    }

    // MARK: - Thumbnails & Apple Vision

    private static func copyCGImage(generator: AVAssetImageGenerator, at seconds: Double) -> CGImage? {
        let cm = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        return try? generator.copyCGImage(at: cm, actualTime: nil)
    }

    private static func jpegData(from cg: CGImage, quality: Double) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    private static func classifyFrameWithVision(_ cg: CGImage) -> ([String], [String], String?) {
        let classifyReq = VNClassifyImageRequest()
        let textReq = VNRecognizeTextRequest()
        textReq.recognitionLevel = .fast
        textReq.usesLanguageCorrection = false

        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([classifyReq, textReq])

        var rawTags: [String] = []
        var viTags: [String] = []
        if let results = classifyReq.results {
            for obs in results where obs.confidence >= 0.16 && rawTags.count < 6 {
                let id = obs.identifier.lowercased()
                rawTags.append(id)
                for (kw, vi) in visionTagMap where id.contains(kw) {
                    if !viTags.contains(vi) { viTags.append(vi) }
                }
            }
        }

        var prominentTexts: [String] = []
        if let textObs = textReq.results {
            for obs in textObs where obs.boundingBox.height >= 0.068 {
                if let top = obs.topCandidates(1).first, top.confidence >= 0.45 {
                    let clean = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if clean.count >= 2 && clean.count <= 42 {
                        prominentTexts.append(clean)
                    }
                }
            }
        }
        let joinedText = prominentTexts.isEmpty ? nil : String(prominentTexts.prefix(2).joined(separator: " ").prefix(48))
        return (rawTags, Array(viTags.prefix(4)), joinedText)
    }

    // MARK: - Audio Track Analysis

    private struct AudioScanResult {
        let peaks: [Float]
        let meanRMS: Double
        let key: MusicalKey?
        let bpm: Int?
        let impactEvents: [VideoEvent]
    }

    private static func analyzeAudioTrack(asset: AVAsset, audioTracks: [AVAssetTrack], duration: Double) -> AudioScanResult {
        let bucketCount = 240
        guard let reader = try? AVAssetReader(asset: asset) else {
            return AudioScanResult(peaks: [], meanRMS: 0, key: nil, bpm: nil, impactEvents: [])
        }
        let sampleRate: Double = 11025
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            return AudioScanResult(peaks: [], meanRMS: 0, key: nil, bpm: nil, impactEvents: [])
        }
        reader.add(output)
        guard reader.startReading() else {
            return AudioScanResult(peaks: [], meanRMS: 0, key: nil, bpm: nil, impactEvents: [])
        }

        let expectedTotal = max(1, Int(duration * sampleRate))
        var buckets = [Float](repeating: 0, count: bucketCount)
        let winSize = Int(sampleRate * 0.10) // 100ms RMS windows
        var winSumSq: Double = 0
        var winN = 0
        var rmsSeries: [(Double, Double)] = []
        var monoForKey: [Float] = []
        let maxKeySamples = Int(min(duration, 45.0) * sampleRate)
        monoForKey.reserveCapacity(min(expectedTotal, maxKeySamples))

        var globalSample = 0
        while reader.status == .reading, let sb = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            var lengthAtOffset = 0
            var totalLen = 0
            var dataPtr: UnsafeMutablePointer<Int8>? = nil
            let status = CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &lengthAtOffset,
                                                     totalLengthOut: &totalLen, dataPointerOut: &dataPtr)
            guard status == kCMBlockBufferNoErr, let raw = dataPtr, totalLen >= 4 else { continue }
            let count = totalLen / MemoryLayout<Float>.size
            let floats = UnsafeRawPointer(raw).assumingMemoryBound(to: Float.self)

            for i in 0..<count {
                let s = floats[i]
                let a = abs(s)
                let bIdx = min(bucketCount - 1, Int((Double(globalSample) / Double(expectedTotal)) * Double(bucketCount)))
                if bIdx >= 0 && a > buckets[bIdx] { buckets[bIdx] = a }

                if monoForKey.count < maxKeySamples { monoForKey.append(s) }

                winSumSq += Double(s * s)
                winN += 1
                if winN >= winSize {
                    let rms = sqrt(winSumSq / Double(winN))
                    let t = Double(globalSample) / sampleRate
                    rmsSeries.append((t, rms))
                    winSumSq = 0
                    winN = 0
                }
                globalSample += 1
            }
        }
        if reader.status == .reading { reader.cancelReading() }

        let maxPeak = buckets.max() ?? 0
        if maxPeak > 0.001 {
            for i in 0..<buckets.count { buckets[i] = min(1.0, buckets[i] / maxPeak) }
        }

        let meanRMS = rmsSeries.isEmpty ? 0 : rmsSeries.map(\.1).reduce(0, +) / Double(rmsSeries.count)
        var impacts: [VideoEvent] = []
        if rmsSeries.count >= 5 && meanRMS > 0.005 {
            let thresh = max(0.12, meanRMS * 2.35)
            var lastImpact = -5.0
            for i in 1..<(rmsSeries.count - 1) {
                let (t, r) = rmsSeries[i]
                let rise = r - rmsSeries[i - 1].1
                if r >= thresh && rise >= meanRMS * 0.9 && r >= rmsSeries[i + 1].1 && (t - lastImpact >= 1.5) {
                    impacts.append(VideoEvent(
                        time: (t * 100).rounded() / 100,
                        kind: .audioPeak,
                        strength: min(1.0, r / max(0.2, thresh * 1.4)),
                        detail: "Đỉnh âm thanh gốc trong video"
                    ))
                    lastImpact = t
                }
            }
        }

        var detKey: MusicalKey? = nil
        var detBPM: Int? = nil
        if meanRMS > 0.008 && monoForKey.count > Int(sampleRate * 3.5) {
            let chroma = KeyDetector.computeChroma(monoForKey, sr: sampleRate)
            let (k, conf, _) = KeyDetector.matchKey(chroma)
            if conf >= 0.25 { detKey = k }
            if let b = KeyDetector.estimateBPM(monoForKey, sr: sampleRate), b >= 60, b <= 190 {
                detBPM = Int(b.rounded())
            }
        }

        return AudioScanResult(peaks: buckets, meanRMS: meanRMS, key: detKey, bpm: detBPM, impactEvents: impacts)
    }
}
