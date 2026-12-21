import Foundation
import AVFoundation

/// Exports the Stack as an FCPXML 1.9 project: every layer becomes a connected audio clip on its own lane,
/// pointing at the original WAV files (no copies). Opens in Final Cut Pro and DaVinci Resolve.
enum FCPXMLExporter {
    struct Clip {
        let url: URL
        let name: String
        let offset: Double
        let length: Double      // seconds played
        let fileDuration: Double
        let volume: Float
        let fadeIn: Double
        let fadeOut: Double
        /// Why the AI placed it; shown as the clip's note in Final Cut.
        var note: String? = nil
        /// Seconds from the file start to its measured loudest moment; exported as a marker so the
        /// sync point is visible (and snappable) in Final Cut / Resolve.
        var syncPoint: Double? = nil
    }

    private static let timebase = 48000

    private static func t(_ seconds: Double) -> String {
        "\(Int((max(0, seconds) * Double(timebase)).rounded()))/\(timebase)s"
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    struct VideoSpine {
        /// One per timeline clip, in order: the part of `url` that plays.
        struct Segment {
            let url: URL
            let sourceStart: Double
            let length: Double
            let sourceDuration: Double
        }
        let segments: [Segment]
        var duration: Double { segments.reduce(0) { $0 + $1.length } }
        let width: Int
        let height: Int
        let fps: Double
        let hasAudio: Bool
        let volume: Float
    }

    static func build(projectName: String, clips: [Clip], bpm: Int, video: VideoSpine? = nil) -> String {
        let clipsEnd = clips.map { $0.offset + $0.length }.max() ?? 1
        let total = max(1, max(clipsEnd, video?.duration ?? 0))
        var assetIDs: [URL: String] = [:]
        var assetXML = ""

        var videoAssetIDs: [URL: String] = [:]
        if let v = video {
            let hasAud = v.hasAudio ? "1" : "0"
            for seg in v.segments where videoAssetIDs[seg.url] == nil {
                let vid = "v\(videoAssetIDs.count + 1)"
                videoAssetIDs[seg.url] = vid
                assetXML += "    <asset id=\"\(vid)\" name=\"\(esc(seg.url.deletingPathExtension().lastPathComponent))\" start=\"0s\" duration=\"\(t(seg.sourceDuration))\" hasVideo=\"1\" hasAudio=\"\(hasAud)\" format=\"r1\" src=\"\(esc(seg.url.absoluteString))\"/>\n"
            }
        }

        for c in clips where assetIDs[c.url] == nil {
            let id = "a\(assetIDs.count + 1)"
            assetIDs[c.url] = id
            var ch = 2
            var rate = 48000
            if let f = try? AVAudioFile(forReading: c.url) {
                ch = max(1, Int(f.fileFormat.channelCount))
                rate = Int(f.fileFormat.sampleRate)
            }
            assetXML += "    <asset id=\"\(id)\" name=\"\(esc(c.url.deletingPathExtension().lastPathComponent))\" start=\"0s\" duration=\"\(t(c.fileDuration))\" hasAudio=\"1\" audioSources=\"1\" audioChannels=\"\(ch)\" audioRate=\"\(rate)\" src=\"\(esc(c.url.absoluteString))\"/>\n"
        }

        /// Connected clip XML; `base` is where the parent's local time sits for timeline 0.
        func clipXML(_ list: [(Int, Clip)], base: Double) -> String {
            var out = ""
            for (i, c) in list {
                let db = c.volume <= 0.0001 ? -96.0 : max(-96.0, 20.0 * log10(Double(c.volume)))
                out += "          <asset-clip ref=\"\(assetIDs[c.url] ?? "a1")\" lane=\"\(i + 1)\" offset=\"\(t(base + c.offset))\" name=\"\(esc(c.name))\" start=\"0s\" duration=\"\(t(c.length))\" tcFormat=\"NDF\">\n"
                if let n = c.note, !n.isEmpty { out += "            <note>\(esc(n))</note>\n" }
                out += "            <adjust-volume amount=\"\(String(format: "%.2f", db))dB\">\n"
                if c.fadeIn > 0.01 || c.fadeOut > 0.01 {
                    out += "              <param name=\"amount\">\n"
                    if c.fadeIn > 0.01 { out += "                <fadeIn type=\"easeIn\" duration=\"\(t(min(c.fadeIn, c.length)))\"/>\n" }
                    if c.fadeOut > 0.01 { out += "                <fadeOut type=\"easeOut\" duration=\"\(t(min(c.fadeOut, c.length)))\"/>\n" }
                    out += "              </param>\n"
                }
                out += "            </adjust-volume>\n"
                if let p = c.syncPoint, p > 0.005, p < c.length {
                    out += "            <marker start=\"\(t(p))\" duration=\"1/48000s\" value=\"Điểm sync · \(esc(c.name))\"/>\n"
                }
                out += "          </asset-clip>\n"
            }
            return out
        }
        let numbered = Array(clips.enumerated())

        let w = video?.width ?? 1920
        let h = video?.height ?? 1080
        let fpsInt = max(1, Int((video?.fps ?? 25).rounded()))
        let spineInner: String
        if let v = video, !v.segments.isEmpty {
            let vdb = v.volume <= 0.0001 ? -96.0 : max(-96.0, 20.0 * log10(Double(v.volume)))
            // Each SFX layer is connected to the video clip it starts on (the last clip takes anything later).
            var starts: [Double] = []
            var acc = 0.0
            for seg in v.segments { starts.append(acc); acc += seg.length }
            var owned = [[(Int, Clip)]](repeating: [], count: v.segments.count)
            for (i, c) in numbered {
                let k = starts.lastIndex(where: { $0 <= c.offset + 0.0005 }) ?? 0
                owned[k].append((i, c))
            }
            var inner = ""
            for (k, seg) in v.segments.enumerated() {
                // A connected clip's offset is in the parent's own time, which begins at its start.
                let base = seg.sourceStart - starts[k]
                inner += "            <asset-clip ref=\"\(videoAssetIDs[seg.url] ?? "v1")\" offset=\"\(t(starts[k]))\" name=\"\(esc(seg.url.lastPathComponent))\" start=\"\(t(seg.sourceStart))\" duration=\"\(t(seg.length))\" tcFormat=\"NDF\">\n"
                inner += "              <adjust-volume amount=\"\(String(format: "%.2f", vdb))dB\"/>\n"
                inner += clipXML(owned[k], base: base)
                inner += "            </asset-clip>\n"
            }
            spineInner = inner
        } else {
            spineInner = """
                    <gap name="TNDP x FCXPVN x Multiplysound · \(bpm) BPM" offset="0s" start="0s" duration="\(t(total))">
        \(clipXML(numbered, base: 0))            </gap>
        """
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.9">
          <resources>
            <format id="r1" name="FFVideoFormat\(h)p\(fpsInt)" frameDuration="1/\(fpsInt)s" width="\(w)" height="\(h)" colorSpace="1-1-1 (Rec. 709)"/>
        \(assetXML)  </resources>
          <library>
            <event name="TNDP x FCXPVN x Multiplysound">
              <project name="\(esc(projectName))">
                <sequence format="r1" duration="\(t(total))" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">
                  <spine>
        \(spineInner)
                  </spine>
                </sequence>
              </project>
            </event>
          </library>
        </fcpxml>
        """
    }
}
