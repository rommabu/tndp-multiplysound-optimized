import Foundation
import AVFoundation

// MARK: - Video AI SFX modes & request

enum VideoSFXMode: String, CaseIterable, Identifiable {
    case sfxOnly
    case sfxAndAmbience
    case fullScoreAndSFX

    var id: String { rawValue }
    var label: String {
        switch self {
        case .sfxOnly: return "Chỉ thêm SFX"
        case .sfxAndAmbience: return "SFX + Không gian"
        case .fullScoreAndSFX: return "SFX + Nhạc nền"
        }
    }

    var subtitle: String {
        switch self {
        case .sfxOnly:
            return "Chỉ đặt hiệu ứng chuyển cảnh, va chạm, riser, whoosh, boom khớp khung hình (giữ sạch cho video đã có nhạc/thoại)"
        case .sfxAndAmbience:
            return "Thêm lớp nền không gian (ambience/drone) theo bối cảnh hình ảnh + SFX khớp từng cú cắt"
        case .fullScoreAndSFX:
            return "Phối trọn bộ nhạc nền, nhịp trống theo năng lượng cảnh quay + SFX khớp khung hình"
        }
    }
}

enum VideoSFXDensity: String, CaseIterable, Identifiable {
    case subtle
    case balanced
    case cinematic

    var id: String { rawValue }
    var label: String {
        switch self {
        case .subtle: return "Tinh tế"
        case .balanced: return "Vừa phải"
        case .cinematic: return "Dày / Điện ảnh"
        }
    }
}

struct VideoSFXRequest {
    var analysis: VideoAnalysis
    var mode: VideoSFXMode
    var density: VideoSFXDensity
    var hint: String
    var forcedKey: MusicalKey?
    var preferAddedLibraries: Bool = true
    var seed: UInt64
}

// MARK: - Video AI SFX Composer (Gemini Multimodal + DeepSeek 4.1 Flash + Offline)

enum VideoSFXComposer {
    static let schema: [String: Any] = [
        "type": "OBJECT",
        "properties": [
            "title": ["type": "STRING"],
            "summary": ["type": "STRING"],
            "key_root": ["type": "STRING", "enum": PitchClass.names],
            "key_mode": ["type": "STRING", "enum": ["major", "minor"]],
            "bpm": ["type": "INTEGER"],
            "sections": ["type": "ARRAY", "items": [
                "type": "OBJECT",
                "properties": [
                    "name": ["type": "STRING"],
                    "start": ["type": "NUMBER"],
                    "end": ["type": "NUMBER"],
                    "energy": ["type": "NUMBER"],
                    "description": ["type": "STRING"],
                ],
                "required": ["name", "start", "end", "energy", "description"],
            ]],
            "layers": ["type": "ARRAY", "items": [
                "type": "OBJECT",
                "properties": [
                    "sound_id": ["type": "STRING"],
                    "target_time": ["type": "NUMBER"],
                    "alignment": ["type": "STRING", "enum": ["hit_at_start", "peak_at_end", "center_on_cut", "bed"]],
                    "length": ["type": "NUMBER"],
                    "volume": ["type": "NUMBER"],
                    "fade_in": ["type": "NUMBER"],
                    "fade_out": ["type": "NUMBER"],
                    "reason": ["type": "STRING"],
                ],
                "required": ["sound_id", "target_time", "alignment", "length", "volume", "fade_in", "fade_out", "reason"],
            ]],
        ],
        "required": ["title", "summary", "key_root", "key_mode", "bpm", "sections", "layers"],
    ]

    static let systemPrompt = """
    You are an award-winning film sound designer & re-recording mixer inside a macOS video sound-design studio.
    Your job: analyze a real video (visual keyframes + frame-accurate computer-vision timeline of scene cuts, motion bursts, \
    flashes, title/logo cards, Apple Vision scene tags, and original audio levels) and place fitting SFX (and optionally ambience/music \
    depending on the requested MODE) synced accurately to the video timeline.

    CRITICAL SYNC & ALIGNMENT RULES:
    Every layer uses `target_time` (in seconds, e.g. 4.38) + `alignment` so the app aligns waveforms to exact video frames:
    1. `"hit_at_start"` — for Hits, Booms, Drum one-shots, Clicks, Impacts: sound starts RIGHT ON `target_time` (e.g. a title card reveal, flash, impact cut, or climax beat).
    2. `"peak_at_end"` — for Risers: set `target_time` to the exact timestamp of the cut / impact / title reveal; the app places the riser so its measured peak (`peak_at`, or the file end when missing) hits that frame. Do NOT trim risers (`length` = full duration).
    3. `"center_on_cut"` — for Whooshes, Transitions, Swells: set `target_time` to the cut or whip-pan timestamp; the app puts the loudest point of the sweep on `target_time` so it bridges the cut.
    The catalog gives each sound `peak_at` = seconds from the file start to its measured loudest moment. The app puts that \
    moment (not the file start or end) on `target_time` for hits, risers and whooshes, so set `target_time` to the exact frame of \
    the cut / impact / title and never subtract the build-up yourself. `level_db` is the file's measured level; the app evens \
    all files out first, so `volume` is purely the mix balance you want.
    4. `"bed"` — for Ambience, Drones, Pads, Foley beds, Rhythms, Melodies: sound starts at `target_time` and plays for `length` seconds (with smooth `fade_in` / `fade_out`).

    SOUND SELECTION & CRAFT:
    - Respect the requested MODE strictly:
      * `sfxOnly`: Place ONLY sound effects (whooshes, transitions, risers, hits, booms, clicks, foley/ambience textures). Do NOT place musical melodies or music loops.
      * `sfxAndAmbience`: Place 1–2 subtle ambience/pad/drone beds matching the visual setting (night/city/nature/tension) PLUS frame-synced SFX on cuts, motion bursts, flashes, and title cards.
      * `fullScoreAndSFX`: Build a full cinematic soundtrack (pad bed + emotional melody or driving rhythm/drums matching shot motion) PLUS frame-synced SFX on key cuts, motion peaks, and title/logo cards.
    - Match sound character to the visual content:
      * Fast motion / cars / sports / action → punchy whooshes, tight impacts, driving energy.
      * Night / dark / fog / indoor suspense → eerie low textures, subtle risers, deep booms, clock/tick textures.
      * Nature / sky / ocean / bright outdoor → airy swells, gentle transitions, warm ambience.
      * Title / Logo card (`titleCard`) → classic Riser (`peak_at_end` on the title timestamp) + Boom/Hit (`hit_at_start` on the title timestamp)!
    - Do NOT overload every tiny cut if there are many cuts: accent the strongest cuts, motion bursts, flashes, and opening/ending moments according to the requested DENSITY.
    - Actively blend sounds from `"source": "user_added"` (user's custom SFX/music folders) and `"source": "multiply"` whenever both appear in the catalog.
    - Single-key items with `"fixed_key"` must match the chosen cue key (or relative major/minor); atonal SFX fit any key.
    - If original video audio is loud (dialogue/narration), keep continuous beds modest (0.28–0.45) and SFX crisp (0.55–0.90) so speech isn't buried.
    - Write `title`, `summary`, `sections` (matching the video's narrative arcs from 0 to duration), and every layer's `reason` in vivid VIETNAMESE, citing the exact timestamp/scene (e.g. "Whoosh lướt qua cú cắt cảnh 0:04.4 sang cảnh đường phố").
    - Use ONLY `sound_id` values present in the catalog.
    """

    static let jsonFormatInstruction = """

    Output format (CRITICAL):
    Return ONLY a single valid JSON object (no markdown fences, no extra text):
    {
      "title": "Tên bản thiết kế âm thanh (Vietnamese)",
      "summary": "Tóm tắt nhận diện video & cách phối SFX (Vietnamese)",
      "key_root": "C|C#|D|Eb|E|F|F#|G|Ab|A|Bb|B",
      "key_mode": "major|minor",
      "bpm": 120,
      "sections": [
        {"name": "Cảnh mở đầu", "start": 0.0, "end": 5.2, "energy": 0.4, "description": "Mô tả cảnh video bằng tiếng Việt"}
      ],
      "layers": [
        {"sound_id": "s1", "target_time": 5.2, "alignment": "center_on_cut", "length": 2.5, "volume": 0.75, "fade_in": 0.1, "fade_out": 0.5, "reason": "Whoosh chuyển cảnh khớp cú cắt tại 0:05.2"}
      ]
    }
    """

    struct VideoLayerJSON: Decodable {
        let sound_id: String
        let target_time: Double
        let alignment: String
        let length: Double
        let volume: Double
        let fade_in: Double
        let fade_out: Double
        let reason: String

        enum CodingKeys: String, CodingKey {
            case sound_id, id, target_time, start, offset, alignment, length, duration, volume, fade_in, fade_out, reason, note
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            sound_id = (try? c.decode(String.self, forKey: .sound_id))
                ?? (try? c.decode(String.self, forKey: .id)) ?? ""
            target_time = (try? c.decode(Double.self, forKey: .target_time))
                ?? (try? c.decode(Double.self, forKey: .start))
                ?? (try? c.decode(Double.self, forKey: .offset)) ?? 0
            alignment = (try? c.decode(String.self, forKey: .alignment)) ?? "auto"
            length = (try? c.decode(Double.self, forKey: .length))
                ?? (try? c.decode(Double.self, forKey: .duration)) ?? 0
            volume = (try? c.decode(Double.self, forKey: .volume)) ?? 0.75
            fade_in = (try? c.decode(Double.self, forKey: .fade_in)) ?? 0
            fade_out = (try? c.decode(Double.self, forKey: .fade_out)) ?? 0
            reason = (try? c.decode(String.self, forKey: .reason))
                ?? (try? c.decode(String.self, forKey: .note)) ?? ""
        }
    }

    struct VideoPlanJSON: Decodable {
        let title: String
        let summary: String
        let key_root: String
        let key_mode: String
        let bpm: Int
        let sections: [GeminiComposer.SectionJSON]
        let layers: [VideoLayerJSON]

        enum CodingKeys: String, CodingKey {
            case title, summary, key_root, key_mode, bpm, sections, layers
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try? c.decode(String.self, forKey: .title)) ?? "SFX cho Video"
            summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
            key_root = (try? c.decode(String.self, forKey: .key_root)) ?? "A"
            key_mode = (try? c.decode(String.self, forKey: .key_mode)) ?? "minor"
            if let bi = try? c.decode(Int.self, forKey: .bpm) { bpm = bi }
            else if let bd = try? c.decode(Double.self, forKey: .bpm) { bpm = Int(bd.rounded()) }
            else { bpm = 120 }
            sections = (try? c.decode([GeminiComposer.SectionJSON].self, forKey: .sections)) ?? []
            layers = try c.decode([VideoLayerJSON].self, forKey: .layers)
        }
    }

    // MARK: - Pool & Prompt Builders

    static func filterPoolForMode(_ items: [SoundItem], mode: VideoSFXMode) -> [SoundItem] {
        switch mode {
        case .sfxOnly:
            let sfx = items.filter {
                switch SoundRole.of($0) {
                case .hit, .drumHit, .riser, .transition, .texture: return true
                case .pad, .melody, .rhythm, .drumLoop: return false
                }
            }
            return sfx.count >= 4 ? sfx : items
        case .sfxAndAmbience:
            let pool = items.filter {
                switch SoundRole.of($0) {
                case .hit, .drumHit, .riser, .transition, .texture, .pad: return true
                case .melody, .rhythm, .drumLoop: return false
                }
            }
            return pool.count >= 4 ? pool : items
        case .fullScoreAndSFX:
            return items
        }
    }

    static func targetLayerRange(duration: Double, eventsCount: Int, mode: VideoSFXMode, density: VideoSFXDensity) -> (Int, Int) {
        let baseEvents = max(3, min(22, eventsCount))
        switch density {
        case .subtle:
            let lo = max(3, min(8, baseEvents / 2 + (mode == .sfxOnly ? 0 : 1)))
            return (lo, lo + 4)
        case .balanced:
            let lo = max(5, min(14, Int(Double(baseEvents) * 0.75) + (mode == .sfxOnly ? 0 : 2)))
            return (lo, min(22, lo + 6))
        case .cinematic:
            let lo = max(7, min(18, baseEvents + (mode == .sfxOnly ? 1 : 3)))
            return (lo, min(28, lo + 8))
        }
    }

    static func buildTimelineReport(_ req: VideoSFXRequest, candidateItems: [SoundItem], catalogJSON: String) -> String {
        let a = req.analysis
        var lines: [String] = []
        lines.append("VIDEO FILE: \"\(a.url.lastPathComponent)\"")
        lines.append(String(format: "DURATION: %.2f seconds | RESOLUTION: %dx%d @ %.1f fps", a.duration, a.width, a.height, a.fps))
        if a.hasAudio {
            let audioLevelDesc = a.meanAudioRMS > 0.09 ? "LOUD/ACTIVE (likely has speech or foreground audio — keep beds subtle)" :
                (a.meanAudioRMS > 0.015 ? "MODERATE original audio" : "QUIET/NEAR-SILENT original audio")
            var audioLine = "ORIGINAL AUDIO: \(audioLevelDesc)"
            if let k = a.detectedMusicKey { audioLine += " | Detected tonal center: \(k.name)" }
            if let b = a.detectedMusicBPM { audioLine += " | Estimated tempo: \(b) BPM" }
            lines.append(audioLine)
        } else {
            lines.append("ORIGINAL AUDIO: None (silent video)")
        }
        if !a.speechRanges.isEmpty {
            let list = a.speechRanges.prefix(24).map { String(format: "%.1f–%.1fs", $0.lowerBound, $0.upperBound) }.joined(separator: ", ")
            lines.append("DIALOGUE (speech detected on-device): \(list). Keep beds/music at volume ≤ 0.35 across these ranges, "
                         + "and do not drop hits or booms on top of a spoken line unless it is also a strong cut or title.")
        }
        if !a.dominantViTags.isEmpty {
            lines.append("DOMINANT VISUAL THEMES: \(a.dominantViTags.joined(separator: ", "))")
        }

        lines.append("\nSHOT-BY-SHOT VISUAL BREAKDOWN (\(a.shots.count) shots):")
        for s in a.shots {
            let visionStr = s.tags.isEmpty ? (s.viTags.isEmpty ? "general" : s.viTags.joined(separator: ", ")) : s.tags.joined(separator: ", ")
            let ocrStr = s.ocrText.map { " | ON-SCREEN TEXT/LOGO: \"\($0)\"" } ?? ""
            lines.append(String(format: "- Shot #%d [%.2fs -> %.2fs] (%.1fs): vision=[%@] | motion=%d%% | brightness=%d%%%@",
                                s.index, s.start, s.end, s.end - s.start, visionStr,
                                Int((s.motion * 100).rounded()), Int((s.brightness * 100).rounded()), ocrStr))
        }

        lines.append("\nDETECTED TIMELINE SYNC EVENTS (\(a.events.count) events — align SFX to these exact timestamps!):")
        if a.events.isEmpty {
            lines.append("- No sharp cuts detected (continuous single take — use smooth atmosphere/textures and gentle swells).")
        } else {
            for e in a.events.prefix(36) {
                lines.append(String(format: "- t = %6.2fs | type = %-11@ | strength = %d%% | %@",
                                    e.time, e.kind.rawValue as NSString, Int((e.strength * 100).rounded()), e.detail as NSString))
            }
        }

        let (minL, maxL) = targetLayerRange(duration: a.duration, eventsCount: a.events.count, mode: req.mode, density: req.density)
        lines.append("\nREQUESTED SOUND DESIGN SETTINGS:")
        lines.append("- MODE: \(req.mode.rawValue) (\(req.mode.label) — \(req.mode.subtitle))")
        lines.append("- DENSITY: \(req.density.rawValue) (\(req.density.label)) → target roughly \(minL)–\(maxL) well-placed layers across 0..\(String(format: "%.2f", a.duration))s.")
        if let fk = req.forcedKey {
            lines.append("- KEY CONSTRAINT: Cue key MUST be \(PitchClass.name(fk.root)) \(fk.mode.rawValue).")
        } else if let dk = a.detectedMusicKey {
            lines.append("- HARMONY HINT: Original video audio leans toward \(PitchClass.name(dk.root)) \(dk.mode.rawValue); prefer this key (or relative) for any tonal hits/beds.")
        }
        let cleanHint = req.hint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHint.isEmpty {
            lines.append("- USER DIRECTION / NOTES: \"\"\"\(cleanHint)\"\"\"")
        }

        let addedItems = candidateItems.filter { $0.id.hasPrefix("my:") }
        let multItems = candidateItems.filter { !$0.id.hasPrefix("my:") }
        let addedPacks = Array(Set(addedItems.map(\.pack))).sorted()
        if !addedPacks.isEmpty && !multItems.isEmpty && req.preferAddedLibraries {
            lines.append("- MULTI-LIBRARY BLEND (MANDATORY): User added custom SFX/music packs [\(addedPacks.joined(separator: ", "))] (\"source\": \"user_added\"). Actively combine layers from \"user_added\" together with \"multiply\" packs!")
        } else if !addedPacks.isEmpty && multItems.isEmpty {
            lines.append("- USER LIBRARIES ONLY: Use sounds exclusively from [\(addedPacks.joined(separator: ", "))].")
        }
        lines.append("- Variation seed: \(req.seed % 10000)")

        lines.append("\nSOUND CATALOG (JSON):")
        lines.append(catalogJSON)
        return lines.joined(separator: "\n")
    }

    // MARK: - Cloud Composers

    static var effectiveSystemPrompt: String {
        let extra = (RemoteConfigStore.shared.current.video_sfx_system_append ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return extra.isEmpty ? systemPrompt : (systemPrompt + "\n\nAdditional Cloud Rules:\n" + extra)
    }

    static func composeWithGemini(_ req: VideoSFXRequest, items: [SoundItem], client: GeminiClient) async throws -> Arrangement {
        let pool = filterPoolForMode(items, mode: req.mode)
        let (catJSON, map) = GeminiComposer.catalog(relevantPool(pool, req: req), seed: req.seed)
        let report = buildTimelineReport(req, candidateItems: pool, catalogJSON: catJSON)

        var parts: [[String: Any]] = []
        // Attach up to 10 visual keyframes so Gemini sees the actual video shots!
        let shotsWithImages = req.analysis.shots.filter { $0.jpegData != nil }
        let selectedShots: [VideoShot]
        if shotsWithImages.count <= 10 {
            selectedShots = shotsWithImages
        } else {
            var picked: [VideoShot] = []
            let step = Double(shotsWithImages.count - 1) / 9.0
            for k in 0..<10 {
                let idx = min(shotsWithImages.count - 1, Int((Double(k) * step).rounded()))
                picked.append(shotsWithImages[idx])
            }
            selectedShots = picked
        }

        if !selectedShots.isEmpty {
            parts.append(["text": "KEYFRAMES EXTRACTED FROM THE VIDEO (inspect visual mood, action, environment, lighting, and on-screen titles):"])
            for s in selectedShots {
                if let jpeg = s.jpegData {
                    parts.append(["text": String(format: "[Keyframe Shot #%d at t = %.2fs (%.2fs–%.2fs)]:", s.index, s.keyframeTime, s.start, s.end)])
                    parts.append([
                        "inlineData": [
                            "mimeType": "image/jpeg",
                            "data": jpeg.base64EncodedString(),
                        ]
                    ])
                }
            }
        }
        parts.append(["text": report])

        let (text, usage) = try await client.generateMultimodalJSON(
            system: effectiveSystemPrompt,
            parts: parts,
            schema: schema,
            temperature: 0.85
        )
        return try buildArrangement(from: text, req: req, pool: pool, map: map,
                                    engineLabel: "Gemini Vision · \(client.model)", usage: usage)
    }

    static func composeWithDeepSeek(_ req: VideoSFXRequest, items: [SoundItem], client: DeepSeekClient) async throws -> Arrangement {
        let pool = filterPoolForMode(items, mode: req.mode)
        let (catJSON, map) = GeminiComposer.catalog(relevantPool(pool, req: req), seed: req.seed)
        let report = buildTimelineReport(req, candidateItems: pool, catalogJSON: catJSON)
        let (text, usage) = try await client.generateJSON(
            system: effectiveSystemPrompt + jsonFormatInstruction,
            user: report,
            temperature: 0.85
        )
        return try buildArrangement(from: text, req: req, pool: pool, map: map,
                                    engineLabel: "DeepSeek · \(client.model)", usage: usage)
    }

    static func composeWithOpenAI(_ req: VideoSFXRequest, items: [SoundItem], client: OpenAIClient) async throws -> Arrangement {
        let pool = filterPoolForMode(items, mode: req.mode)
        let (catJSON, map) = GeminiComposer.catalog(relevantPool(pool, req: req), seed: req.seed)
        let report = buildTimelineReport(req, candidateItems: pool, catalogJSON: catJSON)
        let fullSystem = effectiveSystemPrompt + jsonFormatInstruction

        let shotsWithImages = req.analysis.shots.filter { $0.jpegData != nil }
        let selectedShots: [VideoShot]
        if shotsWithImages.count <= 8 {
            selectedShots = shotsWithImages
        } else {
            var picked: [VideoShot] = []
            let step = Double(shotsWithImages.count - 1) / 7.0
            for k in 0..<8 {
                let idx = min(shotsWithImages.count - 1, Int((Double(k) * step).rounded()))
                picked.append(shotsWithImages[idx])
            }
            selectedShots = picked
        }

        if !selectedShots.isEmpty {
            var contentParts: [[String: Any]] = [
                ["type": "text", "text": "KEYFRAMES FROM THE VIDEO (inspect visual mood, action, lighting, and on-screen titles/logos):"]
            ]
            for s in selectedShots {
                if let jpeg = s.jpegData {
                    contentParts.append([
                        "type": "text",
                        "text": String(format: "[Shot #%d at t = %.2fs (%.2fs–%.2fs)]:", s.index, s.keyframeTime, s.start, s.end),
                    ])
                    contentParts.append([
                        "type": "image_url",
                        "image_url": [
                            "url": "data:image/jpeg;base64," + jpeg.base64EncodedString(),
                            "detail": "low",
                        ],
                    ])
                }
            }
            contentParts.append(["type": "text", "text": report])

            do {
                let (text, usage) = try await client.generateVisionJSON(
                    system: fullSystem,
                    contentParts: contentParts,
                    temperature: 0.85
                )
                return try buildArrangement(from: text, req: req, pool: pool, map: map,
                                            engineLabel: "ChatGPT Vision · \(client.model)", usage: usage)
            } catch let OpenAIError.http(code, _) where code == 400 || code == 422 {
                // Fall through to text-only mode if user entered a non-vision model ID
            }
        }

        let (text, usage) = try await client.generateJSON(
            system: fullSystem,
            user: report,
            temperature: 0.85
        )
        return try buildArrangement(from: text, req: req, pool: pool, map: map,
                                    engineLabel: "ChatGPT · \(client.model)", usage: usage)
    }

    /// Claude through the user's own Claude Code CLI (Claude Pro/Max plan, no API key).
    static func composeWithClaude(_ req: VideoSFXRequest, items: [SoundItem], client: ClaudeCodeClient) async throws -> Arrangement {
        let pool = filterPoolForMode(items, mode: req.mode)
        let (catJSON, map) = GeminiComposer.catalog(relevantPool(pool, req: req), seed: req.seed)
        let report = buildTimelineReport(req, candidateItems: pool, catalogJSON: catJSON)

        let shotsWithImages = req.analysis.shots.filter { $0.jpegData != nil }
        let selectedShots: [VideoShot]
        if shotsWithImages.count <= 10 {
            selectedShots = shotsWithImages
        } else {
            var picked: [VideoShot] = []
            let step = Double(shotsWithImages.count - 1) / 9.0
            for k in 0..<10 {
                let idx = min(shotsWithImages.count - 1, Int((Double(k) * step).rounded()))
                picked.append(shotsWithImages[idx])
            }
            selectedShots = picked
        }

        var content: [[String: Any]] = []
        if !selectedShots.isEmpty {
            content.append(["type": "text", "text": "KEYFRAMES FROM THE VIDEO (inspect visual mood, action, environment, lighting, and on-screen titles/logos):"])
            for s in selectedShots {
                guard let jpeg = s.jpegData else { continue }
                content.append(["type": "text", "text": String(format: "[Shot #%d at t = %.2fs (%.2fs–%.2fs)]:", s.index, s.keyframeTime, s.start, s.end)])
                content.append([
                    "type": "image",
                    "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()],
                ])
            }
        }
        content.append(["type": "text", "text": report])

        let (text, usage) = try await client.generate(system: effectiveSystemPrompt + jsonFormatInstruction, content: content)
        return try buildArrangement(from: text, req: req, pool: pool, map: map,
                                    engineLabel: "Claude Vision · \(client.model)", usage: usage)
    }

    // MARK: - Decode & Precision Frame Alignment

    static func alignOffset(for item: SoundItem, targetTime: Double, alignment: String, requestedLength: Double, videoDuration: Double) -> (offset: Double, length: Double?, fadeIn: Double?, fadeOut: Double?) {
        let role = SoundRole.of(item)
        let a = alignment.lowercased()
        let effReqLen = (requestedLength > 0.15 && requestedLength < item.duration - 0.05) ? requestedLength : item.duration
        // Measured loudest moment of the file (nil until the library has been measured).
        let peak: Double? = SoundProfiler.shared.cached(item).map { min(max(0, $0.peak), item.duration) }
        /// Keeps a trimmed length long enough to include the peak and a short ring after it.
        func lengthKeepingPeak(_ len: Double, peak p: Double) -> Double? {
            let l = max(len, min(item.duration, p + 0.4))
            return l < item.duration - 0.05 ? l : nil
        }

        switch a {
        case "peak_at_end":
            // Risers: their peak lands on the target frame. Without a measurement the peak is assumed at the file end.
            let p = peak ?? item.duration
            if targetTime >= p {
                return (max(0, targetTime - p), nil, min(1.2, p * 0.25), nil)
            } else {
                // Target is earlier than the build-up -> start at 0 and trim to targetTime if needed (or let small riser play)
                return (0, min(item.duration, max(0.8, targetTime)), 0.3, 0.25)
            }
        case "center_on_cut":
            if let p = peak, p > 0.03 {
                // The loudest point of the sweep crosses the cut.
                let off = max(0, targetTime - p)
                let len = lengthKeepingPeak(effReqLen, peak: p)
                let played = len ?? item.duration
                return (off, len, 0.08, min(1.2, max(0.1, played - p) * 0.6))
            }
            let lead = min(1.15, effReqLen * 0.45)
            let off = max(0, targetTime - lead)
            let len: Double? = effReqLen < item.duration - 0.05 ? effReqLen : nil
            return (off, len, 0.08, min(1.2, effReqLen * 0.35))
        case "hit_at_start":
            // The impact itself (not the file start) lands on the frame; most hits peak a few ms in,
            // reversed hits and booms with a build can peak seconds in.
            let p = peak ?? 0
            let off = max(0, min(max(0, videoDuration - 0.25), targetTime) - p)
            let len: Double? = peak != nil ? lengthKeepingPeak(effReqLen, peak: p)
                : (effReqLen < item.duration - 0.05 ? effReqLen : nil)
            return (off, len, nil, len != nil ? min(1.2, (len ?? effReqLen) * 0.35) : nil)
        case "bed":
            let off = max(0, targetTime)
            let len: Double? = effReqLen < item.duration - 0.05 ? effReqLen : nil
            return (off, len, min(1.5, effReqLen * 0.2), min(2.0, effReqLen * 0.25))
        default:
            // Auto-infer from SoundRole
            switch role {
            case .riser:
                return alignOffset(for: item, targetTime: targetTime, alignment: "peak_at_end", requestedLength: requestedLength, videoDuration: videoDuration)
            case .transition:
                return alignOffset(for: item, targetTime: targetTime, alignment: "center_on_cut", requestedLength: requestedLength, videoDuration: videoDuration)
            case .hit, .drumHit:
                return alignOffset(for: item, targetTime: targetTime, alignment: "hit_at_start", requestedLength: requestedLength, videoDuration: videoDuration)
            default:
                return alignOffset(for: item, targetTime: targetTime, alignment: "bed", requestedLength: requestedLength, videoDuration: videoDuration)
            }
        }
    }

    static func buildArrangement(
        from rawText: String,
        req: VideoSFXRequest,
        pool: [SoundItem],
        map: [String: SoundItem],
        engineLabel: String,
        usage: TokenUsage?
    ) throws -> Arrangement {
        let cleaned = GeminiComposer.stripCodeFences(rawText)
        guard let data = cleaned.data(using: .utf8) else { throw GeminiError.badResponse("không đọc được JSON") }
        let plan: VideoPlanJSON
        do { plan = try JSONDecoder().decode(VideoPlanJSON.self, from: data) }
        catch { throw GeminiError.badResponse("JSON sai cấu trúc") }

        let D = req.analysis.duration
        let root = PitchClass.parse(plan.key_root) ?? (req.analysis.detectedMusicKey?.root ?? 9)
        let key = req.forcedKey
            ?? MusicalKey(root: root, mode: plan.key_mode.lowercased().hasPrefix("min") ? .minor : .major)
        let bpms = Array(Set(pool.compactMap(\.bpm))).sorted()
        let bpm = bpms.min(by: { abs($0 - plan.bpm) < abs($1 - plan.bpm) }) ?? max(60, min(180, plan.bpm))

        let hasLoudOrigAudio = req.analysis.hasAudio && req.analysis.meanAudioRMS > 0.09
        var unknown = 0
        var rawLanes: [StackLane] = []

        for l in plan.layers {
            guard let it = map[l.sound_id] else { unknown += 1; returnOrSkip(&unknown); continue }
            let aligned = alignOffset(for: it, targetTime: l.target_time, alignment: l.alignment,
                                      requestedLength: l.length, videoDuration: D)
            guard aligned.offset < D - 0.15 else { continue }
            var eff = aligned.length ?? it.duration
            var fo = l.fade_out > 0 ? l.fade_out : aligned.fadeOut
            if aligned.offset + eff > D {
                eff = D - aligned.offset
                fo = max(fo ?? 0, min(1.8, eff * 0.35))
            }
            guard eff >= 0.2 else { continue }
            let fi = l.fade_in > 0 ? min(l.fade_in, eff * 0.5) : aligned.fadeIn.map { min($0, eff * 0.5) }
            let finalLen: Double? = eff < it.duration - 0.05 ? eff : nil

            let role = SoundRole.of(it)
            // The AI picks a mix level assuming every file is equally loud; even the files out first.
            var vol = Float(max(0.05, min(1.2, Float(max(0.08, min(1.15, l.volume))) * SoundProfiler.shared.levelGain(it))))
            if hasLoudOrigAudio && (role == .pad || role == .melody || role == .rhythm || role == .drumLoop) {
                vol = min(vol, 0.48)
            }
            let notePrefix = it.id.hasPrefix("my:") && !l.reason.contains(it.pack) ? "[\(it.pack)] " : ""
            rawLanes.append(StackLane(
                itemID: it.id,
                offset: (aligned.offset * 100).rounded() / 100,
                volume: vol,
                length: finalLen,
                fadeIn: fi,
                fadeOut: fo.map { min($0, eff * 0.6) },
                note: notePrefix + l.reason
            ))
        }

        // Ensure user-added libraries are blended if both sources exist and preferAddedLibraries is enabled
        if req.preferAddedLibraries,
           pool.contains(where: { $0.id.hasPrefix("my:") }),
           pool.contains(where: { !$0.id.hasPrefix("my:") }),
           !rawLanes.contains(where: { $0.itemID.hasPrefix("my:") }) {
            var rng = SeededRNG(seed: req.seed &+ 571)
            let addedSFX = pool.filter { $0.id.hasPrefix("my:") }.shuffled(using: &rng)
            let keyEvents = req.analysis.events.filter { $0.kind == .cut || $0.kind == .titleCard || $0.kind == .motionPeak || $0.kind == .flash }
            var added = 0
            for cand in addedSFX where added < 2 {
                let role = SoundRole.of(cand)
                let targetEv = keyEvents.dropFirst(added).first ?? keyEvents.first
                let t = targetEv?.time ?? (D * 0.5)
                _ = SoundProfiler.shared.profile(cand)
                let al = alignOffset(for: cand, targetTime: t, alignment: "auto", requestedLength: min(cand.duration, 6), videoDuration: D)
                let eff = min(al.length ?? cand.duration, max(0.3, D - al.offset))
                if al.offset < D - 0.2 {
                    rawLanes.append(StackLane(
                        itemID: cand.id,
                        offset: (al.offset * 100).rounded() / 100,
                        volume: min(1.2, ((role == .pad || role == .texture) ? 0.42 : 0.78) * SoundProfiler.shared.levelGain(cand)),
                        length: eff < cand.duration - 0.05 ? eff : nil,
                        fadeIn: al.fadeIn,
                        fadeOut: al.fadeOut,
                        note: "[\(cand.pack)] Hiệu ứng bổ sung khớp thời điểm \(formatTimePrecise(t)) trong video."
                    ))
                    added += 1
                }
            }
        }

        rawLanes.sort { $0.offset < $1.offset }
        guard !rawLanes.isEmpty else { throw GeminiError.badResponse("không tạo được lớp SFX hợp lệ") }

        var sections = plan.sections
            .filter { $0.end > $0.start }
            .map { ArrangementSection(name: $0.name, start: max(0, $0.start), end: min(D, $0.end),
                                      energy: max(0, min(1, $0.energy)), description: $0.description) }
        if sections.isEmpty {
            sections = req.analysis.shots.prefix(10).map { s in
                ArrangementSection(name: "Cảnh \(s.index)", start: s.start, end: s.end,
                                   energy: max(0.2, min(1.0, 0.25 + s.motion * 0.75)),
                                   description: s.viTags.isEmpty ? "Cảnh quay" : s.viTags.joined(separator: ", "))
            }
        }

        return Arrangement(
            title: plan.title,
            summary: plan.summary,
            key: key,
            bpm: bpm,
            duration: D,
            sections: sections,
            lanes: rawLanes,
            engine: engineLabel,
            prompt: req.hint.isEmpty ? "Phân tích video: \(req.analysis.url.lastPathComponent)" : req.hint,
            notice: unknown > 0 ? "Đã bỏ qua \(unknown) mã âm không hợp lệ" : nil,
            tokenUsage: usage
        )
    }

    private static func returnOrSkip(_ count: inout Int) {
        // helper no-op; count already incremented
    }

    // MARK: - Offline Video SFX Sound Designer

    /// The sounds the AI gets to see (at most 480): instead of a random sample of the library, each role
    /// gets a share, filled mostly with the sounds whose tags best fit this video's scenes and partly at
    /// random so results still vary between runs.
    static func relevantPool(_ items: [SoundItem], req: VideoSFXRequest, limit: Int = 480) -> [SoundItem] {
        guard items.count > limit else { return items }
        let a = req.analysis
        var wanted: [String: Int] = [:]
        let times = [0.0] + a.events.map(\.time) + a.shots.map { ($0.start + $0.end) / 2 }
        for t in times { for tag in desiredTags(at: t, in: a) { wanted[tag, default: 0] += 1 } }
        let total = Double(max(1, times.count))
        var rng = SeededRNG(seed: req.seed)
        let preferUser = req.preferAddedLibraries && items.contains { $0.id.hasPrefix("my:") } && items.contains { !$0.id.hasPrefix("my:") }
        func score(_ it: SoundItem) -> Double {
            var sc = SoundTags.of(it).reduce(0.0) { $0 + Double(wanted[$1] ?? 0) / total }
            if preferUser && it.id.hasPrefix("my:") { sc += 0.6 }
            return sc + Double.random(in: 0..<0.15, using: &rng)
        }
        var byRole: [SoundRole: [SoundItem]] = [:]
        for it in items { byRole[SoundRole.of(it), default: []].append(it) }
        // Share per role in proportion to its size, at least 12 each when available.
        let roles = byRole.keys.sorted { $0.rawValue < $1.rawValue }
        var out: [SoundItem] = []
        for r in roles {
            let list = byRole[r]!
            let share = max(min(12, list.count), Int(Double(limit) * Double(list.count) / Double(items.count)))
            let ranked = list.map { ($0, score($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
            let topN = Int(Double(share) * 0.7)
            var pick = Array(ranked.prefix(topN))
            var rest = Array(ranked.dropFirst(topN))
            rest.shuffle(using: &rng)
            pick += rest.prefix(share - pick.count)
            out += pick
        }
        return Array(out.prefix(limit))
    }

    static func isDarkVisual(_ a: VideoAnalysis) -> Bool {
        a.shots.map(\.brightness).reduce(0, +) / Double(max(1, a.shots.count)) < 0.36
            || a.dominantViTags.contains(where: { $0.contains("đêm") || $0.contains("tối") || $0.contains("sương") || $0.contains("lửa") })
    }

    static func isActionVisual(_ a: VideoAnalysis) -> Bool {
        let avgMotion = a.shots.map(\.motion).reduce(0, +) / Double(max(1, a.shots.count))
        return avgMotion > 0.38
            || a.dominantViTags.contains(where: { $0.contains("xe") || $0.contains("hành động") || $0.contains("thể thao") || $0.contains("cháy") })
    }

    /// Sound tags the picture asks for at `time`: the whole video's mood plus the scene under it.
    static func desiredTags(at time: Double, in a: VideoAnalysis) -> Set<String> {
        var s = Set<String>()
        if isDarkVisual(a) { s.formUnion(["dark", "eerie", "low", "tense"]) }
        else { s.formUnion(["airy", "warm", "bright"]) }
        if isActionVisual(a) { s.formUnion(["action", "impact", "epic", "swell"]) }
        if let shot = a.shots.first(where: { time >= $0.start && time <= $0.end }) {
            for vt in shot.viTags {
                if vt.contains("đêm") || vt.contains("tối") { s.formUnion(["dark", "low"]) }
                if vt.contains("rừng") || vt.contains("biển") || vt.contains("trời") || vt.contains("thiên nhiên") {
                    s.formUnion(["nature", "airy", "calm"])
                }
                if vt.contains("xe") || vt.contains("hành động") || vt.contains("thể thao") {
                    s.formUnion(["action", "pulse", "swell"])
                }
                if vt.contains("lửa") || vt.contains("cháy") { s.formUnion(["epic", "impact", "dark"]) }
            }
        }
        return s
    }

    static func composeOffline(_ req: VideoSFXRequest, items: [SoundItem]) -> Arrangement {
        var rng = SeededRNG(seed: req.seed)
        let a = req.analysis
        let D = a.duration
        let pool = filterPoolForMode(items, mode: req.mode)

        let isDarkVisual = a.shots.map(\.brightness).reduce(0, +) / Double(max(1, a.shots.count)) < 0.36
            || a.dominantViTags.contains(where: { $0.contains("đêm") || $0.contains("tối") || $0.contains("sương") || $0.contains("lửa") })
        let avgMotion = a.shots.map(\.motion).reduce(0, +) / Double(max(1, a.shots.count))
        let isActionVisual = avgMotion > 0.38
            || a.dominantViTags.contains(where: { $0.contains("xe") || $0.contains("hành động") || $0.contains("thể thao") || $0.contains("cháy") })

        let defaultMode: KeyMode = isDarkVisual || isActionVisual ? .minor : .major
        let key = req.forcedKey ?? a.detectedMusicKey ?? MusicalKey(root: defaultMode == .minor ? 9 : 0, mode: defaultMode)
        let bpm = a.detectedMusicBPM ?? (isActionVisual ? 120 : 95)
        let hasBothSources = pool.contains(where: { $0.id.hasPrefix("my:") }) && pool.contains(where: { !$0.id.hasPrefix("my:") })
        // Dialogue (measured) or a generally loud original track keeps beds down.
        let loudOrig = (a.hasAudio && a.meanAudioRMS > 0.09) || a.speechTotal > D * 0.25

        var used = Set<String>()
        // Same sound filed twice (copies in two folders) counts as used too, so picks don't repeat.
        var usedNames = Set<String>()
        func nameKey(_ it: SoundItem) -> String { PromptParser.fold(it.name).filter { $0.isLetter || $0.isNumber } }

        func isKeyOK(_ it: SoundItem) -> Bool {
            if !it.hasKeys || it.tonality == .atonal || it.tonality == .anyKey { return true }
            if it.variants.count > 1 { return true }
            guard let onlyRoot = it.availableRoots.first else { return true }
            let targetRoot = ((it.tonality == .major && key.mode == .minor) || (it.tonality == .minor && key.mode == .major))
                ? key.relative.root : key.root
            return onlyRoot == targetRoot
        }

        func DesiredTags(for time: Double) -> Set<String> {
            VideoSFXComposer.desiredTags(at: time, in: a)
        }

        func pickSound(roles: [SoundRole], at time: Double, maxDur: Double? = nil, allowReuse: Bool = true) -> SoundItem? {
            let preferTags = DesiredTags(for: time)
            var cands = pool.filter { it in
                roles.contains(SoundRole.of(it)) && isKeyOK(it) && (maxDur == nil || it.duration <= maxDur! + 0.2)
            }
            if cands.isEmpty && maxDur != nil {
                cands = pool.filter { roles.contains(SoundRole.of($0)) && isKeyOK($0) }
            }
            guard !cands.isEmpty else { return nil }
            let fresh = cands.filter { !used.contains($0.id) && !usedNames.contains(nameKey($0)) }
            let working = (!fresh.isEmpty || !allowReuse) ? fresh : cands
            guard !working.isEmpty else { return nil }

            let ranked = working.map { it -> (SoundItem, Double) in
                var sc = Double(SoundTags.of(it).intersection(preferTags).count) * 2.2
                if req.preferAddedLibraries && hasBothSources && it.id.hasPrefix("my:") { sc += 1.9 }
                sc += Double.random(in: 0..<1.4, using: &rng)
                return (it, sc)
            }.sorted { $0.1 > $1.1 }

            let top = ranked.prefix(min(3, ranked.count)).randomElement(using: &rng)!.0
            used.insert(top.id)
            usedNames.insert(nameKey(top))
            return top
        }

        var lanes: [StackLane] = []

        func addLane(_ it: SoundItem, targetTime: Double, alignment: String, maxLen: Double? = nil, vol: Float, reason: String) {
            let reqLen = maxLen ?? it.duration
            _ = SoundProfiler.shared.profile(it)   // measure on demand so the peak and level are known
            let al = alignOffset(for: it, targetTime: targetTime, alignment: alignment, requestedLength: reqLen, videoDuration: D)
            guard al.offset < D - 0.15 else { return }
            var eff = min(al.length ?? it.duration, D - al.offset)
            if let ml = maxLen { eff = min(eff, min(ml, D - al.offset)) }
            guard eff >= 0.2 else { return }
            let prefix = it.id.hasPrefix("my:") && !reason.contains(it.pack) ? "[\(it.pack)] " : ""
            lanes.append(StackLane(
                itemID: it.id,
                offset: (al.offset * 100).rounded() / 100,
                volume: min(1.2, vol * SoundProfiler.shared.levelGain(it)),
                length: eff < it.duration - 0.05 ? eff : nil,
                fadeIn: al.fadeIn.map { min($0, eff * 0.5) },
                fadeOut: al.fadeOut.map { min($0, eff * 0.5) },
                note: prefix + reason
            ))
        }

        // 1. Ambience / Pad Bed (if mode includes ambience or full score, or light texture in sfxOnly)
        if req.mode == .sfxAndAmbience || req.mode == .fullScoreAndSFX {
            if let bed = pickSound(roles: [.pad, .texture], at: 0) {
                let bedVol: Float = loudOrig ? 0.34 : 0.50
                var t = 0.0
                var first = true
                while t < D - 0.5 {
                    let seg = min(bed.duration, D - t)
                    lanes.append(StackLane(
                        itemID: bed.id,
                        offset: (t * 100).rounded() / 100,
                        volume: bedVol,
                        length: seg < bed.duration - 0.05 ? seg : nil,
                        fadeIn: first ? min(2.0, seg * 0.3) : 1.5,
                        fadeOut: min(2.2, seg * 0.35),
                        note: first ? "Lớp không gian nền (\(bed.name)) theo bối cảnh \(a.dominantViTags.prefix(2).joined(separator: ", "))." : "(nối tiếp) \(bed.name)"
                    ))
                    first = false
                    if bed.duration <= 2.5 { break }
                    t += max(2.0, bed.duration - 1.8)
                }
            }
        } else if let tex = pool.first(where: { SoundRole.of($0) == .texture && $0.duration >= 5.0 }) {
            // Subtle environmental foley/texture for sfxOnly if available
            let seg = min(tex.duration, D)
            lanes.append(StackLane(
                itemID: tex.id,
                offset: 0,
                volume: loudOrig ? 0.24 : 0.36,
                length: seg < tex.duration - 0.05 ? seg : nil,
                fadeIn: min(1.5, seg * 0.25),
                fadeOut: min(2.0, seg * 0.3),
                note: "Lớp âm môi trường nhẹ làm nền tự nhiên cho video."
            ))
            used.insert(tex.id)
        }

        // 2. Full Score rhythmic / melodic layers for high/low motion shots
        if req.mode == .fullScoreAndSFX {
            for s in a.shots where (s.end - s.start) >= 3.5 {
                if s.motion >= 0.42 {
                    if let loop = pickSound(roles: [.drumLoop, .rhythm], at: s.start) {
                        addLane(loop, targetTime: s.start, alignment: "bed", maxLen: s.end - s.start,
                                vol: loudOrig ? 0.42 : 0.65,
                                reason: "Nhịp trống/pulse đẩy năng lượng cho Cảnh \(s.index) (chuyển động \(Int(s.motion * 100))%).")
                    }
                } else if s.end - s.start >= 5.0 {
                    if let mel = pickSound(roles: [.melody], at: s.start) {
                        addLane(mel, targetTime: s.start, alignment: "bed", maxLen: s.end - s.start,
                                vol: loudOrig ? 0.40 : 0.62,
                                reason: "Giai điệu cảm xúc cho Cảnh \(s.index) (\(formatTimePrecise(s.start))–\(formatTimePrecise(s.end))).")
                    }
                }
            }
        }

        // 3. Select Timeline Sync Events ranked by priority & density
        let maxSyncEvents: Int = {
            switch req.density {
            case .subtle: return max(3, min(7, Int(D / 4.0) + 2))
            case .balanced: return max(5, min(14, Int(D / 2.2) + 3))
            case .cinematic: return max(8, min(22, Int(D / 1.4) + 5))
            }
        }()

        func eventPriority(_ e: VideoEvent) -> Double {
            switch e.kind {
            case .titleCard: return 3.0 + e.strength
            case .flash: return 2.5 + e.strength
            case .cut: return 1.8 + e.strength
            case .motionPeak: return 1.6 + e.strength
            case .fade: return 1.3 + e.strength
            case .audioPeak: return 1.0 + e.strength
            }
        }

        // Pick top events while maintaining minimum spacing so sounds don't pile up muddy
        let minSpacing = req.density == .cinematic ? 0.65 : (req.density == .balanced ? 1.1 : 1.8)
        var chosenEvents: [VideoEvent] = []
        // On a spoken line only a title, or a very hard cut, earns an accent (any accent at cinematic density),
        // so the event budget goes to the gaps between lines.
        func allowedOverSpeech(_ e: VideoEvent) -> Bool {
            if req.density == .cinematic { return e.kind != .audioPeak }
            switch e.kind {
            case .titleCard: return true
            // Flash/impact detection reads 100% on many talking shots, so only a hard picture cut counts.
            case .cut: return e.strength >= 0.9
            default: return false
            }
        }
        for ev in a.events.sorted(by: { eventPriority($0) > eventPriority($1) }) {
            if chosenEvents.count >= maxSyncEvents { break }
            if a.isSpeech(at: ev.time) && !allowedOverSpeech(ev) { continue }
            if !chosenEvents.contains(where: { abs($0.time - ev.time) < minSpacing }) {
                chosenEvents.append(ev)
            }
        }
        chosenEvents.sort { $0.time < $1.time }

        // If video is a single continuous shot with 0 cuts/events, create natural dramatic cue points
        if chosenEvents.isEmpty {
            if D >= 4.0 {
                chosenEvents.append(VideoEvent(time: min(0.4, D * 0.05), kind: .fade, strength: 0.6, detail: "Mở đầu video"))
            }
            if D >= 8.0 {
                chosenEvents.append(VideoEvent(time: (D * 0.55 * 10).rounded() / 10, kind: .motionPeak, strength: 0.75, detail: "Điểm nhấn giữa video"))
            }
            if D >= 6.0 {
                chosenEvents.append(VideoEvent(time: max(1.0, D - 1.5), kind: .cut, strength: 0.85, detail: "Điểm chốt cuối video"))
            }
        }

        var riserCount = 0
        let maxRisers = req.density == .subtle ? 1 : (req.density == .balanced ? 2 : 4)

        for ev in chosenEvents {
            // Keep accents off spoken lines unless the picture itself cuts or flashes there.
            let onSpeech = a.isSpeech(at: ev.time)
            switch ev.kind {
            case .titleCard:
                if riserCount < maxRisers, !onSpeech, ev.time >= 1.5,
                   let riser = pickSound(roles: [.riser], at: ev.time, maxDur: min(6.5, ev.time)) {
                    addLane(riser, targetTime: ev.time, alignment: "peak_at_end", vol: 0.78,
                            reason: "Riser kéo căng dẫn đúng vào khung chữ/logo tại \(formatTimePrecise(ev.time)).")
                    riserCount += 1
                }
                if let hit = pickSound(roles: [.hit, .drumHit], at: ev.time, maxDur: 6.0) {
                    addLane(hit, targetTime: ev.time, alignment: "hit_at_start", maxLen: 4.5, vol: 0.90,
                            reason: "Cú Hit/Boom nhấn mạnh thời điểm xuất hiện tiêu đề/logo (\(formatTimePrecise(ev.time))).")
                }

            case .flash:
                if riserCount < maxRisers, !onSpeech, ev.time >= 2.0, ev.strength > 0.65,
                   let riser = pickSound(roles: [.riser], at: ev.time, maxDur: min(5.0, ev.time)) {
                    addLane(riser, targetTime: ev.time, alignment: "peak_at_end", vol: 0.72,
                            reason: "Riser dồn vào điểm chớp sáng tại \(formatTimePrecise(ev.time)).")
                    riserCount += 1
                }
                if let hit = pickSound(roles: [.drumHit, .hit], at: ev.time, maxDur: 5.0) {
                    addLane(hit, targetTime: ev.time, alignment: "hit_at_start", maxLen: 3.5, vol: 0.85,
                            reason: "Điểm nhấn va chạm khớp chớp sáng khung hình tại \(formatTimePrecise(ev.time)).")
                }

            case .cut:
                if ev.strength >= 0.72 {
                    if riserCount < maxRisers, !onSpeech, ev.time >= 2.2,
                       let riser = pickSound(roles: [.riser], at: ev.time, maxDur: min(5.0, ev.time)) {
                        addLane(riser, targetTime: ev.time, alignment: "peak_at_end", vol: 0.70,
                                reason: "Riser dẫn vào cú cắt cảnh lớn tại \(formatTimePrecise(ev.time)).")
                        riserCount += 1
                    }
                    if let tr = pickSound(roles: [.transition, .hit, .drumHit], at: ev.time, maxDur: 5.0) {
                        let align = SoundRole.of(tr) == .transition ? "center_on_cut" : "hit_at_start"
                        addLane(tr, targetTime: ev.time, alignment: align, maxLen: 3.8, vol: 0.80,
                                reason: "Hiệu ứng chuyển cảnh mạnh khớp điểm cắt tại \(formatTimePrecise(ev.time)).")
                    }
                } else {
                    if let wh = pickSound(roles: [.transition, .texture, .drumHit], at: ev.time, maxDur: 3.8) {
                        let align = SoundRole.of(wh) == .transition ? "center_on_cut" : "hit_at_start"
                        addLane(wh, targetTime: ev.time, alignment: align, maxLen: 2.6, vol: 0.68,
                                reason: "Whoosh/chuyển cảnh mượt qua cú cắt \(formatTimePrecise(ev.time)).")
                    }
                }

            case .motionPeak:
                if let wh = pickSound(roles: [.transition, .drumHit], at: ev.time, maxDur: 4.0) {
                    let align = SoundRole.of(wh) == .transition ? "center_on_cut" : "hit_at_start"
                    addLane(wh, targetTime: ev.time, alignment: align, maxLen: 3.0, vol: 0.74,
                            reason: "Whoosh/accent theo pha chuyển động nhanh tại \(formatTimePrecise(ev.time)).")
                }

            case .fade:
                if let sw = pickSound(roles: [.transition, .pad], at: ev.time, maxDur: 7.0) {
                    addLane(sw, targetTime: ev.time, alignment: "bed", maxLen: 4.5, vol: 0.55,
                            reason: "\(ev.detail) tại \(formatTimePrecise(ev.time)).")
                }

            case .audioPeak:
                if let hit = pickSound(roles: [.drumHit, .hit], at: ev.time, maxDur: 3.5) {
                    addLane(hit, targetTime: ev.time, alignment: "hit_at_start", maxLen: 2.5, vol: 0.58,
                            reason: "Hỗ trợ lực cho đỉnh âm gốc tại \(formatTimePrecise(ev.time)).")
                }
            }
        }

        // Fallback if library had only generic tracks without SFX roles
        if lanes.isEmpty, !items.isEmpty {
            for (idx, s) in a.shots.prefix(4).enumerated() {
                let it = items[idx % items.count]
                addLane(it, targetTime: s.start, alignment: "bed", maxLen: max(1.0, s.end - s.start), vol: 0.65,
                        reason: "Lớp âm cho Cảnh \(s.index) (\(formatTimePrecise(s.start))–\(formatTimePrecise(s.end))).")
            }
        }

        lanes.sort { $0.offset < $1.offset }

        let sections = a.shots.prefix(12).map { s in
            ArrangementSection(
                name: "Cảnh \(s.index)",
                start: s.start,
                end: s.end,
                energy: max(0.18, min(1.0, 0.25 + s.motion * 0.75)),
                description: s.viTags.isEmpty ? "Cảnh quay" : s.viTags.joined(separator: ", ")
            )
        }

        return Arrangement(
            title: "SFX Video · \(a.url.deletingPathExtension().lastPathComponent)",
            summary: "Đã tự nhận dạng \(a.overviewSummary) và đặt \(lanes.count) lớp âm thanh khớp khung hình (\(req.mode.label)).",
            key: key,
            bpm: bpm,
            duration: D,
            sections: sections,
            lanes: lanes,
            engine: "Offline Video AI",
            prompt: req.hint.isEmpty ? "Tự động phân tích video" : req.hint
        )
    }
}

// MARK: - Muxed Video + SFX Exporter

enum VideoExporter {
    enum ExportError: LocalizedError {
        case noVideoTrack
        case cannotCreateSession
        case exportFailed(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "Không tìm thấy luồng hình ảnh trong video gốc."
            case .cannotCreateSession: return "Không khởi tạo được bộ xuất video."
            case .exportFailed(let m): return "Xuất video thất bại: \(m)"
            }
        }
    }

    static func export(
        videoURL: URL,
        lanes: [MixLane],
        originalVideoVolume: Float,
        muteOriginalVideo: Bool,
        to outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        try await export(videoAsset: AVURLAsset(url: videoURL), videoComposition: nil, lanes: lanes,
                         originalVideoVolume: originalVideoVolume, muteOriginalVideo: muteOriginalVideo,
                         to: outputURL, progress: progress)
    }

    /// Exports a timeline: a single file, or the composition of several clips with the
    /// `videoComposition` that places them in one frame.
    static func export(
        videoAsset: AVAsset,
        videoComposition: AVVideoComposition?,
        lanes: [MixLane],
        originalVideoVolume: Float,
        muteOriginalVideo: Bool,
        to outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        progress?(0.05)
        let videoDurationCM = try await videoAsset.load(.duration)
        let srcVideoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        guard let srcVideoTrack = srcVideoTracks.first else { throw ExportError.noVideoTrack }
        let prefTransform = (try? await srcVideoTrack.load(.preferredTransform)) ?? .identity

        // 1. Render Stack SFX/Music to a temporary 48kHz WAV if lanes are non-empty
        var tempMixURL: URL? = nil
        if !lanes.isEmpty {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("scorestudio_videomix_\(UUID().uuidString).wav")
            try AudioManager.renderMix(lanes: lanes, to: tmp, sampleRate: 48000, tail: 0.1) { p in
                progress?(0.05 + p * 0.40)
            }
            tempMixURL = tmp
        } else {
            progress?(0.45)
        }
        defer {
            if let tmp = tempMixURL { try? FileManager.default.removeItem(at: tmp) }
        }

        // 2. Build AVMutableComposition combining video + original audio + rendered SFX mix
        let fullRange = CMTimeRange(start: .zero, duration: videoDurationCM)
        let keepOriginalAudio = !muteOriginalVideo && originalVideoVolume > 0.005
        var audioParams: [AVMutableAudioMixInputParameters] = []
        let comp: AVMutableComposition

        if let timeline = videoAsset as? AVComposition {
            // A multi-clip timeline: copy it as is, so the track ids its videoComposition names still match.
            comp = timeline.mutableCopy() as! AVMutableComposition
            for t in comp.tracks(withMediaType: .audio) {
                if keepOriginalAudio {
                    let param = AVMutableAudioMixInputParameters(track: t)
                    param.setVolume(min(1.0, originalVideoVolume), at: .zero)
                    audioParams.append(param)
                } else {
                    comp.removeTrack(t)
                }
            }
        } else {
            comp = AVMutableComposition()
            if let compVideo = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try compVideo.insertTimeRange(fullRange, of: srcVideoTrack, at: .zero)
                compVideo.preferredTransform = prefTransform
            }

            // Original video audio track (if unmuted)
            if keepOriginalAudio {
                let origAudioTracks = (try? await videoAsset.loadTracks(withMediaType: .audio)) ?? []
                for srcAudio in origAudioTracks {
                    if let compOrigAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                        try? compOrigAudio.insertTimeRange(fullRange, of: srcAudio, at: .zero)
                        let param = AVMutableAudioMixInputParameters(track: compOrigAudio)
                        param.setVolume(min(1.0, originalVideoVolume), at: .zero)
                        audioParams.append(param)
                    }
                }
            }
        }

        // Rendered Stack SFX/Music track
        if let mixURL = tempMixURL {
            let mixAsset = AVURLAsset(url: mixURL)
            let mixDur = (try? await mixAsset.load(.duration)) ?? videoDurationCM
            let clampedDur = CMTimeMinimum(mixDur, videoDurationCM)
            if CMTimeGetSeconds(clampedDur) > 0.05,
               let srcMixTrack = (try? await mixAsset.loadTracks(withMediaType: .audio))?.first,
               let compMixAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try compMixAudio.insertTimeRange(CMTimeRange(start: .zero, duration: clampedDur), of: srcMixTrack, at: .zero)
                let param = AVMutableAudioMixInputParameters(track: compMixAudio)
                param.setVolume(1.0, at: .zero)
                audioParams.append(param)
            }
        }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw ExportError.cannotCreateSession
        }
        let ext = outputURL.pathExtension.lowercased()
        let supported = session.supportedFileTypes
        if ext == "mov" && supported.contains(.mov) {
            session.outputFileType = .mov
        } else if supported.contains(.mp4) {
            session.outputFileType = .mp4
        } else if let firstType = supported.first {
            session.outputFileType = firstType
        }
        session.outputURL = outputURL
        session.shouldOptimizeForNetworkUse = true
        if let vc = videoComposition { session.videoComposition = vc }
        if !audioParams.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioParams
            session.audioMix = mix
        }

        // Poll session progress while awaiting export
        let pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 120_000_000)
                let p = Double(session.progress)
                progress?(0.45 + p * 0.53)
            }
        }
        await session.export()
        pollTask.cancel()

        if let err = session.error {
            throw ExportError.exportFailed(err.localizedDescription)
        }
        guard session.status == .completed else {
            throw ExportError.exportFailed("Trạng thái xuất: \(session.status.rawValue)")
        }
        progress?(1.0)
    }
}
