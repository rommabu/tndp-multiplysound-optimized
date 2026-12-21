import Foundation
import AVFoundation
import Accelerate

/// What the app measures inside one sound file, so the AI can place it by its real loudest moment
/// and every file plays at a comparable level:
/// - `peak`: seconds from the file start to its loudest 10 ms window (the hit of an impact, the top of a
///   riser, the middle of a whoosh). Placement puts this point on the target frame.
/// - `onset`: first moment the sound is within 20 dB of that peak (where it becomes audible).
/// - `loudness`: average level (dBFS RMS) of the audible part, used to even out files mastered at
///   different levels.
struct SoundProfile: Codable, Hashable {
    var peak: Double
    var onset: Double
    var loudness: Double
    var samplePeakDB: Double
    var duration: Double
}

final class SoundProfiler: @unchecked Sendable {
    static let shared = SoundProfiler()
    /// Bump when the measurement changes, so old cache files are ignored.
    private static let version = 1
    /// Level every sound is evened out to before the AI's own volume is applied.
    static let referenceLoudness = -18.0
    /// Longer files (music beds) only need their first part measured.
    private static let maxSeconds = 45.0
    private static let window = 0.01

    private let lock = NSLock()
    private var mem: [String: SoundProfile] = [:]
    private let diskDir: URL
    private let warmQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .utility
        return q
    }()

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDir = base.appendingPathComponent("ScoreStudio/profiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    private func key(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return String(format: "%016llx", fnv1a("v\(Self.version)|\(url.path)|\(size)"))
    }

    /// Profile already measured (memory or disk), without reading the audio.
    func cached(_ url: URL) -> SoundProfile? {
        let k = key(url)
        lock.lock()
        if let p = mem[k] { lock.unlock(); return p }
        lock.unlock()
        guard let data = try? Data(contentsOf: diskDir.appendingPathComponent(k + ".json")),
              let p = try? JSONDecoder().decode(SoundProfile.self, from: data) else { return nil }
        lock.lock(); mem[k] = p; lock.unlock()
        return p
    }

    /// Profile of a file, measured now if it is not cached yet. Blocks: call off the main thread.
    func profile(_ url: URL) -> SoundProfile? {
        if let p = cached(url) { return p }
        guard let p = Self.measure(url: url) else { return nil }
        let k = key(url)
        lock.lock(); mem[k] = p; lock.unlock()
        if let data = try? JSONEncoder().encode(p) {
            try? data.write(to: diskDir.appendingPathComponent(k + ".json"))
        }
        return p
    }

    func profile(_ item: SoundItem) -> SoundProfile? { profile(item.anyURL) }
    func cached(_ item: SoundItem) -> SoundProfile? { cached(item.anyURL) }

    /// Measures every item not cached yet, several at a time. Blocks until done.
    func ensure(_ items: [SoundItem]) {
        let todo = items.filter { cached($0) == nil }
        guard !todo.isEmpty else { return }
        DispatchQueue.concurrentPerform(iterations: todo.count) { i in _ = self.profile(todo[i]) }
    }

    /// Measures the whole library in the background at low priority, so composing later is instant.
    func warmInBackground(_ items: [SoundItem]) {
        warmQueue.cancelAllOperations()
        let urls = items.map(\.anyURL)
        for chunk in stride(from: 0, to: urls.count, by: 64) {
            let part = Array(urls[chunk..<min(urls.count, chunk + 64)])
            warmQueue.addOperation { [self] in
                for u in part where cached(u) == nil { _ = profile(u) }
            }
        }
    }

    /// Linear gain that brings `item` to `referenceLoudness`, limited so quiet textures are not blown up.
    func levelGain(_ item: SoundItem) -> Float {
        guard let p = cached(item), p.loudness > -90 else { return 1 }
        // Never push the file's own peak above -1 dBFS.
        let wanted = Self.referenceLoudness - p.loudness
        let headroom = -1.0 - p.samplePeakDB
        let db = max(-9, min(6, min(wanted, headroom)))
        return Float(pow(10, db / 20))
    }

    static func measure(url: URL) -> SoundProfile? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let sr = file.processingFormat.sampleRate
        guard sr > 0, file.length > 0 else { return nil }
        let duration = Double(file.length) / sr
        let total = min(file.length, AVAudioFramePosition(maxSeconds * sr))
        let win = max(1, Int(window * sr))
        let chunk = AVAudioFrameCount(win * 512)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { return nil }
        let channels = Int(file.processingFormat.channelCount)

        var energy: [Double] = []          // mean square per window, channels averaged
        energy.reserveCapacity(Int(Double(total) / Double(win)) + 1)
        var maxAbs: Float = 0
        var pos: AVAudioFramePosition = 0
        while pos < total {
            let want = AVAudioFrameCount(min(Int64(chunk), total - pos))
            do { try file.read(into: buf, frameCount: want) } catch { break }
            let n = Int(buf.frameLength)
            if n == 0 { break }
            guard let data = buf.floatChannelData else { break }
            var i = 0
            while i < n {
                let len = min(win, n - i)
                var sum: Float = 0
                for ch in 0..<channels {
                    var ms: Float = 0
                    vDSP_measqv(data[ch] + i, 1, &ms, vDSP_Length(len))
                    sum += ms
                    var m: Float = 0
                    vDSP_maxmgv(data[ch] + i, 1, &m, vDSP_Length(len))
                    maxAbs = max(maxAbs, m)
                }
                energy.append(Double(sum) / Double(channels))
                i += len
            }
            pos += AVAudioFramePosition(n)
        }
        guard !energy.isEmpty else { return nil }

        // Smooth over 30 ms so one spiky sample does not decide the peak.
        var smooth = energy
        if energy.count >= 3 {
            for k in 1..<(energy.count - 1) { smooth[k] = (energy[k - 1] + energy[k] + energy[k + 1]) / 3 }
        }
        var peakIdx = 0
        for k in smooth.indices where smooth[k] > smooth[peakIdx] { peakIdx = k }
        let peakE = smooth[peakIdx]
        guard peakE > 1e-12 else {
            return SoundProfile(peak: 0, onset: 0, loudness: -120, samplePeakDB: -120, duration: duration)
        }
        let onsetIdx = smooth.firstIndex(where: { $0 >= peakE * 0.01 }) ?? peakIdx          // -20 dB
        let active = energy.filter { $0 >= peakE * 0.001 }                                    // -30 dB
        let meanSq = active.isEmpty ? peakE : active.reduce(0, +) / Double(active.count)

        return SoundProfile(
            peak: (Double(peakIdx) + 0.5) * Double(win) / sr,
            onset: Double(onsetIdx) * Double(win) / sr,
            loudness: 10 * log10(meanSq),
            samplePeakDB: 20 * log10(Double(max(maxAbs, 1e-6))),
            duration: duration
        )
    }
}
