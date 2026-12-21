import Foundation

// MARK: - Arrangement model

struct ArrangementSection: Identifiable, Hashable, Codable {
    var id = UUID()
    var name: String
    var start: Double
    var end: Double
    var energy: Double
    var description: String
}

struct Arrangement: Identifiable {
    let id = UUID()
    var title: String
    var summary: String
    var key: MusicalKey
    var bpm: Int
    var duration: Double
    var sections: [ArrangementSection]
    var lanes: [StackLane]
    var engine: String
    var prompt: String
    var notice: String? = nil
    var tokenUsage: TokenUsage? = nil
}

enum ComposeSourceMode: String, CaseIterable, Identifiable {
    case allBlend
    case addedOnly
    case customPacks

    var id: String { rawValue }
    var label: String {
        switch self {
        case .allBlend: return "Kết hợp tất cả kho"
        case .addedOnly: return "Chỉ kho thêm vào"
        case .customPacks: return "Chọn từng kho…"
        }
    }
}

struct ComposeRequest {
    var prompt: String
    var duration: Double?
    var forcedKey: MusicalKey?
    var forcedBPM: Int?
    var seed: UInt64
    var preferAddedLibraries: Bool = true
}

enum AIEngine: String, CaseIterable, Identifiable {
    case auto, chatgpt, claude, deepseek, gemini, offline
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Tự động"
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .deepseek: return "DeepSeek"
        case .gemini: return "Gemini"
        case .offline: return "Offline"
        }
    }
}

// MARK: - Sound roles & tags

enum SoundRole: String {
    case pad, melody, rhythm, drumLoop, drumHit, hit, riser, transition, texture

    static func of(_ it: SoundItem) -> SoundRole {
        let c = it.category.lowercased()
        let s = (it.subcategory ?? "").lowercased()
        let n = it.name.lowercased()
        if s.contains("foley") || c.contains("foley") || c.contains("ambien") || c.contains("chưa phân loại") { return .texture }
        if c.contains("boom") { return .drumHit }
        if c.contains("whoosh") { return .transition }
        if c == "music" {
            if n.contains("pad") || n.contains("drone") || n.contains("ambient") || n.contains("bed") || n.contains("chord") || n.contains("nền") {
                return .pad
            }
            if it.bpm != nil && (n.contains("loop") || n.contains("pulse") || n.contains("arp") || n.contains("groove") || n.contains("beat") || n.contains("ostinato")) {
                return .rhythm
            }
            return .melody
        }
        if s == "booms" { return .drumHit }
        if s == "fx" {
            return n.contains("riser") ? .riser : .transition
        }
        if c.contains("hit") { return .hit }
        if c.contains("riser") || c.contains("swell") {
            if n.contains("swell") && !n.contains("riser") { return .transition }
            return .riser
        }
        if c.contains("transition") { return .transition }
        if c.contains("click") || c.contains("clock") { return .texture }
        if c.contains("drum") { return it.isOneShot ? .drumHit : .drumLoop }
        if c.contains("rhythm") || c.contains("story loop") { return .rhythm }
        if c.contains("pad") || c.contains("drone") || c.contains("texture") || c.contains("progression") || c.contains("chptrs") { return .pad }
        if c.contains("riff") || c.contains("melod") { return .melody }

        // Fallback to filename keywords for custom folders whose subfolder name is generic (e.g. "Trailer Pack", "My Sounds")
        if n.contains("riser") || n.contains("uplifter") { return .riser }
        if n.contains("whoosh") || n.contains("swoosh") || n.contains("swish") || n.contains("transition") || n.contains("swell") { return .transition }
        if n.contains("boom") || n.contains("braam") || n.contains("explosion") || n.contains("slam") { return .drumHit }
        if n.contains("hit") || n.contains("impact") || n.contains("stinger") { return .hit }
        if n.contains("click") || n.contains("tick") || n.contains("clock") || n.contains("ambien") || n.contains("rain") || n.contains("wind") { return .texture }
        if n.contains("pad") || n.contains("drone") || n.contains("atmos") { return .pad }
        if n.contains("drum") || n.contains("taiko") || n.contains("perc") { return it.isOneShot ? .drumHit : .drumLoop }
        if it.bpm != nil && (n.contains("loop") || n.contains("pulse") || n.contains("beat") || n.contains("rhythm")) { return .rhythm }
        return .melody
    }

    var label: String {
        switch self {
        case .pad: return "pad/drone (sustained bed)"
        case .melody: return "melody/riff"
        case .rhythm: return "rhythmic tonal loop"
        case .drumLoop: return "drum loop"
        case .drumHit: return "drum one-shot"
        case .hit: return "melodic hit/impact"
        case .riser: return "riser (peak at END of file)"
        case .transition: return "transition swell"
        case .texture: return "texture (clock/heartbeat/vinyl)"
        }
    }
}

enum SoundTags {
    private static let map: [(String, [String])] = [
        ("piano", ["piano"]), ("cello", ["cello", "strings"]), ("string", ["strings"]), ("guitar", ["guitar"]),
        ("synth", ["synth", "electronic"]), ("bass", ["bass", "low"]), ("sub", ["low", "bass"]), ("low", ["low", "dark"]),
        ("ghost", ["dark", "eerie"]), ("haunting", ["dark", "eerie"]), ("hollow", ["dark", "eerie"]),
        ("tension", ["tense", "dark"]), ("strain", ["tense"]), ("dusk", ["dark", "calm"]),
        ("cloud", ["airy", "bright", "calm"]), ("dawn", ["bright", "hopeful"]), ("sunrise", ["bright", "hopeful"]),
        ("spring", ["bright", "hopeful"]), ("airy", ["airy", "calm"]), ("light", ["calm"]),
        ("organ", ["church", "epic"]), ("church", ["church", "epic"]), ("bell", ["bell"]), ("brass", ["epic", "brass"]),
        ("boom", ["epic", "impact"]), ("impact", ["impact"]), ("war", ["epic", "action", "drums"]),
        ("battle", ["epic", "action"]), ("big", ["epic"]), ("tom", ["drums", "epic"]), ("titanium", ["action", "metal"]),
        ("metal", ["metal", "action"]), ("glitch", ["electronic", "glitch"]), ("crush", ["electronic", "glitch"]),
        ("clock", ["clock", "time", "tense"]), ("tick", ["clock", "time", "tense"]), ("timer", ["clock", "time"]),
        ("heart", ["heartbeat", "tense"]), ("vocal", ["vocal"]), ("reverse", ["reverse"]), ("swell", ["swell"]),
        ("puls", ["pulse", "action"]), ("driving", ["action", "pulse"]), ("thump", ["pulse", "action"]),
        ("somber", ["sad", "calm"]), ("felt", ["calm", "intimate", "sad"]), ("warm", ["calm", "warm"]),
        ("gentle", ["calm"]), ("wave", ["swell"]), ("ice", ["cold", "airy"]), ("harmonic", ["airy", "bright"]),
        ("flutter", ["tense"]), ("pluck", ["light"]), ("sinister", ["dark", "tense"]), ("suspense", ["tense", "dark"]),
        ("orchestral", ["epic"]), ("shaker", ["light", "percussion"]), ("kick", ["drums", "pulse"]),
        ("snare", ["drums"]), ("scratch", ["texture"]), ("vinyl", ["texture", "lofi"]), ("lofi", ["lofi"]),
        ("floor", ["pulse", "action"]), ("charge", ["action"]), ("electric", ["electronic"]),
        ("descending", ["falling"]), ("ascent", ["rising"]), ("riser", ["rising"]), ("chord", ["harmony"]),
        ("stab", ["tense", "action"]), ("groove", ["pulse"]), ("hat", ["light", "percussion"]), ("stick", ["light", "percussion"]),
        ("timpani", ["epic", "drums"]), ("roll", ["rising"]), ("drop", ["falling", "impact"]), ("knock", ["impact"]),
        ("fat", ["impact"]), ("delay", ["echo"]), ("wobble", ["electronic"]), ("high", ["bright"]),
        ("improv", ["intimate", "calm"]), ("feathered", ["airy", "calm", "strings"]), ("moog", ["synth", "electronic", "bass"]),
        ("sonar", ["ping", "tense", "dark"]), ("ping", ["ping", "airy"]), ("aurora", ["airy", "bright", "hopeful"]),
        ("horizon", ["epic", "hopeful", "airy"]), ("golden", ["warm", "hopeful", "bright"]), ("ethereal", ["airy", "calm", "bright"]),
        ("cold", ["cold", "dark", "eerie"]), ("fog", ["dark", "eerie", "tense"]), ("nightmare", ["dark", "eerie", "tense", "electronic"]),
        ("threat", ["tense", "action", "dark"]), ("suspicion", ["tense", "dark"]), ("pizzicato", ["strings", "pulse", "light"]),
        ("machine", ["electronic", "pulse", "action"]), ("pressure", ["tense", "pulse", "dark"]), ("melancholy", ["sad", "calm", "intimate"]),
        ("courage", ["hopeful", "epic"]), ("beautiful", ["warm", "hopeful", "calm"]), ("memory", ["sad", "intimate", "calm"]),
        ("neon", ["electronic", "synth"]), ("digital", ["electronic", "synth"]), ("analog", ["warm", "synth"]),
        ("woods", ["calm", "intimate", "nature"]), ("forest", ["calm", "nature", "texture"]), ("rain", ["calm", "sad", "nature", "texture"]),
        ("beach", ["calm", "airy", "nature", "texture"]), ("wind", ["airy", "cold", "swell"]), ("trex", ["epic", "impact", "low"]),
        ("steeple", ["epic", "impact", "low"]), ("ac guitar", ["guitar", "warm", "intimate"]), ("acgtr", ["guitar", "percussion", "pulse"]),
        ("e guitar", ["guitar", "airy"]), ("hush", ["calm", "intimate"]), ("stargaze", ["airy", "hopeful", "calm"]),
        ("takeoff", ["rising", "hopeful", "epic"]), ("buried", ["dark", "low", "sad"]), ("tremor", ["tense", "dark", "pulse"]),
        ("progression", ["harmony", "warm"]), ("eternal", ["epic", "hopeful", "airy"]), ("fly over", ["airy", "hopeful", "epic"]),
        ("whoosh", ["swell", "action", "rising"]), ("swoosh", ["swell", "action"]), ("swish", ["action", "light"]),
        ("braam", ["epic", "impact", "low", "dark"]), ("explosion", ["epic", "impact", "action"]), ("slam", ["impact", "action"]),
        ("taiko", ["epic", "drums", "action"]), ("epic", ["epic"]), ("trailer", ["epic", "action"]),
        ("action", ["action", "pulse"]), ("sad", ["sad", "calm"]), ("dark", ["dark", "tense"]),
        ("horror", ["dark", "eerie", "tense"]), ("happy", ["bright", "hopeful"]), ("chill", ["calm", "warm"]),
        ("ambient", ["airy", "calm", "texture"]), ("buồn", ["sad", "calm"]), ("kịch tính", ["tense", "action"]),
        ("hành động", ["action", "pulse"]), ("kinh dị", ["dark", "eerie", "tense"]), ("lãng mạn", ["warm", "hopeful"]),
    ]

    static func of(_ it: SoundItem) -> Set<String> {
        let blob = (it.name + " " + it.category + " " + (it.subcategory ?? "")).lowercased()
        var s = Set<String>()
        for (k, tags) in map where blob.contains(k) { s.formUnion(tags) }
        if it.tonality == .minor { s.insert("dark") }
        if it.tonality == .major { s.insert("bright") }
        return s
    }
}

// MARK: - Prompt understanding (offline)

struct PromptIntent {
    var duration: Double = 30
    var action = false, dramatic = false, calm = false, sad = false, happy = false
    var horror = false, epic = false, timeTick = false, heartbeat = false, romantic = false
    var wantsBreak = false, wantsBuild = false, endsWithHit = false
    var mode: KeyMode = .minor
    var bpm: Int? = nil
    var explicitKey: MusicalKey? = nil
    var matched: [String] = []
}

enum PromptParser {
    static func fold(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "đ", with: "d")
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "vi_VN"))
    }

    static func parse(_ prompt: String) -> PromptIntent {
        let t = fold(prompt)
        var i = PromptIntent()
        // Match diacritic keywords exactly when the user typed with accents (avoids "cuối"≈"cưới", "mà"≈"ma");
        // fall back to accent-folded matching when the prompt has no accents at all.
        let t0 = prompt.lowercased()
        let accented = t0 != fold(t0)
        func has(_ words: [String], _ tag: String) -> Bool {
            let hit = words.contains { w in
                let ww = " " + w + " "
                let hay0 = " " + t0.replacingOccurrences(of: #"[^\p{L}\p{N}#]+"#, with: " ", options: .regularExpression) + " "
                if accented { return hay0.contains(ww) || (w.count > 4 && t0.contains(w)) }
                let hayF = " " + fold(t0).replacingOccurrences(of: #"[^a-z0-9#]+"#, with: " ", options: .regularExpression) + " "
                return hayF.contains(" " + fold(w) + " ") || (w.count > 4 && hayF.contains(fold(w)))
            }
            if hit { i.matched.append(tag) }
            return hit
        }
        i.action = has(["hành động", "action", "chiến đấu", "đánh nhau", "rượt đuổi", "chạy trốn", "thể thao", "tốc độ", "đua xe", "võ thuật", "fight", "chase", "sport"], "hành động")
        i.dramatic = has(["kịch tính", "căng thẳng", "hồi hộp", "gay cấn", "tension", "suspense", "dramatic", "nghẹt thở", "bí ẩn", "mystery"], "kịch tính")
        i.calm = has(["trầm lắng", "lắng đọng", "nhẹ nhàng", "yên bình", "êm đềm", "tĩnh lặng", "calm", "chill", "thư giãn", "sâu lắng", "lắng xuống", "chậm rãi"], "trầm lắng")
        i.sad = has(["buồn", "sad", "chia ly", "u sầu", "đau thương", "cô đơn", "melancholy", "tiếc nuối", "hoài niệm"], "buồn")
        i.happy = has(["vui", "vui vẻ", "tươi sáng", "happy", "hy vọng", "hi vọng", "lạc quan", "bình minh", "rạng rỡ", "uplifting", "hopeful", "truyền cảm hứng", "inspiring"], "tươi sáng")
        i.romantic = has(["lãng mạn", "cưới", "đám cưới", "tình yêu", "wedding", "romantic", "love"], "lãng mạn")
        i.horror = has(["kinh dị", "con ma", "bóng ma", "ma quái", "rùng rợn", "horror", "ghost", "sợ hãi", "âm u", "creepy", "scary"], "kinh dị")
        i.epic = has(["hùng tráng", "epic", "hoành tráng", "trailer", "sử thi", "anh hùng", "cinematic", "điện ảnh"], "hoành tráng")
        i.timeTick = has(["đồng hồ", "đếm ngược", "thời gian", "tích tắc", "countdown", "clock", "timer"], "đồng hồ")
        i.heartbeat = has(["nhịp tim", "heartbeat", "tim đập"], "nhịp tim")
        i.wantsBreak = has(["khoảng trầm", "khoảng lắng", "đoạn lắng", "lắng xuống", "break", "breakdown", "nghỉ ngơi", "chùng lại", "khoảng lặng", "trầm lắng"], "có đoạn lắng")
        i.wantsBuild = has(["dồn dập", "tăng dần", "build", "cao trào", "bùng nổ", "climax", "mạnh dần"], "dồn dập")
        i.endsWithHit = has(["intro", "trailer", "logo", "mở đầu", "opening", "title", "kết mạnh", "reveal"], "kết bằng hit")

        // duration
        if let m = t.range(of: #"(\d+)\s*(phut|min)"#, options: .regularExpression) {
            let mins = Double(t[m].prefix { $0.isNumber }) ?? 0
            var total = mins * 60
            let rest = t[m.upperBound...]
            if let s = rest.range(of: #"^\s*(\d+)\s*(giay|s\b|sec)?"#, options: .regularExpression) {
                total += Double(rest[s].filter { $0.isNumber }) ?? 0
            }
            if total > 0 { i.duration = total }
        } else if let m = t.range(of: #"(\d+([.,]\d+)?)\s*(giay|s\b|sec|second|giây)"#, options: .regularExpression) {
            let num = t[m].prefix { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: ".")
            if let v = Double(num), v > 0 { i.duration = v }
        }
        i.duration = max(8, min(180, i.duration))

        // explicit bpm
        if let m = t.range(of: #"(\d{2,3})\s*bpm"#, options: .regularExpression) {
            i.bpm = Int(t[m].prefix { $0.isNumber })
        }
        // explicit key: "tong Am", "key D minor", "giong C truong"
        let orig = prompt.replacingOccurrences(of: "♯", with: "#")
        if let re = try? NSRegularExpression(pattern: #"(?i)(tông|tong|key|giọng|giong)\s+([A-G][#b]?)\s*(m\b|minor|thứ|thu|major|trưởng|truong)?"#),
           let m = re.firstMatch(in: orig, range: NSRange(orig.startIndex..., in: orig)),
           let r2 = Range(m.range(at: 2), in: orig), let root = PitchClass.parse(String(orig[r2])) {
            var mode: KeyMode = .major
            if let r3 = Range(m.range(at: 3), in: orig) {
                let q = fold(String(orig[r3]))
                if q.hasPrefix("m") && !q.hasPrefix("maj") || q.hasPrefix("thu") { mode = .minor }
            }
            i.explicitKey = MusicalKey(root: root, mode: mode)
        }

        let darkVotes = (i.action ? 1 : 0) + (i.dramatic ? 1 : 0) + (i.sad ? 1 : 0) + (i.horror ? 2 : 0)
        let brightVotes = (i.happy ? 2 : 0) + (i.romantic ? 1 : 0)
        i.mode = i.explicitKey?.mode ?? (brightVotes > darkVotes ? .major : .minor)
        if !(i.action || i.dramatic || i.calm || i.sad || i.happy || i.horror || i.epic || i.romantic) {
            i.dramatic = true // sensible cinematic default
            i.matched.append("điện ảnh (mặc định)")
        }
        // "trầm lắng" together with action/drama means a quiet section, not a calm piece
        if i.calm && (i.action || i.dramatic || i.epic || i.horror) { i.wantsBreak = true }
        return i
    }
}

// MARK: - Seeded RNG

struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x1234_5678 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - Offline composer

enum OfflineComposer {
    static func compose(_ req: ComposeRequest, items: [SoundItem]) -> Arrangement {
        var rng = SeededRNG(seed: req.seed)
        let intent = PromptParser.parse(req.prompt)
        let D = req.duration ?? intent.duration
        let mode = req.forcedKey?.mode ?? intent.mode
        let key: MusicalKey = req.forcedKey ?? intent.explicitKey ?? {
            // If user-added single-key tonal tracks exist, prefer a root where those tracks harmonize!
            var rootVotes: [Int: Int] = [:]
            for it in items where it.variants.count == 1 {
                guard let r = it.availableRoots.first else { continue }
                if (it.tonality == .minor && mode == .minor) || (it.tonality == .major && mode == .major) {
                    rootVotes[r, default: 0] += 2
                } else if it.tonality == .minor && mode == .major {
                    rootVotes[(r + 3) % 12, default: 0] += 1
                } else if it.tonality == .major && mode == .minor {
                    rootVotes[(r + 9) % 12, default: 0] += 1
                }
            }
            if let bestVote = rootVotes.values.max(), bestVote > 0 {
                let topRoots = rootVotes.filter { $0.value == bestVote }.map(\.key).sorted()
                return MusicalKey(root: topRoots.randomElement(using: &rng)!, mode: mode)
            }
            let roots = mode == .minor ? [9, 2, 4, 0, 7] : [0, 2, 7, 5, 9]
            return MusicalKey(root: roots.randomElement(using: &rng)!, mode: mode)
        }()
        let loopBPMs = Array(Set(items.compactMap { $0.bpm })).sorted()
        let wanted = req.forcedBPM ?? intent.bpm ?? ((intent.action || intent.epic || intent.wantsBuild) ? 120 : (intent.calm || intent.sad || intent.romantic) ? 90 : 120)
        let bpm = loopBPMs.min(by: { abs($0 - wanted) < abs($1 - wanted) }) ?? wanted
        let bar = 240.0 / Double(bpm)

        let sections = makeSections(intent, D: D, bar: bar)
        var b = Builder(items: items, intent: intent, cueKey: key, mode: mode, bpm: bpm,
                        preferAdded: req.preferAddedLibraries, rng: rng, D: D)

        // 1) Pad bed across the whole piece
        let padTags: Set<String> = intent.happy || intent.romantic ? ["bright", "hopeful", "airy"] :
            intent.horror ? ["dark", "eerie", "low"] : intent.calm && !intent.action ? ["calm", "airy"] : ["dark", "low", "tense"]
        if let pad = b.pick(.pad, padTags) {
            b.fill(pad, from: 0, to: D, volume: intent.action ? 0.42 : 0.62, fadeIn: min(3, D * 0.1), fadeOut: 2.5,
                   note: "Lớp nền (pad) phủ toàn bài, tạo không khí \(intent.horror ? "u ám" : intent.happy || intent.romantic ? "tươi sáng" : "điện ảnh").",
                   crossfade: 3)
        }

        // 2) Per-section layers
        for (idx, s) in sections.enumerated() {
            let len = s.end - s.start
            let prev = idx > 0 ? sections[idx - 1] : nil
            if s.energy < 0.35 {
                let melTags: Set<String> = intent.happy || intent.romantic ? ["piano", "bright", "warm"] :
                    intent.horror ? ["eerie", "tense", "strings"] : ["piano", "calm", "intimate", "sad"]
                if let mel = b.pick(.melody, melTags) {
                    let climaxLater = sections.dropFirst(idx + 1).contains { $0.energy >= 0.6 }
                    b.place(mel, at: s.start, length: min(mel.duration, len + 1.5), volume: climaxLater ? 0.62 : 0.8, fadeIn: 0.6, fadeOut: 1.5,
                            note: climaxLater ? "\(s.name): giai điệu \(mel.name) cho khoảng lắng, tạo tương phản trước cao trào."
                                              : "\(s.name): giai điệu \(mel.name) dẫn dắt cảm xúc.")
                }
                if intent.timeTick || intent.heartbeat {
                    let texTags: Set<String> = intent.heartbeat ? ["heartbeat"] : ["clock", "tense"]
                    if let tex = b.pick(.texture, texTags) {
                        b.place(tex, at: s.start, length: min(tex.duration, len), volume: 0.4, fadeIn: 0.5, fadeOut: 1,
                                note: "\(s.name): \(tex.name) giữ cảm giác hồi hộp trong lúc lắng.")
                    }
                }
            } else if s.energy < 0.75 {
                let rTags: Set<String> = intent.happy ? ["light", "bright"] : ["pulse", "action", "bass"]
                if let rh = b.pick(.rhythm, rTags, needBPM: true) {
                    b.fill(rh, from: s.start, to: s.end, volume: 0.66, fadeIn: idx == 0 ? 1.5 : 0.3, fadeOut: 0.4,
                           note: "\(s.name): pattern \(rh.name) (\(bpm) BPM) đẩy nhịp.")
                }
                if intent.action || intent.epic || intent.wantsBuild || intent.dramatic {
                    if let dl = b.pick(.drumLoop, ["light", "percussion", "pulse"], needBPM: true) {
                        b.fill(dl, from: s.start, to: s.end, volume: 0.5, fadeIn: 0.5, fadeOut: 0.3,
                               note: "\(s.name): trống nhẹ \(dl.name) tăng dần năng lượng.")
                    }
                }
                if intent.dramatic || intent.horror {
                    if let mel = b.pick(.melody, ["tense", "strings", "cello"]) {
                        b.place(mel, at: s.start, length: min(mel.duration, len), volume: 0.55, fadeIn: 1, fadeOut: 1,
                                note: "\(s.name): \(mel.name) tạo sức căng.")
                    }
                }
                if idx == 0, intent.timeTick, let tex = b.pick(.texture, ["clock"]) {
                    b.place(tex, at: s.start, length: min(tex.duration, len), volume: 0.4, fadeIn: 0.5, fadeOut: 0.5,
                            note: "\(s.name): tiếng đồng hồ theo yêu cầu.")
                }
            } else {
                let dTags: Set<String> = intent.happy ? ["light", "percussion", "pulse"] : ["epic", "action", "drums"]
                if let dl = b.pick(.drumLoop, dTags, needBPM: true) {
                    b.fill(dl, from: s.start, to: s.end, volume: 0.88, fadeIn: 0, fadeOut: 1.2,
                           note: "\(s.name): \(dl.name) – trống lớn cho cao trào.")
                }
                if let rh = b.pick(.rhythm, ["pulse", "action", "bass", "tense"], needBPM: true) {
                    b.fill(rh, from: s.start, to: s.end, volume: 0.7, fadeIn: 0, fadeOut: 1.2,
                           note: "\(s.name): \(rh.name) giữ nhịp dồn dập.")
                }
                if let hit = b.pick(.hit, intent.happy ? ["bright", "bell"] : ["epic", "impact", "brass", "dark"]) {
                    b.place(hit, at: s.start, length: min(hit.duration, max(2, D - s.start)), volume: 1.0, fadeIn: 0, fadeOut: 1.5,
                            note: "\(s.name): cú hit \(hit.name) mở màn cao trào, khớp tông.")
                }
                if let dh = b.pick(.drumHit, ["epic", "drums", "impact"]) {
                    b.place(dh, at: s.start, length: min(dh.duration, 4), volume: 0.8, fadeIn: 0, fadeOut: 1,
                            note: "\(s.name): \(dh.name) tăng lực cho cú hit.")
                }
            }

            // Transitions at boundaries
            if let p = prev {
                if s.energy >= 0.75 && p.energy < s.energy {
                    // riser that peaks exactly on the climax
                    let avail = s.start - p.start + 0.5
                    if let r = b.pickRiser(maxDuration: avail, prefer: intent.horror ? ["dark", "tense"] : ["rising", "tense", "swell"]) {
                        b.place(r, at: s.start - r.duration, length: nil, volume: 0.85, fadeIn: min(2, r.duration * 0.3), fadeOut: 0,
                                note: "Riser \(r.name) dâng lên và đạt đỉnh đúng lúc vào \(s.name).")
                    }
                } else if s.energy < p.energy - 0.2 {
                    if let tr = b.pick(.transition, ["calm", "reverse", "dark", "strings"]) {
                        b.place(tr, at: max(0, s.start - 1.0), length: min(tr.duration, 5), volume: 0.42, fadeIn: 0.3, fadeOut: 2.5,
                                note: "Chuyển cảnh \(tr.name) dẫn vào \(s.name).")
                    }
                }
            }
        }

        // 3) Ending impact for intros/trailers
        if intent.endsWithHit, let last = sections.last, last.energy >= 0.75, last.end - last.start >= bar * 2.5 {
            let t = (last.end - bar).rounded(toStep: bar / 2)
            if let h = b.pick(.hit, ["impact", "epic", "falling"], avoidUsed: true) {
                b.place(h, at: t, length: max(1.5, D - t), volume: 0.9, fadeIn: 0, fadeOut: min(1.5, (D - t) * 0.6),
                        note: "Cú chốt \(h.name) ở nhịp cuối – hợp để hiện logo/tiêu đề.")
            }
        }

        // 4) Guarantee active participation of user-added libraries when blending multiple sources
        b.ensureAddedLibrariesIncluded(sections: sections)

        let finalLanes = ArrangementFinalizer.finalize(b.lanes, items: items, duration: D, bpm: bpm)
        let moodWords = intent.matched.isEmpty ? "điện ảnh" : intent.matched.prefix(4).joined(separator: ", ")
        let isTrailer = PromptParser.fold(req.prompt).contains("trailer")
        let title = (isTrailer ? "Trailer " : intent.endsWithHit ? "Intro " : "Cue ") + (intent.action ? "hành động" : intent.horror ? "kinh dị" : intent.epic ? "hoành tráng" : intent.romantic ? "lãng mạn" :
            intent.happy ? "tươi sáng" : intent.sad ? "cảm xúc" : intent.calm ? "trầm lắng" : "kịch tính") + " – \(key.shortName)"
        let summary = "Hiểu mô tả: \(moodWords). Tông \(key.name), \(bpm) BPM, \(Int(D)) giây. " +
            sections.map { "\($0.name) (\(formatTime($0.start))–\(formatTime($0.end)))" }.joined(separator: " → ") + "."
        return Arrangement(title: title, summary: summary, key: key, bpm: bpm, duration: D, sections: sections,
                           lanes: finalLanes, engine: "Offline (bộ quy tắc)", prompt: req.prompt)
    }

    static func makeSections(_ i: PromptIntent, D: Double, bar: Double) -> [ArrangementSection] {
        typealias T = (String, Double, Double, Double, String)
        var tpl: [T]
        let energetic = i.action || i.epic || i.wantsBuild || i.dramatic
        if i.horror {
            tpl = [("Bất an", 0, 0.4, 0.25, "Không khí u ám, âm trầm kéo dài"),
                   ("Căng thẳng", 0.4, 0.78, 0.6, "Nhịp tăng dần, cảm giác có gì đó sắp tới"),
                   ("Bùng nổ", 0.78, 1, 1, "Cú hit mạnh như jump-scare")]
        } else if energetic && i.wantsBreak {
            tpl = [("Mở màn", 0, 0.22, 0.5, "Nền trầm + nhịp nhẹ, giới thiệu không khí"),
                   ("Trầm lắng", 0.22, 0.45, 0.2, "Khoảng lặng, chỉ còn giai điệu mỏng"),
                   ("Dồn dập", 0.45, 0.75, 0.7, "Nhịp và trống quay lại, tăng tốc"),
                   ("Cao trào", 0.75, 1, 1, "Hit + trống lớn, bùng nổ đến hết")]
        } else if energetic {
            tpl = [("Mở màn", 0, 0.25, 0.45, "Giới thiệu không khí"),
                   ("Tăng tốc", 0.25, 0.65, 0.7, "Nhịp dồn dần"),
                   ("Cao trào", 0.65, 1, 1, "Bùng nổ")]
        } else {
            tpl = [("Mở đầu", 0, 0.3, 0.2, "Nhẹ nhàng giới thiệu"),
                   ("Phát triển", 0.3, 0.75, i.happy || i.romantic ? 0.5 : 0.3, "Giai điệu chính"),
                   ("Kết", 0.75, 1, 0.25, "Lắng dần")]
        }
        var out: [ArrangementSection] = []
        var lastEnd = 0.0
        for (n, (name, a, bEnd, e, desc)) in tpl.enumerated() {
            let start = n == 0 ? 0 : lastEnd
            var end = n == tpl.count - 1 ? D : max(start + bar, (bEnd * D).rounded(toStep: bar))
            end = min(end, D)
            if end - start < bar * 0.75 && n != tpl.count - 1 { continue }
            _ = a
            out.append(ArrangementSection(name: name, start: start, end: end, energy: e, description: desc))
            lastEnd = end
        }
        return out
    }

    struct Builder {
        let items: [SoundItem]
        let intent: PromptIntent
        let cueKey: MusicalKey
        let mode: KeyMode
        let bpm: Int
        let preferAdded: Bool
        let hasBothSources: Bool
        var rng: SeededRNG
        let D: Double
        var lanes: [StackLane] = []
        var used: Set<String> = []

        init(items: [SoundItem], intent: PromptIntent, cueKey: MusicalKey, mode: KeyMode, bpm: Int,
             preferAdded: Bool, rng: SeededRNG, D: Double) {
            self.items = items
            self.intent = intent
            self.cueKey = cueKey
            self.mode = mode
            self.bpm = bpm
            self.preferAdded = preferAdded
            let hasAdded = items.contains { $0.id.hasPrefix("my:") }
            let hasMultiply = items.contains { !$0.id.hasPrefix("my:") }
            self.hasBothSources = hasAdded && hasMultiply
            self.rng = rng
            self.D = D
        }

        var avoid: Set<String> {
            if intent.happy || intent.romantic { return ["sad", "dark", "eerie", "tense", "glitch"] }
            if intent.horror { return ["bright", "hopeful", "warm"] }
            if intent.action || intent.dramatic { return ["hopeful", "warm"] }
            return []
        }

        /// Ensures single-key tonal user files never clash out-of-key with `cueKey`.
        func isKeyCompatible(_ it: SoundItem) -> Bool {
            guard it.variants.count == 1, let r = it.availableRoots.first else { return true }
            if (it.tonality == .minor && cueKey.mode == .minor) || (it.tonality == .major && cueKey.mode == .major) {
                return r == cueKey.root
            }
            if (it.tonality == .minor && cueKey.mode == .major) || (it.tonality == .major && cueKey.mode == .minor) {
                return r == cueKey.relative.root
            }
            return r == cueKey.root || r == cueKey.relative.root
        }

        func score(_ it: SoundItem, _ want: Set<String>) -> Double {
            let tags = SoundTags.of(it)
            var s = Double(tags.intersection(want).count) * 2 - Double(tags.intersection(avoid).count) * 1.5
            switch (it.tonality, mode) {
            case (.minor, .minor), (.major, .major): s += 2
            case (.both, _), (.unspecified, _): s += 1.2
            case (.anyKey, _), (.atonal, _): s += 1.2
            default: s -= 0.5
            }
            if preferAdded && hasBothSources && it.id.hasPrefix("my:") {
                s += 1.8
            }
            return s
        }

        mutating func pick(_ role: SoundRole, _ want: Set<String>, needBPM: Bool = false, avoidUsed: Bool = true) -> SoundItem? {
            var cands = items.filter { SoundRole.of($0) == role && isKeyCompatible($0) }
            if needBPM {
                let withBPM = cands.filter { $0.bpm == bpm }
                if !withBPM.isEmpty {
                    cands = withBPM
                } else {
                    let closeBPM = cands.filter { $0.bpm == nil }
                    if !closeBPM.isEmpty { cands = closeBPM }
                }
            }
            if avoidUsed { let fresh = cands.filter { !used.contains($0.id) }; if !fresh.isEmpty { cands = fresh } }
            guard !cands.isEmpty else { return nil }
            let ranked = cands.map { ($0, score($0, want) + Double.random(in: 0..<1.5, using: &rng)) }.sorted { $0.1 > $1.1 }
            let top = Array(ranked.prefix(3))
            let chosen = top.randomElement(using: &rng)!.0
            used.insert(chosen.id)
            return chosen
        }

        mutating func pickRiser(maxDuration: Double, prefer: Set<String>) -> SoundItem? {
            let cands = items.filter {
                SoundRole.of($0) == .riser && isKeyCompatible($0) && $0.duration <= maxDuration + 0.01 && !used.contains($0.id)
            }
            guard !cands.isEmpty else { return nil }
            let ranked = cands.map { ($0, score($0, prefer) + $0.duration / max(1, maxDuration) + Double.random(in: 0..<1.2, using: &rng)) }
                .sorted { $0.1 > $1.1 }
            let chosen = ranked.prefix(2).randomElement(using: &rng)!.0
            used.insert(chosen.id)
            return chosen
        }

        mutating func place(_ it: SoundItem, at t: Double, length: Double?, volume: Float, fadeIn: Double, fadeOut: Double, note: String) {
            guard t < D else { return }
            let taggedNote = it.id.hasPrefix("my:") && !note.contains(it.pack) ? "[\(it.pack)] \(note)" : note
            lanes.append(StackLane(itemID: it.id, offset: max(0, t), volume: volume, length: length,
                                   fadeIn: fadeIn > 0 ? fadeIn : nil, fadeOut: fadeOut > 0 ? fadeOut : nil, note: taggedNote))
        }

        /// Ensure at least 2 layers come from user-added packs when both Multiply and user-added packs are enabled.
        mutating func ensureAddedLibrariesIncluded(sections: [ArrangementSection]) {
            guard preferAdded && hasBothSources else { return }
            let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            var addedCount = lanes.filter { byID[$0.itemID]?.id.hasPrefix("my:") == true }.count
            guard addedCount < 2 else { return }

            let availableAdded = items.filter { $0.id.hasPrefix("my:") && isKeyCompatible($0) && !used.contains($0.id) }
            guard !availableAdded.isEmpty else { return }

            let climaxSec = sections.max(by: { $0.energy < $1.energy }) ?? sections.last
            let introSec = sections.first

            for cand in availableAdded.shuffled(using: &rng) {
                if addedCount >= 2 { break }
                let role = SoundRole.of(cand)
                used.insert(cand.id)
                switch role {
                case .hit, .drumHit:
                    let t = climaxSec?.start ?? 0
                    place(cand, at: t, length: min(cand.duration, max(2, D - t)), volume: 0.85, fadeIn: 0, fadeOut: 1.2,
                          note: "Điểm nhấn từ kho \(cand.pack) tăng lực cho đoạn \(climaxSec?.name ?? "cao trào").")
                    addedCount += 1
                case .riser:
                    let target = climaxSec?.start ?? (D * 0.65)
                    if target >= cand.duration {
                        place(cand, at: target - cand.duration, length: nil, volume: 0.8, fadeIn: min(1.5, cand.duration * 0.3), fadeOut: 0,
                              note: "Riser từ kho \(cand.pack) đẩy cao trào.")
                        addedCount += 1
                    }
                case .transition:
                    let cut = sections.dropFirst().first?.start ?? (D * 0.5)
                    place(cand, at: max(0, cut - min(1.2, cand.duration * 0.4)), length: min(cand.duration, 6), volume: 0.65, fadeIn: 0.2, fadeOut: 1.5,
                          note: "Hiệu ứng chuyển cảnh từ kho \(cand.pack).")
                    addedCount += 1
                case .texture, .pad:
                    let start = introSec?.start ?? 0
                    let end = introSec?.end ?? min(D, 12)
                    place(cand, at: start, length: min(cand.duration, end - start + 2), volume: 0.45, fadeIn: 1.2, fadeOut: 2.0,
                          note: "Lớp không gian từ kho \(cand.pack) làm dày màu âm thanh.")
                    addedCount += 1
                case .melody, .rhythm, .drumLoop:
                    if cand.bpm == nil || cand.bpm == bpm {
                        let sec = (role == .melody ? sections.min(by: { $0.energy < $1.energy }) : climaxSec) ?? introSec
                        let start = sec?.start ?? 0
                        let segLen = (sec?.end ?? D) - start
                        place(cand, at: start, length: min(cand.duration, segLen), volume: 0.65, fadeIn: 0.6, fadeOut: 1.4,
                              note: "Lớp nhạc/nhịp từ kho \(cand.pack) phối hợp cùng thư viện chính.")
                        addedCount += 1
                    }
                }
            }
        }

        /// Repeat a sound back-to-back to cover [from, to).
        mutating func fill(_ it: SoundItem, from: Double, to: Double, volume: Float, fadeIn: Double, fadeOut: Double,
                           note: String, crossfade: Double = 0) {
            guard it.duration > max(0.5, crossfade * 2) else { return }
            var t = from
            var first = true
            while t < to - 0.25 {
                let remaining = to - t
                let len = min(it.duration, remaining)
                let last = len >= remaining - 0.01
                place(it, at: t, length: len < it.duration ? len : nil, volume: volume,
                      fadeIn: first ? fadeIn : crossfade, fadeOut: last ? fadeOut : crossfade,
                      note: first ? note : "(nối tiếp) " + it.name)
                first = false
                if last { break }
                t += it.duration - crossfade
            }
        }
    }
}

extension Double {
    func rounded(toStep step: Double) -> Double {
        guard step > 0 else { return self }
        return (self / step).rounded() * step
    }
}

// MARK: - Finalizer (shared by offline + Gemini)

enum ArrangementFinalizer {
    static func finalize(_ input: [StackLane], items: [SoundItem], duration D: Double, bpm: Int) -> [StackLane] {
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let beat = 60.0 / Double(max(40, bpm))
        var lanes: [StackLane] = []
        for var l in input {
            guard let it = byID[l.itemID], l.offset < D - 0.2 else { continue }
            l.offset = max(0, l.offset)
            if it.bpm != nil && !it.isOneShot { l.offset = l.offset.rounded(toStep: beat) }
            var eff = l.effectiveLength(fileDuration: it.duration)
            if l.offset + eff > D {
                eff = D - l.offset
                l.length = eff
                l.fadeOut = max(l.fadeOut ?? 0, min(2.5, eff * 0.35))
            }
            if eff < 0.3 { continue }
            if let fi = l.fadeIn { l.fadeIn = min(fi, eff * 0.6) }
            if let fo = l.fadeOut { l.fadeOut = min(fo, eff * 0.6) }
            l.volume = max(0.05, min(1.2, l.volume))
            lanes.append(l)
        }
        // Snap risers so their peak (end of file) lands on a nearby hit
        let hitStarts = lanes.compactMap { l -> Double? in
            guard let it = byID[l.itemID] else { return nil }
            let r = SoundRole.of(it)
            return (r == .hit || r == .drumHit) ? l.offset : nil
        }
        for i in lanes.indices {
            guard let it = byID[lanes[i].itemID], SoundRole.of(it) == .riser else { continue }
            let end = lanes[i].offset + it.duration
            if let h = hitStarts.min(by: { abs($0 - end) < abs($1 - end) }), abs(h - end) <= 3, h - it.duration >= 0 {
                lanes[i].offset = h - it.duration
                lanes[i].length = nil
                lanes[i].fadeOut = nil
            }
        }
        return lanes.sorted { $0.offset < $1.offset }
    }
}

// MARK: - Gemini

struct TokenUsage: Codable, Hashable {
    var prompt: Int
    var output: Int
    var total: Int
}

/// Parsed from a 429 RESOURCE_EXHAUSTED error (google.rpc.QuotaFailure + RetryInfo).
struct QuotaInfo: Codable, Hashable {
    var kind: String          // RPM, RPD, TPM, TPD or ?
    var quotaId: String
    var limit: Int?
    var retryAfter: Double?
    var message: String

    static func label(_ kind: String) -> String {
        switch kind {
        case "RPM": return "yêu cầu/phút"
        case "RPD": return "yêu cầu/ngày"
        case "TPM": return "token/phút"
        case "TPD": return "token/ngày"
        default: return "hạn mức"
        }
    }
    var kindLabel: String { QuotaInfo.label(kind) }

    static func parse(_ json: [String: Any], message: String) -> QuotaInfo {
        var info = QuotaInfo(kind: "?", quotaId: "", limit: nil, retryAfter: nil, message: message)
        let details = ((json["error"] as? [String: Any])?["details"] as? [[String: Any]]) ?? []
        for d in details {
            let t = d["@type"] as? String ?? ""
            if t.hasSuffix("QuotaFailure"), let v = (d["violations"] as? [[String: Any]])?.first {
                let qid = (v["quotaId"] as? String) ?? (v["quotaMetric"] as? String) ?? ""
                info.quotaId = qid
                if let str = v["quotaValue"] as? String { info.limit = Int(str) }
                else if let n = v["quotaValue"] as? Int { info.limit = n }
                let l = qid.lowercased()
                let token = l.contains("token")
                if l.contains("perday") { info.kind = token ? "TPD" : "RPD" }
                else if l.contains("perminute") { info.kind = token ? "TPM" : "RPM" }
            }
            if t.hasSuffix("RetryInfo"), let str = d["retryDelay"] as? String {
                info.retryAfter = Double(str.replacingOccurrences(of: "s", with: ""))
            }
        }
        if info.retryAfter == nil, let r = message.range(of: #"retry in ([\d.]+)s"#, options: .regularExpression) {
            info.retryAfter = Double(message[r].filter { $0.isNumber || $0 == "." })
        }
        return info
    }
}

enum GeminiError: LocalizedError {
    case noKey, http(Int, String), badResponse(String), quota(QuotaInfo)
    var errorDescription: String? {
        switch self {
        case .noKey: return "Chưa có Gemini API key"
        case .quota(let q):
            var s = "Hết hạn mức (429)"
            if q.kind != "?" { s += " – \(q.kindLabel)" }
            if let l = q.limit { s += " (giới hạn \(l))" }
            if q.limit == 0 {
                return "Model này không có hạn mức miễn phí (\(q.kindLabel) = 0) – cần bật thanh toán trên AI Studio hoặc chọn model khác"
            }
            if q.kind == "RPD" || q.kind == "TPD" {
                s += " – đã dùng hết phần trong ngày, reset lúc 15:00 giờ VN"
            } else if let r = q.retryAfter {
                s += ", thử lại sau \(GeminiError.duration(r))"
            }
            return s
        case .http(let c, let m):
            if c == 400 && m.lowercased().contains("api key") { return "API key không hợp lệ" }
            if c == 403 { return "Key không có quyền (403): \(m)" }
            if c == 429 { return "Hết hạn mức miễn phí tạm thời (429) – thử lại sau ít phút" }
            if c == 404 { return "Model đã ngừng hoạt động hoặc không còn trên API (404)" }
            if c >= 500 { return "Máy chủ Gemini đang quá tải (\(c)) – thử lại sau" }
            return "Lỗi Gemini \(c): \(m)"
        case .badResponse(let m): return "Phản hồi không hợp lệ: \(m)"
        }
    }
}

extension GeminiError {
    static func duration(_ sec: Double) -> String {
        let s = Int(sec.rounded(.up))
        if s >= 3600 { return "\(s / 3600) giờ \((s % 3600) / 60) phút" }
        if s >= 60 { return "\(s / 60) phút \(s % 60)s" }
        return "\(s)s"
    }

    static func describe(_ error: Error) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .timedOut: return "quá thời gian chờ – model phản hồi quá chậm"
            case .notConnectedToInternet, .networkConnectionLost: return "mất kết nối mạng"
            default: return u.localizedDescription
            }
        }
        return error.localizedDescription
    }

    /// Errors where trying a different (faster / other-quota) model makes sense.
    static func isRetryableWithOtherModel(_ error: Error) -> Bool {
        if let u = error as? URLError { return u.code == .timedOut }
        guard let g = error as? GeminiError else { return false }
        switch g {
        case .quota: return true
        case .http(let c, _): return c == 404 || c >= 500
        case .badResponse: return true
        case .noKey: return false
        }
    }
}

struct GeminiClient {
    let apiKey: String
    var model: String
    static let base = "https://generativelanguage.googleapis.com/v1beta"

    private func request(_ path: String, body: [String: Any]?) async throws -> [String: Any] {
        guard !apiKey.isEmpty else { throw GeminiError.noKey }
        var req = URLRequest(url: URL(string: GeminiClient.base + path)!)
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        // Large reasoning models can think for minutes before the first byte arrives.
        req.timeoutInterval = body == nil ? 30 : 300
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard code == 200 else {
            let msg = ((json["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? ""
            if code == 429 { throw GeminiError.quota(QuotaInfo.parse(json, message: msg)) }
            throw GeminiError.http(code, msg)
        }
        return json
    }

    static func usage(from json: [String: Any]) -> TokenUsage? {
        guard let u = json["usageMetadata"] as? [String: Any] else { return nil }
        let p = u["promptTokenCount"] as? Int ?? 0
        let o = (u["candidatesTokenCount"] as? Int ?? 0) + (u["thoughtsTokenCount"] as? Int ?? 0)
        return TokenUsage(prompt: p, output: o, total: u["totalTokenCount"] as? Int ?? p + o)
    }

    struct ModelInfo { let displayName: String; let inputTokenLimit: Int?; let outputTokenLimit: Int? }

    /// Model metadata (does not consume generate quota).
    func modelInfo(_ name: String) async throws -> ModelInfo {
        let json = try await request("/models/\(name)", body: nil)
        return ModelInfo(displayName: json["displayName"] as? String ?? name,
                         inputTokenLimit: json["inputTokenLimit"] as? Int,
                         outputTokenLimit: json["outputTokenLimit"] as? Int)
    }

    /// Tiny request to see whether the model is currently usable (consumes 1 request of quota).
    func ping() async throws -> TokenUsage? {
        let body: [String: Any] = [
            "contents": [["role": "user", "parts": [["text": "Reply with: ok"]]]],
            "generationConfig": ["maxOutputTokens": 16, "temperature": 0],
        ]
        let json = try await request("/models/\(model):generateContent", body: body)
        return GeminiClient.usage(from: json)
    }

    /// Models that make sense for arranging (text reasoning + JSON output), best first.
    static func arrangerModels(_ names: [String]) -> [String] {
        let bad = ["image", "tts", "live", "audio", "embedding", "vision", "learnlm", "gemma", "robotics",
                   "computer-use", "native", "transcribe", "omni", "nano-banana", "customtools", "veo", "lyria", "imagen"]
        let ok = names.filter { n in n.hasPrefix("gemini") && !bad.contains { n.contains($0) } }
        func version(_ n: String) -> Double {
            guard let r = n.range(of: #"gemini-(\d+(\.\d+)?)"#, options: .regularExpression) else { return 0 }
            return Double(n[r].dropFirst("gemini-".count)) ?? 0
        }
        return ok.sorted { a, b in
            func rank(_ n: String) -> (Int, Int, Double) {
                let stable = (n.contains("preview") || n.contains("exp")) ? 0 : 1
                let notLite = n.contains("lite") ? 0 : 1
                return (stable, notLite, version(n) + (n.contains("latest") ? 0.01 : 0))
            }
            let ra = rank(a), rb = rank(b)
            if ra.2 != rb.2 && ra.0 == rb.0 && ra.1 == rb.1 { return ra.2 > rb.2 }
            if ra.0 != rb.0 { return ra.0 > rb.0 }
            if ra.1 != rb.1 { return ra.1 > rb.1 }
            return ra.2 > rb.2
        }
    }

    func listModels() async throws -> [String] {
        var names: [String] = []
        var token: String? = nil
        repeat {
            let path = "/models?pageSize=200" + (token.map { "&pageToken=\($0)" } ?? "")
            let json = try await request(path, body: nil)
            for m in (json["models"] as? [[String: Any]]) ?? [] {
                let methods = m["supportedGenerationMethods"] as? [String] ?? []
                if methods.contains("generateContent"), let n = m["name"] as? String {
                    names.append(n.replacingOccurrences(of: "models/", with: ""))
                }
            }
            token = json["nextPageToken"] as? String
        } while token != nil && names.count < 1000
        return names
    }

    static func pickBest(_ names: [String]) -> String? {
        let bad = ["image", "tts", "live", "audio", "embedding", "vision", "learnlm", "gemma", "robotics", "computer-use", "native"]
        let cands = names.filter { n in n.hasPrefix("gemini") && n.contains("flash") && !bad.contains { n.contains($0) } }
        func version(_ n: String) -> Double {
            guard let r = n.range(of: #"gemini-(\d+(\.\d+)?)"#, options: .regularExpression) else { return 0 }
            return Double(n[r].dropFirst("gemini-".count)) ?? 0
        }
        let ranked = cands.sorted { a, b in
            func rank(_ n: String) -> (Int, Int, Double) {
                let stable = (n.contains("preview") || n.contains("exp")) ? 0 : 1
                let notLite = n.contains("lite") ? 0 : 1
                return (stable, notLite, version(n))
            }
            let ra = rank(a), rb = rank(b)
            if ra.0 != rb.0 { return ra.0 > rb.0 }
            if ra.1 != rb.1 { return ra.1 > rb.1 }
            return ra.2 > rb.2
        }
        if let latest = names.first(where: { $0 == "gemini-flash-latest" }), ranked.isEmpty { return latest }
        return ranked.first ?? names.first { $0.contains("flash") }
    }

    func generateJSON(system: String, user: String, schema: [String: Any], temperature: Double) async throws -> (String, TokenUsage?) {
        try await generateMultimodalJSON(system: system, parts: [["text": user]], schema: schema, temperature: temperature)
    }

    func generateMultimodalJSON(system: String, parts: [[String: Any]], schema: [String: Any], temperature: Double) async throws -> (String, TokenUsage?) {
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": [
                "temperature": temperature,
                "responseMimeType": "application/json",
                "responseSchema": schema,
            ],
        ]
        let json = try await request("/models/\(model):generateContent", body: body)
        guard let cands = json["candidates"] as? [[String: Any]], let first = cands.first else {
            let fb = (json["promptFeedback"] as? [String: Any]).map { "\($0)" } ?? "không có candidates"
            throw GeminiError.badResponse(fb)
        }
        let outParts = ((first["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        let text = outParts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw GeminiError.badResponse("rỗng (finishReason: \(first["finishReason"] ?? "?"))") }
        return (text, GeminiClient.usage(from: json))
    }
}

enum GeminiComposer {
    static let schema: [String: Any] = [
        "type": "OBJECT",
        "properties": [
            "title": ["type": "STRING"],
            "summary": ["type": "STRING"],
            "key_root": ["type": "STRING", "enum": PitchClass.names],
            "key_mode": ["type": "STRING", "enum": ["major", "minor"]],
            "bpm": ["type": "INTEGER"],
            "duration": ["type": "NUMBER"],
            "sections": ["type": "ARRAY", "items": [
                "type": "OBJECT",
                "properties": [
                    "name": ["type": "STRING"], "start": ["type": "NUMBER"], "end": ["type": "NUMBER"],
                    "energy": ["type": "NUMBER"], "description": ["type": "STRING"],
                ],
                "required": ["name", "start", "end", "energy", "description"],
            ]],
            "layers": ["type": "ARRAY", "items": [
                "type": "OBJECT",
                "properties": [
                    "sound_id": ["type": "STRING"], "start": ["type": "NUMBER"], "length": ["type": "NUMBER"],
                    "volume": ["type": "NUMBER"], "fade_in": ["type": "NUMBER"], "fade_out": ["type": "NUMBER"],
                    "reason": ["type": "STRING"],
                ],
                "required": ["sound_id", "start", "length", "volume", "fade_in", "fade_out", "reason"],
            ]],
        ],
        "required": ["title", "summary", "key_root", "key_mode", "bpm", "duration", "sections", "layers"],
    ]

    static let system = """
    You are an expert film-score arranger working inside a macOS app. You build short cinematic cues by LAYERING \
    pre-recorded sounds from the user's libraries (both built-in Multiply Sound packs and custom music/SFX packs added by the user).

    How the library works:
    - Items with "source": "multiply" (or multi-key tonal items without "fixed_key") exist in all 12 keys; the app automatically \
    picks the variant matching the chosen cue key (major-only sounds use relative major when cue is minor and vice-versa). \
    So you choose ONE key for the whole cue.
    - Items with "source": "user_added" come from folders the user personally added to the app:
      * Atonal items ("tonality": "atonal" – drums, booms, hits, risers, whooshes, ambience, foley) fit ANY key seamlessly.
      * Single-key tonal items have a "fixed_key" field (e.g. "A minor"): only use a "fixed_key" item if your chosen cue key is \
      that same key or its relative major/minor (or choose the cue key to match a great "fixed_key" user music track!).
    - Loops with a bpm fit cues at that same bpm. Choose the cue bpm from available loop bpms when using rhythmic loops. \
    Sustained pads, ambience, melodies without bpm, and one-shot SFX work at any bpm.
    - "length" trims a layer (seconds played from file start). Never exceed file duration. Loops can be repeated back-to-back.
    - Risers reach their PEAK at the very END of the file: place a riser so start + duration == the moment of the hit/climax, \
    and do not trim risers.
    - Hits/impacts/booms should land on section boundaries (cuts); whooshes/transitions bridge across cuts.
    - Snap starts of rhythmic loops to the beat grid (beat = 60/bpm s, bar = 4 beats).

    Craft rules:
    - Follow the user's description precisely (duration, mood, structure such as a quiet/breakdown section, build-ups, ending).
    - Actively combine sounds across DIFFERENT packs in the catalog — especially blending the user's added packs ("source": "user_added") \
    with "multiply" packs whenever both are present in the catalog!
    - Typical cue: a pad/ambience bed across the cue, a melody/music stem for emotional/quiet parts, rhythm + drum loops for energy, \
    risers/whooshes into climaxes, hits/booms on climaxes, transitions when energy drops, textures for suspense.
    - A quiet section must really be sparse (pad/ambience + one soft melody/texture, no heavy drums).
    - Use 6–15 layers. Volumes 0.3–1.0 (beds ~0.5, leads ~0.8, hits ~1.0). Use fade_in/fade_out (seconds) generously for smooth joins.
    - sections: contiguous, cover 0..duration, energy 0..1.
    - Write title, summary, section names/descriptions and reasons in VIETNAMESE, concise and vivid (mention the pack name when using a "user_added" sound).
    - Use ONLY sound_id values from the catalog.
    """

    struct LayerJSON: Decodable {
        let sound_id: String
        let start: Double
        let length: Double
        let volume: Double
        let fade_in: Double
        let fade_out: Double
        let reason: String

        enum CodingKeys: String, CodingKey {
            case sound_id, id, start, offset, length, duration, volume, fade_in, fade_out, reason, note
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            sound_id = (try? c.decode(String.self, forKey: .sound_id))
                ?? (try? c.decode(String.self, forKey: .id)) ?? ""
            start = (try? c.decode(Double.self, forKey: .start))
                ?? (try? c.decode(Double.self, forKey: .offset)) ?? 0
            length = (try? c.decode(Double.self, forKey: .length))
                ?? (try? c.decode(Double.self, forKey: .duration)) ?? 0
            volume = (try? c.decode(Double.self, forKey: .volume)) ?? 0.75
            fade_in = (try? c.decode(Double.self, forKey: .fade_in)) ?? 0
            fade_out = (try? c.decode(Double.self, forKey: .fade_out)) ?? 0
            reason = (try? c.decode(String.self, forKey: .reason))
                ?? (try? c.decode(String.self, forKey: .note)) ?? ""
        }
    }

    struct SectionJSON: Decodable {
        let name: String
        let start: Double
        let end: Double
        let energy: Double
        let description: String

        enum CodingKeys: String, CodingKey { case name, start, end, energy, description }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decode(String.self, forKey: .name)) ?? "Đoạn"
            start = (try? c.decode(Double.self, forKey: .start)) ?? 0
            end = (try? c.decode(Double.self, forKey: .end)) ?? 0
            energy = (try? c.decode(Double.self, forKey: .energy)) ?? 0.5
            description = (try? c.decode(String.self, forKey: .description)) ?? ""
        }
    }

    struct PlanJSON: Decodable {
        let title: String
        let summary: String
        let key_root: String
        let key_mode: String
        let bpm: Int
        let duration: Double
        let sections: [SectionJSON]
        let layers: [LayerJSON]

        enum CodingKeys: String, CodingKey {
            case title, summary, key_root, key_mode, bpm, duration, sections, layers
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try? c.decode(String.self, forKey: .title)) ?? "Bản phối AI"
            summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
            key_root = (try? c.decode(String.self, forKey: .key_root)) ?? "A"
            key_mode = (try? c.decode(String.self, forKey: .key_mode)) ?? "minor"
            if let bInt = try? c.decode(Int.self, forKey: .bpm) {
                bpm = bInt
            } else if let bDbl = try? c.decode(Double.self, forKey: .bpm) {
                bpm = Int(bDbl.rounded())
            } else {
                bpm = 120
            }
            duration = (try? c.decode(Double.self, forKey: .duration)) ?? 30
            sections = (try? c.decode([SectionJSON].self, forKey: .sections)) ?? []
            layers = try c.decode([LayerJSON].self, forKey: .layers)
        }
    }

    static let jsonFormatInstruction = """

    Output format (CRITICAL):
    Return ONLY a single valid JSON object (no markdown code fences, no extra prose) with this exact structure:
    {
      "title": "Tên bản nhạc (Vietnamese)",
      "summary": "Tóm tắt cấu trúc & cảm xúc (Vietnamese)",
      "key_root": "C|C#|D|Eb|E|F|F#|G|Ab|A|Bb|B",
      "key_mode": "major|minor",
      "bpm": 120,
      "duration": 30,
      "sections": [
        {"name": "Mở màn", "start": 0, "end": 10, "energy": 0.4, "description": "Mô tả ngắn tiếng Việt"}
      ],
      "layers": [
        {"sound_id": "s1", "start": 0, "length": 30, "volume": 0.55, "fade_in": 2.0, "fade_out": 2.5, "reason": "Lý do chọn lớp âm này bằng tiếng Việt"}
      ]
    }
    """

    static func stripCodeFences(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let nl = s.firstIndex(of: "\n") { s = String(s[s.index(after: nl)...]) }
            if let endFence = s.range(of: "```", options: .backwards) { s = String(s[..<endFence.lowerBound]) }
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let firstBrace = s.firstIndex(of: "{"), let lastBrace = s.lastIndex(of: "}") {
            s = String(s[firstBrace...lastBrace])
        }
        return s
    }

    /// Keeps LLM catalog compact (<500 items) even if a user adds a 2,000-file SFX folder,
    /// while guaranteeing rich representation from EVERY user-added pack and role.
    static func selectCatalogPool(_ items: [SoundItem], seed: UInt64) -> [SoundItem] {
        let maxCatalog = 480
        guard items.count > maxCatalog else { return items }
        var rng = SeededRNG(seed: seed)
        let multiply = items.filter { !$0.id.hasPrefix("my:") }
        let added = items.filter { $0.id.hasPrefix("my:") }
        if added.isEmpty {
            return Array(multiply.shuffled(using: &rng).prefix(maxCatalog))
        }
        if multiply.isEmpty {
            return balancedSample(added, limit: maxCatalog, rng: &rng)
        }
        let addedQuota = min(added.count, max(120, maxCatalog / 2))
        let multQuota = min(multiply.count, maxCatalog - addedQuota)
        return balancedSample(multiply, limit: multQuota, rng: &rng)
            + balancedSample(added, limit: addedQuota, rng: &rng)
    }

    private static func balancedSample(_ list: [SoundItem], limit: Int, rng: inout SeededRNG) -> [SoundItem] {
        guard list.count > limit else { return list }
        var byBucket: [String: [SoundItem]] = [:]
        for it in list {
            let key = "\(it.pack)|\(SoundRole.of(it).rawValue)"
            byBucket[key, default: []].append(it)
        }
        for k in byBucket.keys { byBucket[k]?.shuffle(using: &rng) }
        var out: [SoundItem] = []
        let keys = byBucket.keys.sorted()
        var round = 0
        while out.count < limit {
            var progressed = false
            for k in keys {
                if let arr = byBucket[k], round < arr.count {
                    out.append(arr[round])
                    progressed = true
                    if out.count >= limit { break }
                }
            }
            if !progressed { break }
            round += 1
        }
        return out
    }

    static func catalog(_ items: [SoundItem], seed: UInt64 = 1) -> (String, [String: SoundItem]) {
        let pool = selectCatalogPool(items, seed: seed)
        // Measure each sound's loudest moment and level (cached after the first time).
        SoundProfiler.shared.ensure(pool)
        var map: [String: SoundItem] = [:]
        var rows: [[String: Any]] = []
        for (i, it) in pool.enumerated() {
            let id = "s\(i + 1)"
            map[id] = it
            let isAdded = it.id.hasPrefix("my:")
            var row: [String: Any] = [
                "id": id,
                "name": it.name,
                "pack": it.pack,
                "source": isAdded ? "user_added" : "multiply",
                "role": SoundRole.of(it).label,
                "tonality": it.tonality.rawValue,
                "duration": (it.duration * 10).rounded() / 10,
                "tags": Array(SoundTags.of(it)).sorted(),
            ]
            if it.variants.count == 1, let r = it.availableRoots.first {
                let m = it.tonality == .minor ? "minor" : "major"
                row["fixed_key"] = "\(PitchClass.name(r)) \(m)"
            }
            if let b = it.bpm { row["bpm"] = b }
            if it.isOneShot { row["one_shot"] = true }
            if let p = SoundProfiler.shared.cached(it), p.loudness > -90 {
                row["peak_at"] = (p.peak * 100).rounded() / 100
                row["level_db"] = p.loudness.rounded()
            }
            rows.append(row)
        }
        let data = (try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])) ?? Data()
        return (String(data: data, encoding: .utf8) ?? "[]", map)
    }

    static func buildUserPrompt(_ req: ComposeRequest, items: [SoundItem], catalogJSON: String) -> (String, Double, [Int]) {
        let intent = PromptParser.parse(req.prompt)
        let D = req.duration ?? intent.duration
        let bpms = Array(Set(items.compactMap { $0.bpm })).sorted()
        var constraints = "Target duration: \(Int(D)) seconds (use exactly this)."
        if let k = req.forcedKey { constraints += " Key MUST be \(PitchClass.name(k.root)) \(k.mode.rawValue)." }
        if let b = req.forcedBPM { constraints += " BPM MUST be \(b)." }
        if !bpms.isEmpty {
            constraints += " Available loop bpms: \(bpms.map(String.init).joined(separator: ", "))."
        }

        let addedItems = items.filter { $0.id.hasPrefix("my:") }
        let multiplyItems = items.filter { !$0.id.hasPrefix("my:") }
        let addedPacks = Array(Set(addedItems.map(\.pack))).sorted()
        if !addedPacks.isEmpty && !multiplyItems.isEmpty && req.preferAddedLibraries {
            constraints += " MULTI-LIBRARY BLEND (MANDATORY): The user added custom libraries [\(addedPacks.joined(separator: ", "))] (marked \"source\": \"user_added\"). You MUST actively weave at least 2–5 layers from \"source\": \"user_added\" together with \"source\": \"multiply\" layers in this cue, and name the user pack in `reason`."
        } else if !addedPacks.isEmpty && multiplyItems.isEmpty {
            constraints += " USER LIBRARIES ONLY: Compose exclusively from the user's added libraries [\(addedPacks.joined(separator: ", "))]. Pick key and bpm compatible with the available items."
        }

        let user = """
        USER DESCRIPTION (Vietnamese or English):
        \"\"\"\(req.prompt)\"\"\"

        CONSTRAINTS: \(constraints)
        Variation seed: \(req.seed % 10000) (produce a fresh take for a new seed).

        SOUND CATALOG (JSON):
        \(catalogJSON)
        """
        return (user, D, bpms)
    }

    static func buildArrangement(
        from text: String,
        req: ComposeRequest,
        items: [SoundItem],
        map: [String: SoundItem],
        bpms: [Int],
        engineLabel: String,
        usage: TokenUsage?
    ) throws -> Arrangement {
        let cleaned = stripCodeFences(text)
        guard let data = cleaned.data(using: .utf8) else { throw GeminiError.badResponse("không đọc được") }
        let plan: PlanJSON
        do { plan = try JSONDecoder().decode(PlanJSON.self, from: data) }
        catch { throw GeminiError.badResponse("JSON sai cấu trúc") }

        let root = PitchClass.parse(plan.key_root) ?? 9
        let key = req.forcedKey ?? MusicalKey(root: root, mode: plan.key_mode.lowercased().hasPrefix("min") ? .minor : .major)
        let bpm = req.forcedBPM ?? (bpms.min(by: { abs($0 - plan.bpm) < abs($1 - plan.bpm) }) ?? plan.bpm)
        let dur = max(5, min(240, req.duration ?? plan.duration))
        var unknown = 0
        var raw: [StackLane] = plan.layers.compactMap { l in
            guard let it = map[l.sound_id] else { unknown += 1; return nil }
            let len = l.length > 0 && l.length < it.duration - 0.05 ? l.length : nil
            return StackLane(itemID: it.id, offset: l.start, volume: Float(l.volume), length: len,
                             fadeIn: l.fade_in > 0 ? l.fade_in : nil, fadeOut: l.fade_out > 0 ? l.fade_out : nil, note: l.reason)
        }
        let sections = plan.sections
            .filter { $0.end > $0.start }
            .map { ArrangementSection(name: $0.name, start: max(0, $0.start), end: min(dur, $0.end),
                                      energy: max(0, min(1, $0.energy)), description: $0.description) }
        if req.preferAddedLibraries,
           items.contains(where: { $0.id.hasPrefix("my:") }),
           items.contains(where: { !$0.id.hasPrefix("my:") }),
           !raw.contains(where: { $0.itemID.hasPrefix("my:") }) {
            var rng = SeededRNG(seed: req.seed &+ 997)
            let compatAdded = items.filter { it in
                guard it.id.hasPrefix("my:") else { return false }
                if !it.hasKeys || it.tonality == .atonal || it.tonality == .anyKey { return true }
                if it.variants.count > 1 { return true }
                guard let onlyRoot = it.availableRoots.first else { return true }
                let targetRoot: Int = (it.tonality == .major && key.mode == .minor) || (it.tonality == .minor && key.mode == .major)
                    ? key.relative.root : key.root
                return onlyRoot == targetRoot
            }
            let climaxSec = sections.max(by: { $0.energy < $1.energy }) ?? sections.last
            let introSec = sections.first
            var injected = 0
            for cand in compatAdded.shuffled(using: &rng) where injected < 2 {
                let role = SoundRole.of(cand)
                switch role {
                case .hit, .drumHit:
                    let t = climaxSec?.start ?? 0
                    raw.append(StackLane(itemID: cand.id, offset: t, volume: 0.85, length: min(cand.duration, max(2, dur - t)),
                                         fadeIn: nil, fadeOut: 1.2, note: "[\(cand.pack)] Điểm nhấn bổ sung cho đoạn cao trào."))
                    injected += 1
                case .riser:
                    let target = climaxSec?.start ?? (dur * 0.65)
                    if target >= cand.duration {
                        raw.append(StackLane(itemID: cand.id, offset: target - cand.duration, volume: 0.8, length: nil,
                                             fadeIn: min(1.5, cand.duration * 0.3), fadeOut: nil, note: "[\(cand.pack)] Riser đẩy năng lượng vào cao trào."))
                        injected += 1
                    }
                case .transition:
                    let cut = sections.dropFirst().first?.start ?? (dur * 0.5)
                    raw.append(StackLane(itemID: cand.id, offset: max(0, cut - min(1.2, cand.duration * 0.4)), volume: 0.65,
                                         length: min(cand.duration, 6), fadeIn: 0.2, fadeOut: 1.5, note: "[\(cand.pack)] Chuyển đoạn mượt mà."))
                    injected += 1
                case .texture, .pad:
                    let start = introSec?.start ?? 0
                    let end = introSec?.end ?? min(dur, 12)
                    raw.append(StackLane(itemID: cand.id, offset: start, volume: 0.45, length: min(cand.duration, end - start + 2),
                                         fadeIn: 1.2, fadeOut: 2.0, note: "[\(cand.pack)] Lớp nền không gian bổ trợ."))
                    injected += 1
                case .melody, .rhythm, .drumLoop:
                    if cand.bpm == nil || cand.bpm == bpm {
                        let sec = (role == .melody ? sections.min(by: { $0.energy < $1.energy }) : climaxSec) ?? introSec
                        let start = sec?.start ?? 0
                        let segLen = (sec?.end ?? dur) - start
                        raw.append(StackLane(itemID: cand.id, offset: start, volume: 0.65, length: min(cand.duration, segLen),
                                             fadeIn: 0.6, fadeOut: 1.4, note: "[\(cand.pack)] Lớp nhạc/nhịp phối hợp cùng thư viện chính."))
                        injected += 1
                    }
                }
            }
        }
        let lanes = ArrangementFinalizer.finalize(raw, items: items, duration: dur, bpm: bpm)
        guard !lanes.isEmpty else { throw GeminiError.badResponse("không có lớp âm hợp lệ") }
        return Arrangement(title: plan.title, summary: plan.summary, key: key, bpm: bpm, duration: dur,
                           sections: sections, lanes: lanes, engine: engineLabel, prompt: req.prompt,
                           notice: unknown > 0 ? "Đã bỏ \(unknown) lớp có mã âm không hợp lệ" : nil, tokenUsage: usage)
    }

    static var effectiveSystem: String {
        let extra = (RemoteConfigStore.shared.current.composer_system_append ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return extra.isEmpty ? system : (system + "\n\nAdditional Cloud Rules:\n" + extra)
    }

    static func compose(_ req: ComposeRequest, items: [SoundItem], client: GeminiClient) async throws -> Arrangement {
        let (cat, map) = catalog(items, seed: req.seed)
        let (user, _, bpms) = buildUserPrompt(req, items: items, catalogJSON: cat)
        let (text, usage) = try await client.generateJSON(system: effectiveSystem, user: user, schema: schema, temperature: 1.0)
        return try buildArrangement(from: text, req: req, items: items, map: map, bpms: bpms,
                                    engineLabel: "Gemini · \(client.model)", usage: usage)
    }
}

// MARK: - DeepSeek

struct DeepSeekBalance: Codable, Hashable {
    var isAvailable: Bool
    var formatted: String
}

enum DeepSeekError: LocalizedError {
    case noKey
    case insufficientBalance(String)
    case rateLimit(String)
    case http(Int, String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "Chưa có DeepSeek API key"
        case .insufficientBalance:
            return "Tài khoản DeepSeek hết số dư (402) – cần nạp thêm trên platform.deepseek.com"
        case .rateLimit:
            return "DeepSeek quá giới hạn tốc độ (429) – thử lại sau ít giây"
        case .http(let c, let m):
            if c == 401 {
                return m.isEmpty ? "DeepSeek API key không hợp lệ (401)" : m
            }
            if c == 422 { return "Tham số DeepSeek không hợp lệ (422): \(m)" }
            if c >= 500 { return "Máy chủ DeepSeek đang quá tải (\(c)) – thử lại sau" }
            return "Lỗi DeepSeek \(c): \(m)"
        case .badResponse(let m):
            return "Phản hồi DeepSeek không hợp lệ: \(m)"
        }
    }

    static func describe(_ error: Error) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .timedOut: return "quá thời gian chờ – model phản hồi quá chậm"
            case .notConnectedToInternet, .networkConnectionLost: return "mất kết nối mạng"
            default: return u.localizedDescription
            }
        }
        return error.localizedDescription
    }

    /// True if trying another DeepSeek model (e.g. deepseek-chat after deepseek-flash / reasoner error) can help.
    static func isRetryableWithOtherDeepSeekModel(_ error: Error) -> Bool {
        if let u = error as? URLError { return u.code == .timedOut }
        if let g = error as? GeminiError, case .badResponse = g { return true }
        guard let d = error as? DeepSeekError else { return false }
        switch d {
        case .rateLimit, .badResponse: return true
        case .http(let c, _): return c == 404 || c >= 500
        case .noKey, .insufficientBalance: return false
        }
    }
}

struct DeepSeekClient {
    let apiKey: String
    var model: String
    var baseURL: String = ""
    var thinking: Bool = false

    static let defaultBase = "https://api.deepseek.com"
    /// Official platform.deepseek.com models: `deepseek-flash` routes to `DeepSeek-V4.1-Flash` (1M context).
    static let defaultModels = [
        "deepseek-flash",
        "deepseek-v4-pro",
        "deepseek-chat",
        "deepseek-reasoner",
    ]

    /// Normalize a pasted DeepSeek key:
    /// - extracts `sk-...` if pasted inside an env/config assignment,
    /// - restores missing `sk-` when double-clicking `sk-<32-hex>` on macOS only selected the 32 hex digits!
    static func normalizeKey(_ raw: String, baseURL: String = "") -> String {
        let s = Keychain.sanitize(raw)
        guard !s.isEmpty else { return "" }
        if let r = s.range(of: #"sk-or-v1-[A-Za-z0-9_\-]{20,}"#, options: .regularExpression) {
            return String(s[r])
        }
        if let r = s.range(of: #"sk-[A-Za-z0-9_\-]{20,}"#, options: .regularExpression) {
            return String(s[r])
        }
        let isOfficial = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || baseURL.lowercased().contains("api.deepseek.com")
        if isOfficial,
           !s.lowercased().hasPrefix("sk-"),
           s.range(of: #"^[0-9a-fA-F]{32}$"#, options: .regularExpression) != nil {
            return "sk-" + s.lowercased()
        }
        return s
    }

    static func explain401(key: String, serverMessage: String, baseURL: String) -> String {
        if key.contains("*") || key.contains("•") || key.contains("...") || key.contains("…") {
            return "401: Key bạn dán đang bị che dấu sao/rút gọn. Trên platform.deepseek.com/api_keys hãy bấm 'Create new API key' và bấm nút Copy ngay lúc tạo."
        }
        if key.contains(".") && !key.hasPrefix("sk-") {
            return "401: Key có dấu chấm (định dạng Zhipu/Z.ai GLM, không phải DeepSeek). Hãy mở Tuỳ chọn nâng cao điền Base URL hoặc lấy key sk-… tại platform.deepseek.com/api_keys."
        }
        if key.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#, options: .regularExpression) != nil {
            return "401: Key dạng UUID (thường là BytePlus/Volcengine Ark hoặc token phiên web, không phải API key sk-… của platform.deepseek.com/api_keys). Nếu dùng cổng riêng, hãy mở Tuỳ chọn nâng cao điền Base URL."
        }
        if baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && key.count < 28 {
            return "401: Key quá ngắn (\(key.count) ký tự – key DeepSeek chuẩn dài 35 ký tự bắt đầu bằng sk-…). Hãy copy lại trọn vẹn key."
        }
        let detail = serverMessage.isEmpty ? "" : " (\(serverMessage))"
        return "401: DeepSeek từ chối key này – key có thể đã bị xoá/thu hồi trên platform.deepseek.com/api_keys hoặc thuộc cổng proxy khác\(detail)."
    }

    var resolvedBase: String {
        let cleanKey = DeepSeekClient.normalizeKey(apiKey, baseURL: baseURL)
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var b = trimmed.isEmpty
            ? (cleanKey.hasPrefix("sk-or-") ? "https://openrouter.ai/api/v1" : DeepSeekClient.defaultBase)
            : trimmed
        while b.hasSuffix("/") { b.removeLast() }
        for suffix in ["/v1/chat/completions", "/chat/completions", "/models"] where b.lowercased().hasSuffix(suffix) {
            b = String(b.dropLast(suffix.count))
        }
        if !b.lowercased().hasPrefix("http://") && !b.lowercased().hasPrefix("https://") {
            b = "https://" + b
        }
        return b
    }

    private func sendOnce(fullURL: String, cleanKey: String, body: [String: Any]?) async throws -> (Int, [String: Any], String) {
        guard let url = URL(string: fullURL) else {
            throw DeepSeekError.badResponse("URL không hợp lệ: \(fullURL)")
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = body == nil ? 25 : 300
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let rawText = String(data: data, encoding: .utf8) ?? ""
        return (code, json, rawText)
    }

    private func request(_ path: String, body: [String: Any]?) async throws -> [String: Any] {
        var cleanKey = DeepSeekClient.normalizeKey(apiKey, baseURL: baseURL)
        guard !cleanKey.isEmpty else { throw DeepSeekError.noKey }
        let base = resolvedBase
        var (code, json, rawText) = try await sendOnce(fullURL: base + path, cleanKey: cleanKey, body: body)
        // If custom proxy expects /v1 prefix and base didn't include /v1, retry with /v1
        if code == 404 && !base.lowercased().hasSuffix("/v1") {
            let retry = try await sendOnce(fullURL: base + "/v1" + path, cleanKey: cleanKey, body: body)
            code = retry.0; json = retry.1; rawText = retry.2
        }
        // If key lacked `sk-` prefix and got 401 on official DeepSeek, try prepending `sk-` automatically!
        if code == 401 && !cleanKey.lowercased().hasPrefix("sk-") && base.contains("api.deepseek.com") {
            let candidate = "sk-" + cleanKey
            let retry = try await sendOnce(fullURL: base + path, cleanKey: candidate, body: body)
            if retry.0 == 200 || retry.0 == 402 || retry.0 == 429 {
                cleanKey = candidate
                Keychain.set(candidate, "deepseek")
                code = retry.0; json = retry.1; rawText = retry.2
            }
        }
        guard code == 200 else {
            let msg = ((json["error"] as? [String: Any])?["message"] as? String)
                ?? (json["message"] as? String)
                ?? String(rawText.prefix(200))
            if code == 402 || msg.lowercased().contains("insufficient balance") {
                throw DeepSeekError.insufficientBalance(msg)
            }
            if code == 429 { throw DeepSeekError.rateLimit(msg) }
            if code == 401 {
                throw DeepSeekError.http(401, DeepSeekClient.explain401(key: cleanKey, serverMessage: msg, baseURL: baseURL))
            }
            throw DeepSeekError.http(code, msg)
        }
        return json
    }

    static func usage(from json: [String: Any]) -> TokenUsage? {
        guard let u = json["usage"] as? [String: Any] else { return nil }
        let p = u["prompt_tokens"] as? Int ?? 0
        let o = u["completion_tokens"] as? Int ?? 0
        let t = u["total_tokens"] as? Int ?? (p + o)
        return TokenUsage(prompt: p, output: o, total: t)
    }

    /// Rank DeepSeek 4.1 Flash (`deepseek-flash`) first, followed by V4 Pro, V3 Chat, Reasoner.
    static func arrangerModels(_ names: [String], includeOfficialDefaults: Bool = true) -> [String] {
        var pool = Set(names.filter { !$0.isEmpty })
        if includeOfficialDefaults {
            pool.insert("deepseek-flash")
            pool.insert("deepseek-chat")
            pool.insert("deepseek-reasoner")
        }
        func rank(_ id: String) -> (Int, String) {
            let l = id.lowercased()
            if l == "deepseek-flash" || l.contains("4.1-flash") || l.contains("v4.1-flash") { return (100, id) }
            if l.contains("v4") && l.contains("flash") { return (95, id) }
            if l.contains("flash") { return (90, id) }
            if l == "deepseek-v4-pro" || l.contains("v4-pro") || l.contains("4.1") { return (85, id) }
            if l.contains("v4") { return (80, id) }
            if l == "deepseek-chat" || l.hasSuffix("/deepseek-chat") { return (70, id) }
            if l == "deepseek-reasoner" || l.contains("reasoner") || l.contains("-r1") { return (60, id) }
            return (10, id)
        }
        return pool.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            if ra.0 != rb.0 { return ra.0 > rb.0 }
            return ra.1 < rb.1
        }
    }

    static func pickBest(_ names: [String]) -> String {
        let ranked = arrangerModels(names, includeOfficialDefaults: false)
        return ranked.first ?? "deepseek-flash"
    }

    static func contextLimits(for model: String) -> (input: Int, output: Int) {
        let l = model.lowercased()
        if l.contains("flash") || l.contains("v4") {
            return (1_000_000, 384_000)
        }
        if l.contains("reasoner") || l.contains("-r1") {
            return (128_000, 64_000)
        }
        return (128_000, 8_192)
    }

    func listModels() async throws -> [String] {
        let cleanKey = Keychain.sanitize(apiKey)
        let json = try await request("/models", body: nil)
        let rows = (json["data"] as? [[String: Any]]) ?? []
        var names = rows.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
        let isOR = cleanKey.hasPrefix("sk-or-") || resolvedBase.contains("openrouter.ai")
        if isOR {
            names = names.filter { $0.lowercased().contains("deepseek") }
            return names.isEmpty
                ? ["deepseek/deepseek-v4.1-flash", "deepseek/deepseek-chat", "deepseek/deepseek-r1"]
                : DeepSeekClient.arrangerModels(names, includeOfficialDefaults: false)
        }
        let isOfficial = resolvedBase.contains("api.deepseek.com")
        if names.isEmpty { return DeepSeekClient.defaultModels }
        return DeepSeekClient.arrangerModels(names, includeOfficialDefaults: isOfficial)
    }

    func fetchBalance() async throws -> DeepSeekBalance {
        guard resolvedBase.contains("api.deepseek.com") else {
            throw DeepSeekError.http(404, "custom endpoint")
        }
        let json = try await request("/user/balance", body: nil)
        let avail = (json["is_available"] as? Bool) ?? true
        let infos = (json["balance_infos"] as? [[String: Any]]) ?? []
        var parts: [String] = []
        for info in infos {
            let cur = (info["currency"] as? String) ?? "USD"
            let total = (info["total_balance"] as? String) ?? "0.00"
            let val = Double(total) ?? 0
            let sym = cur == "CNY" ? "¥" : cur == "USD" ? "$" : ""
            if val > 0 || infos.count == 1 {
                parts.append("\(sym)\(total) \(cur)")
            }
        }
        if parts.isEmpty, let first = infos.first {
            let cur = (first["currency"] as? String) ?? "USD"
            let total = (first["total_balance"] as? String) ?? "0.00"
            let sym = cur == "CNY" ? "¥" : cur == "USD" ? "$" : ""
            parts.append("\(sym)\(total) \(cur)")
        }
        return DeepSeekBalance(isAvailable: avail, formatted: parts.joined(separator: " + "))
    }

    var isV4OrFlash: Bool {
        let l = model.lowercased()
        return l.contains("flash") || l.contains("v4")
    }

    var isReasonerOnly: Bool {
        let l = model.lowercased()
        return l.contains("reasoner") || l.contains("-r1")
    }

    func ping() async throws -> TokenUsage? {
        var body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": "Reply with: ok"]],
            "max_tokens": isReasonerOnly ? 128 : 32,
        ]
        // DeepSeek V4.1 Flash (`deepseek-flash`) enables thinking by default; disable it on ping for instant response.
        if isV4OrFlash {
            body["thinking"] = ["type": "disabled"]
        }
        let json: [String: Any]
        do {
            json = try await request("/chat/completions", body: body)
        } catch let DeepSeekError.http(code, _) where (code == 400 || code == 422) && body["thinking"] != nil {
            body.removeValue(forKey: "thinking")
            body["max_tokens"] = 256
            json = try await request("/chat/completions", body: body)
        }
        return DeepSeekClient.usage(from: json)
    }

    private func extractContent(from json: [String: Any]) -> String? {
        guard let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else { return nil }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func generateJSON(system: String, user: String, temperature: Double) async throws -> (String, TokenUsage?) {
        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            "response_format": ["type": "json_object"],
            "max_tokens": isV4OrFlash ? 16384 : 8192,
        ]
        if isV4OrFlash {
            body["thinking"] = ["type": thinking ? "enabled" : "disabled"]
            if !thinking {
                body["temperature"] = temperature
            }
        } else if !isReasonerOnly {
            body["temperature"] = temperature
        }

        var json: [String: Any]
        do {
            json = try await request("/chat/completions", body: body)
        } catch let DeepSeekError.http(code, _) where code == 400 || code == 422 {
            // Gracefully strip optional V4 thinking parameter first, then response_format if rejected by a proxy
            if body["thinking"] != nil {
                body.removeValue(forKey: "thinking")
                body.removeValue(forKey: "temperature")
                do {
                    json = try await request("/chat/completions", body: body)
                } catch let DeepSeekError.http(c2, _) where c2 == 400 || c2 == 422 {
                    body.removeValue(forKey: "response_format")
                    json = try await request("/chat/completions", body: body)
                }
            } else {
                body.removeValue(forKey: "response_format")
                json = try await request("/chat/completions", body: body)
            }
        }

        if let content = extractContent(from: json) {
            return (content, DeepSeekClient.usage(from: json))
        }

        // DeepSeek API replaces invalid json_object output with spaces (U+0020); retry once without response_format
        if body["response_format"] != nil {
            body.removeValue(forKey: "response_format")
            json = try await request("/chat/completions", body: body)
            if let content = extractContent(from: json) {
                return (content, DeepSeekClient.usage(from: json))
            }
        }

        let reason = (json["choices"] as? [[String: Any]])?.first?["finish_reason"] ?? "?"
        throw DeepSeekError.badResponse("rỗng (finish_reason: \(reason))")
    }

    static func modelLabel(_ id: String) -> String {
        switch id {
        case "deepseek-flash": return "deepseek-flash (DeepSeek 4.1 Flash · 1M · mới nhất, khuyên dùng)"
        case "deepseek-v4.1-flash": return "deepseek-v4.1-flash (DeepSeek 4.1 Flash · 1M)"
        case "deepseek-v4-pro": return "deepseek-v4-pro (DeepSeek V4 Pro · 1M)"
        case "deepseek-chat": return "deepseek-chat (DeepSeek V3.2 · nhanh)"
        case "deepseek-reasoner": return "deepseek-reasoner (DeepSeek R1 · suy luận)"
        default: return id
        }
    }
}

enum DeepSeekComposer {
    static func compose(_ req: ComposeRequest, items: [SoundItem], client: DeepSeekClient) async throws -> Arrangement {
        let (cat, map) = GeminiComposer.catalog(items, seed: req.seed)
        let (user, _, bpms) = GeminiComposer.buildUserPrompt(req, items: items, catalogJSON: cat)
        let system = GeminiComposer.effectiveSystem + GeminiComposer.jsonFormatInstruction
        let (text, usage) = try await client.generateJSON(system: system, user: user, temperature: 1.0)
        let modeSuffix = (client.isV4OrFlash && client.thinking) ? " (Thinking)" : ""
        return try GeminiComposer.buildArrangement(
            from: text, req: req, items: items, map: map, bpms: bpms,
            engineLabel: "DeepSeek · \(client.model)\(modeSuffix)", usage: usage
        )
    }
}

// MARK: - OpenAI (ChatGPT)

enum OpenAIError: LocalizedError {
    case noKey
    case insufficientQuota(String)
    case rateLimit(String)
    case http(Int, String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "Chưa có ChatGPT (OpenAI) API key"
        case .insufficientQuota:
            return "Tài khoản OpenAI hết hạn mức/tín dụng API (insufficient_quota) – cần nạp credit tại platform.openai.com/settings/organization/billing"
        case .rateLimit:
            return "ChatGPT API quá giới hạn tốc độ (429) – thử lại sau ít giây"
        case .http(let c, let m):
            if c == 401 {
                return m.isEmpty ? "ChatGPT API key không hợp lệ (401)" : "401: \(m)"
            }
            if c == 404 {
                return "Model không khả dụng trên tài khoản OpenAI này (404): \(m)"
            }
            if c >= 500 {
                return "Máy chủ OpenAI đang bận (\(c)) – thử lại sau"
            }
            return "Lỗi OpenAI \(c): \(m)"
        case .badResponse(let m):
            return "Phản hồi ChatGPT không hợp lệ: \(m)"
        }
    }

    static func describe(_ error: Error) -> String {
        if let o = error as? OpenAIError { return o.localizedDescription }
        if let d = error as? DeepSeekError { return d.localizedDescription }
        if let g = error as? GeminiError { return GeminiError.describe(g) }
        if let u = error as? URLError {
            switch u.code {
            case .timedOut: return "Quá thời gian chờ phản hồi từ OpenAI"
            case .notConnectedToInternet, .networkConnectionLost: return "Mất kết nối mạng"
            default: return "Lỗi mạng (\(u.code.rawValue))"
            }
        }
        return error.localizedDescription
    }

    static func isRetryableWithOtherModel(_ error: Error) -> Bool {
        if let u = error as? URLError { return u.code == .timedOut }
        if let g = error as? GeminiError, case .badResponse = g { return true }
        guard let o = error as? OpenAIError else { return false }
        switch o {
        case .rateLimit, .badResponse: return true
        case .http(let c, _): return c == 400 || c == 403 || c == 404 || c >= 500
        case .noKey, .insufficientQuota: return false
        }
    }
}

struct OpenAIClient {
    let apiKey: String
    var model: String
    var baseURL: String = ""

    static let defaultBase = "https://api.openai.com/v1"
    static let defaultModels = [
        "gpt-5-mini",
        "gpt-5",
        "gpt-4.1-mini",
        "gpt-4.1",
        "gpt-4o",
        "gpt-4o-mini",
        "o4-mini",
    ]

    static func normalizeKey(_ raw: String) -> String {
        let s = Keychain.sanitize(raw)
        guard !s.isEmpty else { return "" }
        for pattern in [
            #"sk-proj-[A-Za-z0-9_\-]{20,}"#,
            #"sk-svcacct-[A-Za-z0-9_\-]{20,}"#,
            #"sk-or-v1-[A-Za-z0-9_\-]{20,}"#,
            #"sk-[A-Za-z0-9_\-]{20,}"#,
        ] {
            if let r = s.range(of: pattern, options: .regularExpression) {
                return String(s[r])
            }
        }
        return s
    }

    var resolvedBase: String {
        let cleanKey = OpenAIClient.normalizeKey(apiKey)
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var b = trimmed.isEmpty
            ? (cleanKey.hasPrefix("sk-or-") ? "https://openrouter.ai/api/v1" : OpenAIClient.defaultBase)
            : trimmed
        while b.hasSuffix("/") { b.removeLast() }
        for suffix in ["/chat/completions", "/models"] where b.lowercased().hasSuffix(suffix) {
            b = String(b.dropLast(suffix.count))
        }
        if !b.lowercased().hasPrefix("http://") && !b.lowercased().hasPrefix("https://") {
            b = "https://" + b
        }
        if b.lowercased() == "https://api.openai.com" {
            b += "/v1"
        }
        return b
    }

    var isReasoningFamily: Bool {
        let l = model.lowercased().components(separatedBy: "/").last ?? model.lowercased()
        return l.hasPrefix("o1") || l.hasPrefix("o3") || l.hasPrefix("o4") || l.hasPrefix("gpt-5") || l.hasPrefix("gpt-6")
    }

    static func contextLimits(for model: String) -> (input: Int, output: Int) {
        let l = model.lowercased()
        if l.contains("4.1") { return (1_000_000, 32_768) }
        if l.contains("gpt-5") || l.contains("gpt-6") { return (400_000, 128_000) }
        if l.hasPrefix("o3") || l.hasPrefix("o4") { return (200_000, 100_000) }
        return (128_000, 16_384)
    }

    static func modelLabel(_ id: String) -> String {
        switch id {
        case "gpt-5-mini": return "gpt-5-mini (GPT-5 Mini · nhanh, thông minh, khuyên dùng)"
        case "gpt-5": return "gpt-5 (GPT-5 · flagship mạnh nhất)"
        case "gpt-5-nano": return "gpt-5-nano (GPT-5 Nano · siêu tốc, tiết kiệm)"
        case "gpt-4.1-mini": return "gpt-4.1-mini (GPT-4.1 Mini · 1M · rất nhanh & ổn định)"
        case "gpt-4.1": return "gpt-4.1 (GPT-4.1 · 1M · chuẩn JSON & Vision)"
        case "gpt-4o": return "gpt-4o (GPT-4o · đa phương thức Vision)"
        case "gpt-4o-mini": return "gpt-4o-mini (GPT-4o Mini · nhẹ & tiết kiệm)"
        case "o4-mini": return "o4-mini (Reasoning · suy luận nhanh)"
        default: return id
        }
    }

    static func arrangerModels(_ names: [String], includeDefaults: Bool = false) -> [String] {
        let blocked = [
            "whisper", "tts", "dall-e", "image", "embedding", "moderation", "realtime",
            "audio", "transcribe", "babbage", "davinci", "curie", "ada", "search",
            "computer-use", "codex", "instruct", "preview-2024",
        ]
        var pool = Set(names.filter { raw in
            let l = raw.lowercased()
            guard !l.isEmpty else { return false }
            let short = l.components(separatedBy: "/").last ?? l
            let isChat = short.hasPrefix("gpt-4") || short.hasPrefix("gpt-5") || short.hasPrefix("gpt-6")
                || short.hasPrefix("o3") || short.hasPrefix("o4") || short.hasPrefix("chatgpt-")
            guard isChat else { return false }
            return !blocked.contains { short.contains($0) }
        })
        if includeDefaults {
            for d in defaultModels { pool.insert(d) }
        }

        func score(_ id: String) -> (Int, String) {
            let l = id.lowercased().components(separatedBy: "/").last ?? id.lowercased()
            // Penalize dated snapshot suffixes slightly so clean aliases (`gpt-5-mini`, `gpt-4.1-mini`) appear first
            let hasDate = l.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil ? -2 : 0
            if l == "gpt-6-mini" { return (115 + hasDate, id) }
            if l.hasPrefix("gpt-6") { return (110 + hasDate, id) }
            if l == "gpt-5-mini" || l.hasPrefix("gpt-5.") && l.contains("mini") { return (105 + hasDate, id) }
            if l == "gpt-4.1-mini" { return (100 + hasDate, id) }
            if l == "gpt-5" || (l.hasPrefix("gpt-5") && !l.contains("nano")) { return (96 + hasDate, id) }
            if l == "gpt-4.1" { return (92 + hasDate, id) }
            if l == "gpt-4o" { return (88 + hasDate, id) }
            if l == "gpt-4o-mini" { return (84 + hasDate, id) }
            if l.hasPrefix("o4-mini") { return (80 + hasDate, id) }
            if l.contains("nano") { return (74 + hasDate, id) }
            if l.hasPrefix("o3") { return (70 + hasDate, id) }
            return (50 + hasDate, id)
        }

        return pool.sorted { a, b in
            let sa = score(a), sb = score(b)
            if sa.0 != sb.0 { return sa.0 > sb.0 }
            return sa.1 < sb.1
        }
    }

    static func pickBest(_ names: [String]) -> String {
        let ranked = arrangerModels(names, includeDefaults: false)
        return ranked.first ?? "gpt-4.1-mini"
    }

    private func sendOnce(fullURL: String, cleanKey: String, body: [String: Any]?) async throws -> (Int, [String: Any], String) {
        guard let url = URL(string: fullURL) else {
            throw OpenAIError.badResponse("URL không hợp lệ: \(fullURL)")
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = body == nil ? 25 : 240
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let rawText = String(data: data, encoding: .utf8) ?? ""
        return (code, json, rawText)
    }

    private func request(_ path: String, body: [String: Any]?) async throws -> [String: Any] {
        let cleanKey = OpenAIClient.normalizeKey(apiKey)
        guard !cleanKey.isEmpty else { throw OpenAIError.noKey }
        let base = resolvedBase
        var (code, json, rawText) = try await sendOnce(fullURL: base + path, cleanKey: cleanKey, body: body)
        if code == 404 && !base.lowercased().hasSuffix("/v1") {
            let retry = try await sendOnce(fullURL: base + "/v1" + path, cleanKey: cleanKey, body: body)
            code = retry.0; json = retry.1; rawText = retry.2
        }
        guard code == 200 else {
            let errObj = json["error"] as? [String: Any]
            let msg = (errObj?["message"] as? String)
                ?? (json["message"] as? String)
                ?? String(rawText.prefix(220))
            let errCode = (errObj?["code"] as? String)?.lowercased() ?? ""
            let errType = (errObj?["type"] as? String)?.lowercased() ?? ""
            if errCode == "insufficient_quota" || errType == "insufficient_quota" || msg.lowercased().contains("exceeded your current quota") || msg.lowercased().contains("billing") {
                throw OpenAIError.insufficientQuota(msg)
            }
            if code == 429 {
                throw OpenAIError.rateLimit(msg)
            }
            throw OpenAIError.http(code, msg)
        }
        return json
    }

    static func usage(from json: [String: Any]) -> TokenUsage? {
        guard let u = json["usage"] as? [String: Any] else { return nil }
        let p = u["prompt_tokens"] as? Int ?? 0
        let o = u["completion_tokens"] as? Int ?? 0
        let t = u["total_tokens"] as? Int ?? (p + o)
        return TokenUsage(prompt: p, output: o, total: t)
    }

    func listModels() async throws -> [String] {
        let json = try await request("/models", body: nil)
        let rows = (json["data"] as? [[String: Any]]) ?? []
        let raw = rows.compactMap { $0["id"] as? String }
        let ranked = OpenAIClient.arrangerModels(raw, includeDefaults: false)
        return ranked.isEmpty ? OpenAIClient.defaultModels : ranked
    }

    func ping() async throws -> TokenUsage? {
        var body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": "Reply with: ok"]],
            "max_completion_tokens": isReasoningFamily ? 256 : 32,
        ]
        if isReasoningFamily {
            body["reasoning_effort"] = "low"
        }
        let json: [String: Any]
        do {
            json = try await request("/chat/completions", body: body)
        } catch let OpenAIError.http(code, _) where code == 400 || code == 422 {
            body.removeValue(forKey: "reasoning_effort")
            body.removeValue(forKey: "max_completion_tokens")
            body["max_tokens"] = 64
            json = try await request("/chat/completions", body: body)
        }
        return OpenAIClient.usage(from: json)
    }

    private func extractContent(from json: [String: Any]) -> String? {
        guard let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else { return nil }
        if let str = message["content"] as? String {
            let t = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let parts = message["content"] as? [[String: Any]] {
            let joined = parts.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    func generateJSON(system: String, user: String, temperature: Double) async throws -> (String, TokenUsage?) {
        try await generateChatJSON(system: system, userContent: user, temperature: temperature)
    }

    func generateVisionJSON(system: String, contentParts: [[String: Any]], temperature: Double) async throws -> (String, TokenUsage?) {
        try await generateChatJSON(system: system, userContent: contentParts, temperature: temperature)
    }

    private func generateChatJSON(system: String, userContent: Any, temperature: Double) async throws -> (String, TokenUsage?) {
        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": isReasoningFamily ? "developer" : "system", "content": system],
                ["role": "user", "content": userContent],
            ],
            "response_format": ["type": "json_object"],
            "max_completion_tokens": isReasoningFamily ? 16384 : 8192,
        ]
        if isReasoningFamily {
            body["reasoning_effort"] = "low"
        } else {
            body["temperature"] = temperature
        }

        var json: [String: Any]
        do {
            json = try await request("/chat/completions", body: body)
        } catch let OpenAIError.http(code, _) where code == 400 || code == 422 {
            // Fallback for models/proxies that don't support developer role, reasoning_effort, max_completion_tokens, or json_object
            body["messages"] = [
                ["role": "system", "content": system],
                ["role": "user", "content": userContent],
            ]
            body.removeValue(forKey: "reasoning_effort")
            body.removeValue(forKey: "temperature")
            if let mct = body.removeValue(forKey: "max_completion_tokens") {
                body["max_tokens"] = mct
            }
            do {
                json = try await request("/chat/completions", body: body)
            } catch let OpenAIError.http(c2, _) where c2 == 400 || c2 == 422 {
                body.removeValue(forKey: "response_format")
                json = try await request("/chat/completions", body: body)
            }
        }

        if let content = extractContent(from: json) {
            return (content, OpenAIClient.usage(from: json))
        }
        let reason = (json["choices"] as? [[String: Any]])?.first?["finish_reason"] ?? "?"
        throw OpenAIError.badResponse("rỗng (finish_reason: \(reason))")
    }
}

enum OpenAIComposer {
    static func compose(_ req: ComposeRequest, items: [SoundItem], client: OpenAIClient) async throws -> Arrangement {
        let (cat, map) = GeminiComposer.catalog(items, seed: req.seed)
        let (user, _, bpms) = GeminiComposer.buildUserPrompt(req, items: items, catalogJSON: cat)
        let system = GeminiComposer.effectiveSystem + GeminiComposer.jsonFormatInstruction
        let (text, usage) = try await client.generateJSON(system: system, user: user, temperature: 0.9)
        return try GeminiComposer.buildArrangement(
            from: text, req: req, items: items, map: map, bpms: bpms,
            engineLabel: "ChatGPT · \(client.model)", usage: usage
        )
    }
}

// MARK: - Local Private Secret Store (zero macOS Keychain prompts across ad-hoc rebuilds)

enum Keychain {
    static let service = "com.tainguyen.scorestudio"
    nonisolated(unsafe) private static var memoryCache: [String: String] = [:]
    nonisolated(unsafe) private static var fileLoaded = false

    private static var legacyDefaults: UserDefaults {
        LibraryStore.suspendPersistence ? (UserDefaults(suiteName: "scorestudio.snapshot") ?? .standard) : .standard
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ScoreStudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
        return base.appendingPathComponent(LibraryStore.suspendPersistence ? "secrets-snapshot.json" : "secrets.json")
    }

    private static func loadIfNeeded() {
        guard !fileLoaded else { return }
        fileLoaded = true
        if let d = try? Data(contentsOf: fileURL),
           let m = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
            for (k, v) in m {
                let clean = sanitize(v)
                if !clean.isEmpty { memoryCache[k] = clean }
            }
        }
        // Migrate any base64 backup saved in UserDefaults without touching macOS Keychain (never triggers password prompt)
        var imported = false
        for account in ["gemini", "deepseek", "openai"] where memoryCache[account] == nil {
            if let b64 = legacyDefaults.string(forKey: "secret_v1_\(account)"),
               let d = Data(base64Encoded: b64),
               let str = String(data: d, encoding: .utf8) {
                let clean = sanitize(str)
                if !clean.isEmpty {
                    memoryCache[account] = clean
                    imported = true
                }
            }
        }
        if imported { saveFile() }
    }

    private static func saveFile() {
        guard let d = try? JSONSerialization.data(withJSONObject: memoryCache, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? d.write(to: fileURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// Strip invisible characters, surrounding quotes, whitespace, and accidental "Bearer " prefixes.
    static func sanitize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = String(s.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && scalar.value != 0x200B && scalar.value != 0xFEFF
        })
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"'` "))
        if s.lowercased().hasPrefix("bearer ") {
            s = String(s.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func masked(_ raw: String) -> String {
        let s = sanitize(raw)
        guard !s.isEmpty else { return "" }
        if s.count <= 8 { return String(repeating: "•", count: s.count) }
        let prefixLen = s.lowercased().hasPrefix("sk-") ? min(8, s.count / 3) : min(6, s.count / 3)
        let pre = String(s.prefix(prefixLen))
        let suf = String(s.suffix(4))
        return "\(pre)••••\(suf)"
    }

    static func get(_ account: String) -> String? {
        loadIfNeeded()
        if let v = memoryCache[account], !v.isEmpty { return v }
        return nil
    }

    static func set(_ value: String, _ account: String) {
        loadIfNeeded()
        let clean = sanitize(value)
        if clean.isEmpty {
            memoryCache.removeValue(forKey: account)
            legacyDefaults.removeObject(forKey: "secret_v1_\(account)")
        } else {
            memoryCache[account] = clean
            legacyDefaults.set(Data(clean.utf8).base64EncodedString(), forKey: "secret_v1_\(account)")
        }
        saveFile()
    }
}
