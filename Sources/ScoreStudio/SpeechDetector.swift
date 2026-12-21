import Foundation
import AVFoundation
import SoundAnalysis

// MARK: - Where is someone talking?
//
// Apple's built-in sound classifier (SoundAnalysis, on-device) labels each second of the video's own
// audio; windows labelled "speech" are merged into time ranges. The SFX engines use them to keep music
// and beds down under dialogue and to avoid hits on top of a line.

enum SpeechDetector {
    private final class Collector: NSObject, SNResultsObserving {
        var windows: [(start: Double, end: Double, conf: Double)] = []
        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult else { return }
            let conf = r.classification(forIdentifier: "speech")?.confidence ?? 0
            let s = CMTimeGetSeconds(r.timeRange.start)
            windows.append((s, s + CMTimeGetSeconds(r.timeRange.duration), conf))
        }
    }

    /// Speech ranges in seconds (merged, each at least `minLength` long).
    static func detect(asset: AVAsset, audioTracks: [AVAssetTrack], threshold: Double = 0.5,
                       minLength: Double = 0.6) -> [ClosedRange<Double>] {
        guard !audioTracks.isEmpty, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let sr = 16000.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sr,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: settings)
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 1, interleaved: false),
              let request = try? SNClassifySoundRequest(classifierIdentifier: .version1),
              reader.startReading() else { return [] }
        request.windowDuration = CMTime(seconds: 1.0, preferredTimescale: 48000)
        request.overlapFactor = 0.5
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let collector = Collector()
        guard (try? analyzer.add(request, withObserver: collector)) != nil else { return [] }

        var position: AVAudioFramePosition = 0
        while reader.status == .reading, let sb = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            var total = 0
            var ptr: UnsafeMutablePointer<Int8>? = nil
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &total,
                                              dataPointerOut: &ptr) == kCMBlockBufferNoErr, let raw = ptr else { continue }
            let frames = total / MemoryLayout<Float>.size
            guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
                  let dst = buf.floatChannelData?[0] else { continue }
            buf.frameLength = AVAudioFrameCount(frames)
            raw.withMemoryRebound(to: Float.self, capacity: frames) { dst.update(from: $0, count: frames) }
            analyzer.analyze(buf, atAudioFramePosition: position)
            position += AVAudioFramePosition(frames)
        }
        analyzer.completeAnalysis()

        var ranges: [ClosedRange<Double>] = []
        for w in collector.windows.sorted(by: { $0.start < $1.start }) where w.conf >= threshold {
            if let last = ranges.last, w.start <= last.upperBound + 0.6 {
                ranges[ranges.count - 1] = last.lowerBound...max(last.upperBound, w.end)
            } else {
                ranges.append(w.start...w.end)
            }
        }
        return ranges.filter { $0.upperBound - $0.lowerBound >= minLength }
    }
}

extension VideoAnalysis {
    /// Seconds of speech overlapping a range.
    func speechOverlap(_ start: Double, _ end: Double) -> Double {
        speechRanges.reduce(0) { $0 + max(0, min(end, $1.upperBound) - max(start, $1.lowerBound)) }
    }

    func isSpeech(at t: Double) -> Bool { speechRanges.contains { $0.contains(t) } }

    var speechTotal: Double { speechRanges.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) } }
}

/// Keeps added sound under the dialogue: beds and music that run over speech are turned down by
/// about 4.4 dB, and hits/whooshes that land on a spoken line by about 3 dB. Runs after every engine.
/// Relative, not a fixed cap, so the per-file level evening done when the layer was placed still holds.
enum SpeechGuard {
    static let bedScale: Float = 0.6
    static let accentScale: Float = 0.7
    static let longAccentScale: Float = 0.5
    static let accentCapOverSpeech: Float = 0.55

    static func apply(_ lanes: [StackLane], analysis a: VideoAnalysis, items: [SoundItem]) -> [StackLane] {
        guard !a.speechRanges.isEmpty else { return lanes }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        return lanes.map { lane in
            guard let it = byID[lane.itemID] else { return lane }
            let len = lane.effectiveLength(fileDuration: it.duration)
            guard len > 0 else { return lane }
            let role = SoundRole.of(it)
            let isBed = role == .pad || role == .melody || role == .rhythm || role == .drumLoop
                || (role == .texture && len >= 4)
            var l = lane
            if isBed {
                let share = a.speechOverlap(l.offset, l.offset + len) / len
                guard share > 0.3 else { return lane }
                l.volume *= bedScale
            } else {
                // The loud part of an accent: a riser peaks at its end, the rest hit near their start.
                let (s, e) = role == .riser ? (l.offset + len - 1.0, l.offset + len + 0.3) : (l.offset, l.offset + min(len, 1.5))
                guard a.speechOverlap(s, e) > 0.25 else { return lane }
                // A long stinger/swell that rings on through the line is treated like a bed.
                l.volume *= a.speechOverlap(l.offset, l.offset + len) > 1.5 ? longAccentScale : accentScale
                // Level evening can lift a quiet file well above 1; over a spoken line it never goes past this.
                l.volume = min(l.volume, accentCapOverSpeech)
            }
            let tag = "(hạ nhỏ vì trùng lời thoại)"
            if !(l.note ?? "").contains(tag) { l.note = ((l.note ?? "") + " " + tag).trimmingCharacters(in: .whitespaces) }
            return l
        }
    }
}
