import Foundation
import SwiftUI

// MARK: - Pitch & Key

enum PitchClass {
    static let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    static let longNames = ["C", "C#/Db", "D", "D#/Eb", "E", "F", "F#/Gb", "G", "G#/Ab", "A", "A#/Bb", "B"]
    static let isBlack: [Bool] = [false, true, false, true, false, false, true, false, true, false, true, false]

    static func name(_ pc: Int) -> String { names[((pc % 12) + 12) % 12] }
    static func longName(_ pc: Int) -> String { longNames[((pc % 12) + 12) % 12] }

    static func parse(_ raw: String) -> Int? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard let first = s.first else { return nil }
        let base: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        guard var v = base[Character(first.uppercased())] else { return nil }
        let rest = s.dropFirst()
        if rest.hasPrefix("#") || rest.hasPrefix("♯") { v += 1 }
        else if rest.hasPrefix("b") || rest.hasPrefix("♭") { v -= 1 }
        return (v + 12) % 12
    }
}

enum KeyMode: String, Codable, CaseIterable, Identifiable {
    case major, minor
    var id: String { rawValue }
    var label: String { self == .major ? "Major" : "Minor" }
    var viLabel: String { self == .major ? "Trưởng" : "Thứ" }
}

struct MusicalKey: Codable, Hashable {
    var root: Int
    var mode: KeyMode

    var name: String { "\(PitchClass.name(root)) \(mode.label)" }
    var shortName: String { PitchClass.name(root) + (mode == .minor ? "m" : "") }

    var relative: MusicalKey {
        mode == .major ? MusicalKey(root: (root + 9) % 12, mode: .minor)
                       : MusicalKey(root: (root + 3) % 12, mode: .major)
    }
    var dominant: MusicalKey { MusicalKey(root: (root + 7) % 12, mode: mode) }
    var subdominant: MusicalKey { MusicalKey(root: (root + 5) % 12, mode: mode) }
    var parallel: MusicalKey { MusicalKey(root: root, mode: mode == .major ? .minor : .major) }

    /// Camelot wheel notation (8B = C major, 8A = A minor)
    var camelot: String {
        let majorRoot = mode == .major ? root : (root + 3) % 12
        let n = ((majorRoot * 7) % 12 + 7) % 12 + 1
        return "\(n)\(mode == .major ? "B" : "A")"
    }

    func transposed(_ semis: Int) -> MusicalKey {
        MusicalKey(root: ((root + semis) % 12 + 12) % 12, mode: mode)
    }

    static let `default` = MusicalKey(root: 9, mode: .minor)
}

// MARK: - Sound item

enum Tonality: String, Codable {
    case major, minor, both, unspecified, anyKey, atonal

    var label: String {
        switch self {
        case .major: return "Major"
        case .minor: return "Minor"
        case .both: return "Major/Minor"
        case .unspecified: return "12 tông"
        case .anyKey: return "Mọi tông"
        case .atonal: return "Không tông"
        }
    }

    var color: Color {
        switch self {
        case .major: return Color.yellow
        case .minor: return Color.blue
        case .both: return Color.purple
        case .unspecified: return Color.teal
        case .anyKey, .atonal: return Color.gray
        }
    }

    var isTonal: Bool { self != .anyKey && self != .atonal }
}

struct SoundItem: Identifiable, Hashable {
    let id: String
    let name: String
    let rawName: String
    let pack: String
    let categoryID: String
    let category: String
    let subcategory: String?
    let order: Int
    let categoryOrder: Int
    let tonality: Tonality
    let bpm: Int?
    let isOneShot: Bool
    let variants: [Int: URL]
    let singleURL: URL?
    var duration: Double
    var sampleRate: Double

    var hasKeys: Bool { !variants.isEmpty }
    var isLoop: Bool { bpm != nil && !isOneShot }
    var availableRoots: [Int] { variants.keys.sorted() }
    var anyURL: URL { singleURL ?? variants[variants.keys.sorted().first ?? 0]! }

    var subtitle: String {
        var parts = [category]
        if let s = subcategory, !s.isEmpty { parts.append(s) }
        return parts.joined(separator: " · ")
    }

    var searchBlob: String {
        [name, category, subcategory ?? "", pack, tonality.label, bpm.map { "\($0) bpm" } ?? ""]
            .joined(separator: " ")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    static func == (a: SoundItem, b: SoundItem) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct ResolvedSound {
    let url: URL
    let root: Int?
    let isRelative: Bool
    let isOverride: Bool
}

extension SoundItem {
    /// Pick the right file for the project key.
    func resolve(project: MusicalKey, relativeMatch: Bool, override: Int?) -> ResolvedSound {
        guard hasKeys else { return ResolvedSound(url: anyURL, root: nil, isRelative: false, isOverride: false) }
        if let o = override, let u = variants[o] {
            return ResolvedSound(url: u, root: o, isRelative: false, isOverride: true)
        }
        var root = project.root
        var rel = false
        if relativeMatch {
            if tonality == .major && project.mode == .minor { root = project.relative.root; rel = true }
            if tonality == .minor && project.mode == .major { root = project.relative.root; rel = true }
        }
        if let u = variants[root] { return ResolvedSound(url: u, root: root, isRelative: rel, isOverride: false) }
        let r = availableRoots.first ?? 0
        return ResolvedSound(url: variants[r] ?? anyURL, root: r, isRelative: false, isOverride: false)
    }
}

// MARK: - Category info

struct CategoryInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let pack: String
    let order: Int
    var count: Int

    var icon: String { CategoryStyle.icon(for: name) }
    var color: Color { CategoryStyle.color(for: name) }
}

enum CategoryStyle {
    static func icon(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("whoosh") { return "wind" }
        if n.contains("boom") { return "dot.radiowaves.left.and.right" }
        if n.contains("ambien") { return "leaf.fill" }
        if n.contains("story loop") { return "repeat.circle.fill" }
        if n.contains("progression") { return "pianokeys.inverse" }
        if n.contains("chptrs") { return "sparkles" }
        if n.contains("pad") || n.contains("drone") || n.contains("texture") { return "cloud.fill" }
        if n.contains("riff") || (n.contains("melod") && !n.contains("hit") && !n.contains("riser") && !n.contains("transition")) { return "music.quarternote.3" }
        if n.contains("rhythm") { return "metronome.fill" }
        if n.contains("drum") { return "circle.hexagongrid.fill" }
        if n.contains("hit") { return "burst.fill" }
        if n.contains("riser") || n.contains("swell") { return "arrow.up.forward" }
        if n.contains("transition") { return "arrow.left.arrow.right" }
        if n.contains("click") || n.contains("clock") { return "clock.fill" }
        if n.contains("foley") { return "leaf.fill" }
        return "waveform"
    }

    static func color(for name: String) -> Color {
        let n = name.lowercased()
        if n.contains("whoosh") { return Color.cyan }
        if n.contains("boom") { return Color.orange }
        if n.contains("ambien") { return Color.green }
        if n.contains("story loop") { return Color.teal }
        if n.contains("progression") { return Color.orange }
        if n.contains("chptrs") { return Color.pink }
        if n.contains("pad") || n.contains("drone") || n.contains("texture") { return Color.blue }
        if n.contains("riff") || (n.contains("melod") && !n.contains("hit") && !n.contains("riser") && !n.contains("transition")) { return Color.yellow }
        if n.contains("rhythm") { return Color.green }
        if n.contains("drum") { return Color.red }
        if n.contains("hit") { return Color.pink }
        if n.contains("riser") || n.contains("swell") { return Color.purple }
        if n.contains("transition") { return Color.teal }
        if n.contains("click") || n.contains("clock") { return Color.yellow }
        if n.contains("foley") { return Color.green }
        return .accentColor
    }
}

// MARK: - Stack

struct StackLane: Identifiable, Codable, Hashable {
    var id = UUID()
    var itemID: String
    var offset: Double = 0
    var volume: Float = 0.85
    var muted: Bool = false
    var keyOverride: Int? = nil
    /// Play only this many seconds of the file (nil = whole file)
    var length: Double? = nil
    var fadeIn: Double? = nil
    var fadeOut: Double? = nil
    /// Why the AI put this layer here
    var note: String? = nil
    /// What the app measured behind this layer (anchor, matched tags, rank, alternatives).
    var why: LaneWhy? = nil

    func effectiveLength(fileDuration: Double) -> Double {
        guard let l = length, l > 0 else { return fileDuration }
        return min(l, fileDuration)
    }
}

// MARK: - Reference track

struct ReferenceAnalysis {
    let key: MusicalKey
    let confidence: Double
    let candidates: [(key: MusicalKey, score: Double)]
    let bpm: Double?
    let chroma: [Double]
}

// MARK: - Helpers

func formatTime(_ t: Double) -> String {
    guard t.isFinite, t >= 0 else { return "0:00" }
    let s = Int(t.rounded(.down))
    return String(format: "%d:%02d", s / 60, s % 60)
}

func formatTimePrecise(_ t: Double) -> String {
    guard t.isFinite, t >= 0 else { return "0:00.0" }
    let s = Int(t)
    let tenth = Int((t - Double(s)) * 10)
    return String(format: "%d:%02d.%d", s / 60, s % 60, tenth)
}
