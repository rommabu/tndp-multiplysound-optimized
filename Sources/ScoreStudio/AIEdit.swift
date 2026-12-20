import Foundation
import SwiftUI
import AppKit
import AVFoundation

// MARK: - AI Edit: footage in, chat commands, the AI cuts the timeline, a person reviews and adjusts.
//
// Footage files are analyzed once (shots, motion, scene tags, on-screen text, loudness curve). A chat
// command goes to Claude (through the user's Claude Code CLI) with that analysis, a few keyframes per
// file and the current timeline; Claude answers with the new timeline as a list of source ranges. The
// result lands on AI Edit's own timeline (separate from the Video AI SFX studio): its own clips, player,
// undo and export, which the person then adjusts by hand.

struct Footage: Identifiable {
    let id: String          // F1, F2… (what the AI refers to)
    let url: URL
    var duration: Double = 0
    var analysis: VideoAnalysis? = nil
    var status: String = "Đang chờ phân tích…"
    var name: String { url.deletingPathExtension().lastPathComponent }
}

struct AIEditMessage: Identifiable {
    enum Role { case user, ai, system }
    let id = UUID()
    let role: Role
    var text: String
    /// Per-clip reasons of the timeline this message applied (empty when it changed nothing).
    var clipNotes: [String] = []
    var applied = false
}

@MainActor
final class AIEditSession: ObservableObject {
    static let shared = AIEditSession()

    @Published private(set) var footage: [Footage] = []
    @Published private(set) var messages: [AIEditMessage] = [
        AIEditMessage(role: .system, text: "Thả footage vào, rồi ra lệnh. Ví dụ: “dựng bản 30 giây, mở bằng cảnh rộng, kết ở cảnh có logo”, “bỏ các đoạn rung và đoạn im lặng”, “cắt theo nhịp nhanh, ưu tiên cảnh nhiều chuyển động”.")
    ]
    @Published var draft = ""
    @Published private(set) var isWorking = false
    @Published private(set) var status = ""
    private var analyzeTask: Task<Void, Never>? = nil
    private var sendTask: Task<Void, Never>? = nil

    var isAnalyzing: Bool { footage.contains { $0.analysis == nil && !$0.status.hasPrefix("Lỗi") } }

    // MARK: Own timeline (not shared with Video AI SFX)

    @Published private(set) var clips: [VideoClip] = []
    @Published var selectedClipID: UUID? = nil
    @Published private(set) var undoStack: [[VideoClip]] = []
    @Published private(set) var isPlaying = false
    @Published private(set) var playhead: Double = 0
    @Published private(set) var isExporting = false
    @Published private(set) var exportProgress: Double = 0
    let player = AVPlayer()
    private var built: VideoTimelineBuilder.Built? = nil
    private var buildTask: Task<Void, Never>? = nil
    private var timeObserver: Any? = nil
    private var endObserver: NSObjectProtocol? = nil

    var duration: Double { clips.totalDuration }

    private init() {
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.playhead = max(0, CMTimeGetSeconds(t))
                self.isPlaying = self.player.rate > 0
            }
        }
    }

    /// Commits a new clip list (undoable) and rebuilds the picture.
    func setClips(_ next: [VideoClip], undoable: Bool = true) {
        guard next != clips else { return }
        if undoable {
            undoStack.append(clips)
            if undoStack.count > 50 { undoStack.removeFirst() }
        }
        clips = next
        if let s = selectedClipID, !clips.contains(where: { $0.id == s }) { selectedClipID = nil }
        rebuild(keeping: min(playhead, max(0, duration - 0.05)))
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        clips = last
        rebuild(keeping: min(playhead, max(0, duration - 0.05)))
    }

    private func rebuild(keeping time: Double) {
        buildTask?.cancel()
        player.pause()
        guard !clips.isEmpty else {
            built = nil
            player.replaceCurrentItem(with: nil)
            playhead = 0
            return
        }
        let snapshot = clips
        buildTask = Task {
            do {
                let b = try await VideoTimelineBuilder.build(snapshot)
                guard !Task.isCancelled else { return }
                built = b
                let item = AVPlayerItem(asset: b.asset)
                item.videoComposition = b.videoComposition
                player.replaceCurrentItem(with: item)
                seek(to: time)
            } catch {
                guard !Task.isCancelled else { return }
                messages.append(AIEditMessage(role: .system, text: "Không dựng được timeline: \(error.localizedDescription)"))
            }
        }
    }

    func togglePlay() {
        if player.rate > 0 { player.pause(); isPlaying = false; return }
        if playhead >= duration - 0.1 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    func seek(to t: Double) {
        let c = max(0, min(t, duration))
        playhead = c
        player.seek(to: CMTime(seconds: c, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func appendFootage(_ f: Footage) {
        guard f.duration > 0 else { return }
        setClips(clips + [VideoClip(url: f.url, sourceStart: 0, sourceEnd: f.duration, sourceDuration: f.duration)])
    }

    func split(at time: Double) {
        guard let i = clips.index(at: time) else { return }
        let c = clips[i]
        let local = time - clips.startTimes[i]
        guard local >= VideoClip.minLength, c.length - local >= VideoClip.minLength else { return }
        var a = c; a.sourceEnd = c.sourceStart + local
        var b = c; b.id = UUID(); b.sourceStart = a.sourceEnd
        var next = clips
        next.replaceSubrange(i...i, with: [a, b])
        setClips(next)
        selectedClipID = b.id
    }

    func delete(_ id: UUID) {
        setClips(clips.filter { $0.id != id })
    }

    func duplicate(_ id: UUID) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        var copy = clips[i]; copy.id = UUID()
        var next = clips
        next.insert(copy, at: i + 1)
        setClips(next)
        selectedClipID = copy.id
    }

    func trim(_ id: UUID, sourceStart: Double, sourceEnd: Double) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        var c = clips[i]
        c.sourceStart = max(0, min(sourceStart, c.sourceDuration - VideoClip.minLength))
        c.sourceEnd = min(c.sourceDuration, max(sourceEnd, c.sourceStart + VideoClip.minLength))
        var next = clips
        next[i] = c
        setClips(next)
    }

    func move(_ id: UUID, to position: Int) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        var next = clips
        let c = next.remove(at: i)
        next.insert(c, at: min(max(0, position), next.count))
        setClips(next)
    }

    func exportVideo() {
        guard !clips.isEmpty, !isExporting else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        panel.nameFieldStringValue = "\(clips[0].name)_AIEdit.mp4"
        guard panel.runModal() == .OK, let out = panel.url else { return }
        let snapshot = clips
        isExporting = true
        exportProgress = 0
        Task {
            do {
                let b = try await VideoTimelineBuilder.build(snapshot)
                try await VideoExporter.export(videoAsset: b.asset, videoComposition: b.videoComposition, lanes: [],
                                               originalVideoVolume: 1, muteOriginalVideo: false, to: out) { p in
                    Task { @MainActor in AIEditSession.shared.exportProgress = p }
                }
                isExporting = false
                NSWorkspace.shared.activateFileViewerSelecting([out])
            } catch {
                isExporting = false
                messages.append(AIEditMessage(role: .system, text: "Xuất video lỗi: \(error.localizedDescription)"))
            }
        }
    }

    // MARK: Footage

    func openFootagePanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .video]
        p.allowsMultipleSelection = true
        p.prompt = "Thêm footage"
        if p.runModal() == .OK { addFootage(p.urls) }
    }

    func addFootage(_ urls: [URL]) {
        let vids = urls.filter { LibraryStore.isVideoFile($0) && !footage.map(\.url).contains($0) }
        guard !vids.isEmpty else { return }
        var n = (footage.compactMap { Int($0.id.dropFirst()) }.max() ?? 0)
        for u in vids {
            n += 1
            footage.append(Footage(id: "F\(n)", url: u))
        }
        analyzePending()
    }

    func removeFootage(_ id: String) {
        guard let f = footage.first(where: { $0.id == id }) else { return }
        footage.removeAll { $0.id == id }
        if clips.contains(where: { $0.url == f.url }) { setClips(clips.filter { $0.url != f.url }) }
    }

    private func analyzePending() {
        guard analyzeTask == nil else { return }
        analyzeTask = Task {
            while let i = footage.firstIndex(where: { $0.analysis == nil && $0.status == "Đang chờ phân tích…" }) {
                let f = footage[i]
                footage[i].status = "Đang phân tích…"
                do {
                    let res = try await Task.detached(priority: .userInitiated) {
                        try await VideoAnalyzer.analyze(url: f.url)
                    }.value
                    if let j = footage.firstIndex(where: { $0.id == f.id }) {
                        footage[j].analysis = res
                        footage[j].duration = res.duration
                        footage[j].status = "\(res.shots.count) cảnh · \(formatTimePrecise(res.duration))"
                    }
                } catch {
                    if let j = footage.firstIndex(where: { $0.id == f.id }) {
                        footage[j].status = "Lỗi: \(error.localizedDescription)"
                    }
                }
            }
            analyzeTask = nil
        }
    }

    // MARK: Chat

    func cancel() {
        sendTask?.cancel()
        sendTask = nil
        isWorking = false
        status = ""
    }

    func send(store: LibraryStore) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isWorking else { return }
        draft = ""
        messages.append(AIEditMessage(role: .user, text: text))
        guard !footage.isEmpty else {
            messages.append(AIEditMessage(role: .ai, text: "Chưa có footage. Bấm “Thêm footage” hoặc thả file video vào cột bên trái."))
            return
        }
        isWorking = true
        sendTask = Task {
            while isAnalyzing {
                status = "Đang chờ phân tích footage xong…"
                try? await Task.sleep(nanoseconds: 250_000_000)
                if Task.isCancelled { return }
            }
            let ready = footage.filter { $0.analysis != nil }
            var plan: AIEditPlan? = nil
            var errorNote: String? = nil

            if store.claudeExecutable == nil { await store.detectClaude() }
            if let exe = store.claudeExecutable {
                status = "Claude đang xem footage và dựng…"
                let model = store.claudeModel.isEmpty ? "sonnet" : store.claudeModel
                let client = ClaudeCodeClient(executable: exe, model: model)
                do {
                    plan = try await AIEditPlanner.planWithClaude(command: text, footage: ready, timeline: clips,
                                                                  history: messages, client: client)
                    QuotaMonitor.shared.record(model: "claude-\(model)", kind: "ai-edit", ok: true, tokens: plan?.usage, error: nil)
                } catch {
                    if Task.isCancelled { return }
                    QuotaMonitor.shared.record(model: "claude-\(model)", kind: "ai-edit", ok: false, tokens: nil, error: error)
                    errorNote = "Claude lỗi (\(ClaudeCodeError.describe(error))), đã dựng bằng luật offline."
                }
            } else {
                errorNote = "Chưa có Claude Code trên máy nên đã dựng bằng luật offline."
            }
            if Task.isCancelled { return }
            if plan == nil {
                plan = AIEditPlanner.planOffline(command: text, footage: ready)
            }
            guard let p = plan else { return }

            var msg = AIEditMessage(role: .ai, text: [p.reply, errorNote].compactMap { $0 }.joined(separator: "\n\n"))
            if !p.clips.isEmpty {
                setClips(p.clips.map(\.clip))
                msg.clipNotes = p.clips.enumerated().map { i, c in
                    "\(i + 1). \(c.footageID) \(formatTimePrecise(c.clip.sourceStart))–\(formatTimePrecise(c.clip.sourceEnd)): \(c.reason)"
                }
                msg.applied = true
            }
            messages.append(msg)
            isWorking = false
            status = ""
        }
    }
}

// MARK: - Planner

struct AIEditPlan {
    struct PlannedClip {
        let footageID: String
        let clip: VideoClip
        let reason: String
    }
    var reply: String
    var clips: [PlannedClip]
    var usage: TokenUsage? = nil
}

enum AIEditPlanner {
    static let systemPrompt = """
    You are the editor inside a macOS video editing app. The user gives commands in chat (usually Vietnamese). \
    You cut their footage into a timeline: an ordered list of ranges taken from the source files. A human reviews \
    your cut and adjusts it by hand afterwards, so explain each choice briefly.

    You receive, per footage file (id F1, F2…): duration, resolution, shots with time ranges, Apple Vision scene tags, \
    motion and brightness (0–100), on-screen text, detected cut/motion/flash/title moments, and an AUDIO LOUDNESS CURVE \
    (one digit 0–9 per half second, 0 = silence). Use the loudness curve to find speech or sound (sustained 3–9), \
    silence (0–1) and impacts (sudden 8–9). Keyframe images of some shots are attached.

    Rules:
    - Every range must lie inside its file: 0 <= start < end <= duration. Minimum clip length 0.4 s.
    - Prefer cutting on shot boundaries or on quiet moments; never cut in the middle of a loud sustained passage \
    (likely a sentence) unless asked.
    - Honour requested total length, pacing, order and content. If none is given, keep the strongest material and \
    a clear beginning, middle and end.
    - If the command does not need the timeline changed (a question), return "clips": null and just answer.
    - When changing only part of the timeline, still return the WHOLE new timeline.
    - Write "reply" and every "reason" in Vietnamese, short and concrete (cite file id and time).

    Return ONLY one JSON object, no markdown:
    {"reply": "…", "clips": [{"footage": "F1", "start": 0.0, "end": 3.2, "reason": "…"}] }
    """

    static func loudnessCurve(_ a: VideoAnalysis) -> String {
        guard a.hasAudio, !a.audioPeaks.isEmpty, a.duration > 0 else { return "(no audio)" }
        let slots = max(1, min(240, Int((a.duration / 0.5).rounded(.up))))
        let peak = max(0.0001, a.audioPeaks.max() ?? 1)
        var out = ""
        for s in 0..<slots {
            let lo = Int(Double(s) / Double(slots) * Double(a.audioPeaks.count))
            let hi = max(lo + 1, Int(Double(s + 1) / Double(slots) * Double(a.audioPeaks.count)))
            let v = a.audioPeaks[lo..<min(hi, a.audioPeaks.count)].max() ?? 0
            out += String(min(9, Int((Double(v / peak) * 9).rounded())))
        }
        return out
    }

    static func report(footage: [Footage], timeline: [VideoClip], history: [AIEditMessage], command: String) -> String {
        var l: [String] = []
        l.append("FOOTAGE:")
        for f in footage {
            guard let a = f.analysis else { continue }
            l.append(String(format: "\n[%@] \"%@\" duration=%.2fs %dx%d %.0ffps audio=%@", f.id, f.name, a.duration, a.width, a.height, a.fps,
                            a.hasAudio ? (a.meanAudioRMS > 0.09 ? "loud" : (a.meanAudioRMS > 0.015 ? "moderate" : "quiet")) : "none"))
            for s in a.shots {
                let tags = s.viTags.isEmpty ? "-" : s.viTags.joined(separator: ", ")
                let ocr = s.ocrText.map { " text=\"\($0)\"" } ?? ""
                l.append(String(format: "  shot %d %.2f–%.2f tags=[%@] motion=%d bright=%d%@", s.index, s.start, s.end, tags,
                                Int(s.motion * 100), Int(s.brightness * 100), ocr))
            }
            let evs = a.events.sorted { $0.strength > $1.strength }.prefix(14).sorted { $0.time < $1.time }
            if !evs.isEmpty {
                l.append("  moments: " + evs.map { String(format: "%.2f %@", $0.time, $0.kind.rawValue) }.joined(separator: "; "))
            }
            l.append("  loudness (0.5s/step): " + loudnessCurve(a))
        }
        let byURL = Dictionary(footage.map { ($0.url, $0.id) }, uniquingKeysWith: { a, _ in a })
        if timeline.isEmpty {
            l.append("\nCURRENT TIMELINE: empty")
        } else {
            l.append("\nCURRENT TIMELINE:")
            for (i, c) in timeline.enumerated() {
                l.append(String(format: "  %d. %@ %.2f–%.2f", i + 1, byURL[c.url] ?? c.name, c.sourceStart, c.sourceEnd))
            }
        }
        let recent = history.filter { $0.role != .system }.suffix(7).dropLast()
        if !recent.isEmpty {
            l.append("\nEARLIER CHAT:")
            for m in recent { l.append("  \(m.role == .user ? "user" : "editor"): \(m.text.prefix(300))") }
        }
        l.append("\nCOMMAND: \"\"\"\(command)\"\"\"")
        return l.joined(separator: "\n")
    }

    static func planWithClaude(command: String, footage: [Footage], timeline: [VideoClip], history: [AIEditMessage],
                               client: ClaudeCodeClient) async throws -> AIEditPlan {
        var content: [[String: Any]] = []
        // Up to 3 keyframes per file, 15 in all.
        var budget = 15
        for f in footage {
            guard let a = f.analysis, budget > 0 else { continue }
            let shots = a.shots.filter { $0.jpegData != nil }
            let pick = shots.count <= 3 ? shots : [shots[0], shots[shots.count / 2], shots[shots.count - 1]]
            for s in pick.prefix(budget) {
                guard let jpeg = s.jpegData else { continue }
                content.append(["type": "text", "text": String(format: "[%@ shot %d at %.2fs]", f.id, s.index, s.keyframeTime)])
                content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]])
                budget -= 1
            }
        }
        content.append(["type": "text", "text": report(footage: footage, timeline: timeline, history: history, command: command)])
        let (text, usage) = try await client.generate(system: systemPrompt, content: content)
        var plan = try decode(text, footage: footage)
        plan.usage = usage
        return plan
    }

    private struct PlanJSON: Decodable {
        struct C: Decodable {
            let footage: String
            let start: Double
            let end: Double
            let reason: String?
        }
        let reply: String?
        let clips: [C]?
    }

    static func decode(_ raw: String, footage: [Footage]) throws -> AIEditPlan {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}") { s = String(s[a...b]) }
        let p = try JSONDecoder().decode(PlanJSON.self, from: Data(s.utf8))
        let byID = Dictionary(footage.map { ($0.id.uppercased(), $0) }, uniquingKeysWith: { a, _ in a })
        var clips: [AIEditPlan.PlannedClip] = []
        var dropped = 0
        for c in p.clips ?? [] {
            guard let f = byID[c.footage.uppercased()], let a = f.analysis else { dropped += 1; continue }
            let st = max(0, min(c.start, a.duration))
            let en = max(0, min(c.end, a.duration))
            guard en - st >= 0.2 else { dropped += 1; continue }
            clips.append(.init(footageID: f.id,
                               clip: VideoClip(url: f.url, sourceStart: st, sourceEnd: en, sourceDuration: a.duration),
                               reason: c.reason ?? ""))
        }
        var reply = p.reply ?? ""
        if dropped > 0 { reply += "\n(Bỏ \(dropped) đoạn AI trả về không hợp lệ.)" }
        return AIEditPlan(reply: reply.isEmpty ? "Đã dựng xong." : reply, clips: clips)
    }

    /// Rule-based cut used when Claude is not available: picks shots, trims them to fit the asked length.
    static func planOffline(command: String, footage: [Footage]) -> AIEditPlan {
        let t = PromptParser.fold(command)
        var target: Double? = nil
        if let r = t.range(of: #"(\d+(?:[.,]\d+)?)\s*(s|giay|sec|second)"#, options: .regularExpression) {
            let num = t[r].replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }
            target = Double(num)
        } else if let r = t.range(of: #"(\d+)\s*phut"#, options: .regularExpression) {
            target = Double(t[r].filter(\.isNumber)).map { $0 * 60 }
        }
        let wantsAction = ["chuyen dong", "hanh dong", "nhanh", "highlight", "manh", "soi dong"].contains { t.contains($0) }
        let dropQuiet = ["im lang", "lang", "khoang trong"].contains { t.contains($0) }

        struct Cand { let f: Footage; let s: VideoShot; let order: Int }
        var cands: [Cand] = []
        var order = 0
        for f in footage {
            guard let a = f.analysis else { continue }
            for s in a.shots where s.end - s.start >= 0.5 {
                if dropQuiet && !a.hasAudio { continue }
                if dropQuiet && a.hasAudio {
                    let curve = Array(loudnessCurve(a))
                    let lo = Int(s.start / 0.5), hi = min(curve.count, max(lo + 1, Int(s.end / 0.5)))
                    let vals = lo < hi ? curve[lo..<hi].compactMap { Int(String($0)) } : []
                    if !vals.isEmpty && vals.max()! <= 1 { continue }
                }
                cands.append(Cand(f: f, s: s, order: order)); order += 1
            }
        }
        let total = cands.reduce(0) { $0 + ($1.s.end - $1.s.start) }
        let goal = min(total, target ?? min(total, 30))
        var picked = wantsAction ? cands.sorted { $0.s.motion > $1.s.motion } : cands
        let perShot = max(0.8, goal / Double(max(1, picked.count)))
        var acc = 0.0
        var chosen: [(Cand, Double, Double)] = []
        for c in picked {
            guard acc < goal - 0.2 else { break }
            let len = min(c.s.end - c.s.start, max(perShot, 1.2), goal - acc)
            guard len >= 0.4 else { continue }
            // Keep the middle of the shot: the start and end of a take are the weakest frames.
            let mid = (c.s.start + c.s.end) / 2
            let st = max(c.s.start, mid - len / 2)
            chosen.append((c, st, st + len))
            acc += len
        }
        // Shots are chosen by strength but always played in story order.
        chosen.sort { $0.0.order < $1.0.order }
        let clips = chosen.map { c, st, en in
            AIEditPlan.PlannedClip(footageID: c.f.id,
                                   clip: VideoClip(url: c.f.url, sourceStart: st, sourceEnd: en, sourceDuration: c.f.duration),
                                   reason: wantsAction ? "Cảnh chuyển động \(Int(c.s.motion * 100))%" : "Cảnh \(c.s.index) theo thứ tự quay")
        }
        let reply = "Dựng bằng luật offline: \(clips.count) đoạn, tổng \(formatTimePrecise(acc))"
            + (wantsAction ? ", chọn cảnh nhiều chuyển động, giữ thứ tự quay." : ", giữ thứ tự quay.")
            + (dropQuiet ? " Đã bỏ các cảnh im lặng." : "")
        return AIEditPlan(reply: reply, clips: clips)
    }
}
