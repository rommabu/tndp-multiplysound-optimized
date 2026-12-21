import Foundation
import AppKit
import AVFoundation

/// Command-line diagnostics: `ScoreStudio --scan <dir>` / `--detect <file>` / `--render <dir> <out.wav>`
enum SelfTest {
    static func runIfRequested() {
        let args = CommandLine.arguments
        if args.contains("--snapshot") { LibraryStore.suspendPersistence = true }
        // `ScoreStudio --claude-test <video> <sfxDir> [model]`: Video AI SFX through the local Claude Code CLI
        if let i = args.firstIndex(of: "--claude-test"), i + 2 < args.count {
            let videoURL = URL(fileURLWithPath: args[i + 1])
            let sfxRoot = URL(fileURLWithPath: args[i + 2])
            let model = (i + 3 < args.count) ? args[i + 3] : "sonnet"
            let sem = DispatchSemaphore(value: 0)
            Task {
                do {
                    guard let exe = ClaudeCodeClient.locate(customPath: ProcessInfo.processInfo.environment["SCORESTUDIO_CLAUDE_PATH"] ?? "") else { throw ClaudeCodeError.notInstalled }
                    let client = ClaudeCodeClient(executable: exe, model: model)
                    print("claude cli: \(exe.path) · \(try await client.version())")
                    let personal = LibraryScanner.scanPersonal(root: sfxRoot)
                    let scanned = LibraryScanner.scan(root: sfxRoot)
                    let items = scanned.contains(where: { $0.pack != sfxRoot.lastPathComponent }) ? scanned : (personal.isEmpty ? scanned : personal)
                    print("library items: \(items.count)")
                    let analysis = try await VideoAnalyzer.analyze(url: videoURL)
                    print("video analyzed: dur=\(String(format: "%.2f", analysis.duration))s shots=\(analysis.shots.count) keyframes=\(analysis.shots.filter { $0.jpegData != nil }.count)")
                    let req = VideoSFXRequest(analysis: analysis, mode: .sfxAndAmbience, density: .balanced, hint: "", forcedKey: nil, preferAddedLibraries: true, seed: 42)
                    let t0 = Date()
                    let arr = try await VideoSFXComposer.composeWithClaude(req, items: items, client: client)
                    print(String(format: "claude composed in %.1fs: ", Date().timeIntervalSince(t0)) + "\(arr.engine) | \(arr.title) | lanes=\(arr.lanes.count) | tokens=\(arr.tokenUsage.map { "\($0.prompt)/\($0.output)" } ?? "?")")
                    print("summary: \(arr.summary)")
                    for l in arr.lanes.prefix(30) {
                        print(String(format: "  %6.2fs  vol %.2f  ", l.offset, l.volume) + (l.note ?? ""))
                    }
                } catch {
                    print("claude-test error: \(ClaudeCodeError.describe(error))")
                    exit(1)
                }
                sem.signal()
            }
            sem.wait()
            exit(0)
        }
        // `ScoreStudio --timeline-test <out.mp4> <video> [video…]`: multi-clip timeline (split, trim,
        // reorder, mixed files) → composition → analysis → export.
        if let i = args.firstIndex(of: "--timeline-test"), i + 2 < args.count {
            let outURL = URL(fileURLWithPath: args[i + 1])
            let inputs = args[(i + 2)...].filter { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
            let sem = DispatchSemaphore(value: 0)
            Task {
                do {
                    var clips: [VideoClip] = []
                    for u in inputs { clips.append(try await VideoTimelineBuilder.makeClip(url: u)) }
                    // Split the first clip in half, trim 20% off the second half's tail, put it first.
                    let c = clips[0]
                    var a = c; a.sourceEnd = c.sourceStart + c.length / 2
                    var b = c; b.id = UUID(); b.sourceStart = a.sourceEnd; b.sourceEnd = c.sourceEnd - c.length * 0.1
                    clips.replaceSubrange(0...0, with: [b, a])
                    for (k, cl) in clips.enumerated() {
                        print(String(format: "  clip %d  %@  %.2f→%.2f (%.2fs)", k, cl.name as NSString, cl.sourceStart, cl.sourceEnd, cl.length))
                    }
                    let expected = clips.totalDuration
                    let built = try await VideoTimelineBuilder.build(clips)
                    let compDur = CMTimeGetSeconds(try await built.asset.load(.duration))
                    print(String(format: "timeline: expected %.2fs, composition %.2fs, render %.0fx%.0f @ %.1ffps", expected, compDur, built.renderSize.width, built.renderSize.height, built.fps))
                    // Remap check: a layer at 1s into clip a must follow it.
                    let probe = clips.startTimes[1] + 1
                    if let loc = clips.sourceLocation(at: probe) {
                        print(String(format: "remap: timeline %.2fs = %@ @ %.2fs", probe, loc.clip.name as NSString, loc.sourceTime))
                    }
                    let analysis = try await VideoAnalyzer.analyze(asset: built.asset, url: inputs[0], videoComposition: built.smallVideoComposition(), displaySize: built.renderSize)
                    print(String(format: "analysis: dur=%.2fs %dx%d shots=%d events=%d filmstrip=%d audio=%@", analysis.duration, analysis.width, analysis.height, analysis.shots.count, analysis.events.count, analysis.filmstrip.count, analysis.hasAudio ? "yes" : "no"))
                    try await VideoExporter.export(videoAsset: built.asset, videoComposition: built.videoComposition, lanes: [], originalVideoVolume: 0.8, muteOriginalVideo: false, to: outURL)
                    let outDur = CMTimeGetSeconds(try await AVURLAsset(url: outURL).load(.duration))
                    print(String(format: "exported %@ (%.2fs)", outURL.path as NSString, outDur))
                    let fcp = FCPXMLExporter.build(projectName: "timeline test", clips: [], bpm: 120, video: FCPXMLExporter.VideoSpine(
                        segments: clips.map { .init(url: $0.url, sourceStart: $0.sourceStart, length: $0.length, sourceDuration: $0.sourceDuration) },
                        width: analysis.width, height: analysis.height, fps: analysis.fps, hasAudio: analysis.hasAudio, volume: 1))
                    let xmlURL = outURL.deletingPathExtension().appendingPathExtension("fcpxml")
                    try fcp.write(to: xmlURL, atomically: true, encoding: .utf8)
                    _ = try XMLDocument(contentsOf: xmlURL, options: [])
                    print("fcpxml ok -> \(xmlURL.path)")
                } catch {
                    print("timeline-test error: \(error)")
                    exit(1)
                }
                sem.signal()
            }
            sem.wait()
            exit(0)
        }
        // `ScoreStudio --explain-test <video> <sfxDir>`: offline Video SFX, then the "why" of every layer.
        if let i = args.firstIndex(of: "--explain-test"), i + 2 < args.count {
            let videoURL = URL(fileURLWithPath: args[i + 1])
            let sfxRoot = URL(fileURLWithPath: args[i + 2])
            let sem = DispatchSemaphore(value: 0)
            Task {
                do {
                    let personal = LibraryScanner.scanPersonal(root: sfxRoot)
                    let scanned = LibraryScanner.scan(root: sfxRoot)
                    let items = scanned.contains(where: { $0.pack != sfxRoot.lastPathComponent }) ? scanned : (personal.isEmpty ? scanned : personal)
                    let analysis = try await VideoAnalyzer.analyze(url: videoURL)
                    let req = VideoSFXRequest(analysis: analysis, mode: .sfxAndAmbience, density: .balanced, hint: "", forcedKey: nil, preferAddedLibraries: true, seed: 7)
                    let arr = VideoSFXComposer.composeOffline(req, items: items)
                    let guarded = SpeechGuard.apply(arr.lanes, analysis: analysis, items: items)
                    let lanes = LaneExplainer.annotate(guarded, analysis: analysis, items: items, key: arr.key, engine: arr.engine, preferUser: true)
                    let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                    print("items=\(items.count) lanes=\(lanes.count) key=\(arr.key.shortName)")
                    print("speech: " + (analysis.speechRanges.isEmpty ? "none" : analysis.speechRanges.map { String(format: "%.1f–%.1f", $0.lowerBound, $0.upperBound) }.joined(separator: ", ")))
                    let rp = VideoSFXComposer.relevantPool(items, req: req)
                    print("relevant pool: \(rp.count) of \(items.count); roles: " + Dictionary(grouping: rp, by: { SoundRole.of($0).viLabel }).map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: " "))
                    // A bed laid in back-to-back segments ("(nối tiếp)") is one sound, not a repeat.
                    let names = lanes.filter { !($0.note ?? "").hasPrefix("(nối tiếp)") }.compactMap { byID[$0.itemID]?.name }
                    print("repeated names: \(names.count - Set(names).count)")
                    for l in lanes {
                        guard let w = l.why else { print("  (no why) \(l.itemID)"); continue }
                        let anchor = w.anchorLabel.map { "\($0) @ \(String(format: "%.2f", w.anchorTime ?? 0)) (\(Int((w.anchorStrength ?? 0) * 100))%)" } ?? (w.isBed ? "bed" : "NO ANCHOR")
                        print(String(format: "  %6.2fs  %-10@ %-34@ rank %d/%d  match=[%@]  anchor=%@  alts=%d  vol=%d%%  speech=%.1fs", w.hitTime, w.role as NSString,
                                     (byID[l.itemID]?.name ?? l.itemID) as NSString, w.rank, w.poolSize,
                                     w.matchedTags.joined(separator: ",") as NSString, anchor as NSString, w.alternatives.count,
                                     Int(l.volume * 100), w.overSpeech))
                    }
                } catch {
                    print("explain-test error: \(error)")
                    exit(1)
                }
                sem.signal()
            }
            sem.wait()
            exit(0)
        }
        // `ScoreStudio --aiedit-test "<command>" <video> [video…]`: AI Edit plan (Claude if installed, else offline).
        if let i = args.firstIndex(of: "--aiedit-test"), i + 2 < args.count {
            let command = args[i + 1]
            let urls = args[(i + 2)...].filter { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
            // Read the LUT list here, on the main thread: the main thread blocks on `sem` below,
            // so a MainActor hop from inside the Task would never run.
            let luts = MainActor.assumeIsolated { LUTLibrary.shared.items }
            let sem = DispatchSemaphore(value: 0)
            Task {
                do {
                    var footage: [Footage] = []
                    for (k, u) in urls.enumerated() {
                        let a = try await VideoAnalyzer.analyze(url: u)
                        footage.append(Footage(id: "F\(k + 1)", url: u, duration: a.duration, analysis: a, status: "ok"))
                        print(String(format: "F%d %@ %.2fs shots=%d", k + 1, u.lastPathComponent as NSString, a.duration, a.shots.count))
                        print("   loudness: " + AIEditPlanner.loudnessCurve(a))
                    }
                    print("luts: \(luts.count)")
                    let off = AIEditPlanner.planOffline(command: command, footage: footage, luts: luts)
                    print("offline: \(off.reply)")
                    for c in off.clips { print(String(format: "   %@ %.2f–%.2f lut=%@ %.0f%%  %@", c.footageID as NSString, c.clip.sourceStart, c.clip.sourceEnd, (c.clip.lutID ?? "-") as NSString, c.clip.lutIntensity * 100, c.reason as NSString)) }
                    if let exe = ClaudeCodeClient.locate(customPath: ProcessInfo.processInfo.environment["SCORESTUDIO_CLAUDE_PATH"] ?? "") {
                        let t0 = Date()
                        let plan = try await AIEditPlanner.planWithClaude(command: command, footage: footage, timeline: [], history: [], luts: luts,
                                                                          client: ClaudeCodeClient(executable: exe, model: "sonnet"))
                        print(String(format: "claude (%.1fs): ", Date().timeIntervalSince(t0)) + plan.reply)
                        for c in plan.clips { print(String(format: "   %@ %.2f–%.2f lut=%@ %.0f%%  %@", c.footageID as NSString, c.clip.sourceStart, c.clip.sourceEnd, (c.clip.lutID ?? "-") as NSString, c.clip.lutIntensity * 100, c.reason as NSString)) }
                    } else {
                        print("claude: not installed, skipped")
                    }
                } catch {
                    print("aiedit-test error: \(error)")
                    exit(1)
                }
                sem.signal()
            }
            sem.wait()
            exit(0)
        }
        // `ScoreStudio --lut-test <video> [file.cube]`: parse cubes, export a 2-clip timeline graded with LUTs,
        // and compare the mean colour of graded vs plain frames.
        if let i = args.firstIndex(of: "--lut-test"), i + 1 < args.count {
            let video = URL(fileURLWithPath: args[i + 1])
            let cubePath = (i + 2 < args.count && args[i + 2].lowercased().hasSuffix(".cube")) ? args[i + 2] : nil
            let sem = DispatchSemaphore(value: 0)
            Task {
                do {
                    for b in LUTStore.Builtin.allCases {
                        let c = LUTStore.cube(for: "builtin:\(b.rawValue)")
                        print("builtin \(b.rawValue): size=\(c?.size ?? 0) bytes=\(c?.data.count ?? 0)")
                    }
                    if let p = cubePath {
                        let c = LUTStore.cube(for: p)
                        print("cube \(URL(fileURLWithPath: p).lastPathComponent): size=\(c?.size ?? 0) \(c == nil ? "PARSE FAILED" : "ok")")
                    }
                    let base = try await VideoTimelineBuilder.makeClip(url: video)
                    var a = base; a.sourceEnd = base.length / 2
                    var b = base; b.id = UUID(); b.sourceStart = a.sourceEnd
                    a.lutID = cubePath ?? "builtin:tealOrange"; a.lutIntensity = 1
                    b.lutID = "builtin:filmBW"; b.lutIntensity = 1
                    func meanColor(_ built: VideoTimelineBuilder.Built, at t: Double) throws -> (Double, Double, Double) {
                        let g = AVAssetImageGenerator(asset: built.asset)
                        g.videoComposition = built.videoComposition
                        g.appliesPreferredTrackTransform = true
                        g.maximumSize = CGSize(width: 160, height: 160)
                        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
                        let cg = try g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil)
                        let rep = NSBitmapImageRep(cgImage: cg)
                        var r = 0.0, gg = 0.0, bb = 0.0, n = 0.0
                        for y in stride(from: 0, to: rep.pixelsHigh, by: 4) {
                            for x in stride(from: 0, to: rep.pixelsWide, by: 4) {
                                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                                r += c.redComponent; gg += c.greenComponent; bb += c.blueComponent; n += 1
                            }
                        }
                        return (r / max(1, n), gg / max(1, n), bb / max(1, n))
                    }
                    let plainA = a.withoutLUT, plainB = b.withoutLUT
                    let graded = try await VideoTimelineBuilder.build([a, b])
                    let plain = try await VideoTimelineBuilder.build([plainA, plainB])
                    for t in [a.length / 2, a.length + b.length / 2] {
                        let g = try meanColor(graded, at: t), p = try meanColor(plain, at: t)
                        print(String(format: "t=%.2fs plain rgb=(%.3f %.3f %.3f) graded rgb=(%.3f %.3f %.3f)", t, p.0, p.1, p.2, g.0, g.1, g.2))
                    }
                    let out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lut-test.mp4")
                    try await VideoExporter.export(videoAsset: graded.asset, videoComposition: graded.videoComposition, lanes: [],
                                                   originalVideoVolume: 1, muteOriginalVideo: false, to: out)
                    let d = CMTimeGetSeconds(try await AVURLAsset(url: out).load(.duration))
                    print(String(format: "exported %@ (%.2fs, source parts %.2fs)", out.path as NSString, d, a.length + b.length))
                } catch {
                    print("lut-test error: \(error)")
                    exit(1)
                }
                sem.signal()
            }
            sem.wait()
            exit(0)
        }
        if let i = args.firstIndex(of: "--video-test"), i + 2 < args.count {
            let videoURL = URL(fileURLWithPath: args[i + 1])
            let sfxRoot = URL(fileURLWithPath: args[i + 2])
            let outVideoURL: URL? = (i + 3 < args.count) ? URL(fileURLWithPath: args[i + 3]) : nil
            let sem = DispatchSemaphore(value: 0)
            Task {
                do {
                    let personal = LibraryScanner.scanPersonal(root: sfxRoot)
                    let scanned = LibraryScanner.scan(root: sfxRoot)
                    let items = scanned.contains(where: { $0.pack != sfxRoot.lastPathComponent }) ? scanned : (personal.isEmpty ? scanned : personal)
                    let analysis = try await VideoAnalyzer.analyze(url: videoURL)
                    print("video analyzed: \(analysis.width)x\(analysis.height) @ \(String(format: "%.1f", analysis.fps))fps dur=\(String(format: "%.2f", analysis.duration))s shots=\(analysis.shots.count) filmstrip=\(analysis.filmstrip.count) hasAudio=\(analysis.hasAudio)")
                    print("overview: \(analysis.overviewSummary)")
                    for ev in analysis.events {
                        print(String(format: "  event %5.2fs  %-12@  %.0f%%  %@", ev.time, ev.kind.rawValue as NSString, ev.strength * 100, ev.detail as NSString))
                    }
                    let req = VideoSFXRequest(analysis: analysis, mode: .sfxAndAmbience, density: .balanced, hint: "Nhấn mạnh chuyển cảnh và logo cuối", forcedKey: nil, preferAddedLibraries: true, seed: 42)
                    let arr = VideoSFXComposer.composeOffline(req, items: items)
                    print("video sfx composed: \(arr.title) | lanes=\(arr.lanes.count)")
                    let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
                    for l in arr.lanes {
                        if let it = byID[l.itemID] {
                            let len = l.effectiveLength(fileDuration: it.duration)
                            print(String(format: "  %5.2f→%5.2f  vol %.2f  %-24@  %@", l.offset, l.offset + len, l.volume, it.name as NSString, (l.note ?? "") as NSString))
                        }
                    }
                    if let outURL = outVideoURL {
                        let mixLanes: [MixLane] = arr.lanes.compactMap { l in
                            guard let it = byID[l.itemID] else { return nil }
                            let r = it.resolve(project: arr.key, relativeMatch: true, override: l.keyOverride)
                            return MixLane(url: r.url, offset: l.offset, volume: l.volume, length: l.length, fadeIn: l.fadeIn ?? 0, fadeOut: l.fadeOut ?? 0)
                        }
                        try await VideoExporter.export(videoURL: videoURL, lanes: mixLanes, originalVideoVolume: 0.7, muteOriginalVideo: false, to: outURL)
                        print("exported video with sfx -> \(outURL.path)")
                    }
                } catch {
                    print("video-test error: \(error)")
                    exit(1)
                }
                sem.signal()
            }
            sem.wait()
            exit(0)
        }
        if let i = args.firstIndex(of: "--personal"), i + 1 < args.count {
            let items = LibraryScanner.scanPersonal(root: URL(fileURLWithPath: args[i + 1]))
            print("personal items: \(items.count)")
            for it in items {
                let keyStr: String
                if it.variants.count == 1, let r = it.availableRoots.first {
                    keyStr = PitchClass.name(r) + (it.tonality == .minor ? "m" : "")
                } else {
                    keyStr = it.tonality.rawValue
                }
                print(String(format: "  %-14@ %-30@ key=%-6@ bpm=%-4@ %5.1fs %@",
                             it.category as NSString, it.name as NSString, keyStr as NSString,
                             (it.bpm.map { "\($0)" } ?? "-") as NSString, it.duration,
                             it.isOneShot ? "1shot" as NSString : "" as NSString))
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--compose-blend"), i + 3 < args.count {
            let mainItems = LibraryScanner.scan(root: URL(fileURLWithPath: args[i + 1]))
            let personalItems = LibraryScanner.scanPersonal(root: URL(fileURLWithPath: args[i + 2]))
            let all = mainItems + personalItems
            let prompt = args[i + 3]
            let req = ComposeRequest(prompt: prompt, duration: 30, forcedKey: nil, forcedBPM: nil, seed: 42, preferAddedLibraries: true)
            let (catJSON, catMap) = GeminiComposer.catalog(all, seed: 42)
            let (uPrompt, _, _) = GeminiComposer.buildUserPrompt(req, items: all, catalogJSON: catJSON)
            let addedInCat = catMap.values.filter { $0.id.hasPrefix("my:") }.count
            print("catalog pool: \(catMap.count) total (\(addedInCat) user_added) | prompt has MULTI-LIBRARY BLEND: \(uPrompt.contains("MULTI-LIBRARY BLEND"))")
            let a = OfflineComposer.compose(req, items: all)
            let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            let addedLanes = a.lanes.filter { byID[$0.itemID]?.id.hasPrefix("my:") == true }
            print("offline blend: \(a.title) | \(a.key.name) \(a.bpm)bpm | lanes=\(a.lanes.count) (user_added=\(addedLanes.count))")
            for l in a.lanes {
                let it = byID[l.itemID]!
                let src = it.id.hasPrefix("my:") ? "[\(it.pack)]" : "[Multiply]"
                let len = l.effectiveLength(fileDuration: it.duration)
                print(String(format: "  %5.1f→%5.1f  %-16@ %-26@ %@", l.offset, l.offset + len, src as NSString, it.name as NSString, (l.note ?? "") as NSString))
            }
            let aOnly = OfflineComposer.compose(ComposeRequest(prompt: prompt, duration: 20, forcedKey: nil, forcedBPM: nil, seed: 7, preferAddedLibraries: false), items: personalItems)
            print("added-only compose: \(aOnly.title) | \(aOnly.key.name) \(aOnly.bpm)bpm | lanes=\(aOnly.lanes.count)")
            exit(0)
        }
        if let i = args.firstIndex(of: "--fcpxml"), i + 2 < args.count {
            let items = LibraryScanner.scan(root: URL(fileURLWithPath: args[i + 1]))
            let key = MusicalKey(root: 9, mode: .minor)
            let picks = items.filter { $0.hasKeys }.prefix(3)
            var clips: [FCPXMLExporter.Clip] = []
            for (n, it) in picks.enumerated() {
                let r = it.resolve(project: key, relativeMatch: true, override: nil)
                clips.append(.init(url: r.url, name: it.name, offset: Double(n) * 2.5, length: min(it.duration, 12), fileDuration: it.duration, volume: 0.7, fadeIn: 1, fadeOut: 2))
            }
            let xml = FCPXMLExporter.build(projectName: "Self test", clips: clips, bpm: 120)
            try? xml.write(toFile: args[i + 2], atomically: true, encoding: .utf8)
            print("fcpxml written: \(clips.count) clips -> \(args[i + 2])")
            exit(0)
        }
        if let i = args.firstIndex(of: "--scan"), i + 1 < args.count {
            let t0 = Date()
            let items = LibraryScanner.scan(root: URL(fileURLWithPath: args[i + 1]))
            print("items: \(items.count) in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
            var byCat: [String: Int] = [:]
            for it in items { byCat[it.pack + " / " + it.category + (it.subcategory.map { " / \($0)" } ?? ""), default: 0] += 1 }
            for (k, v) in byCat.sorted(by: { $0.key < $1.key }) { print("  \(v)\t\(k)") }
            for it in items {
                print(String(format: "%-34@ %-12@ bpm=%-4@ keys=%2d dur=%6.1f %@ | %@",
                             it.name as NSString, it.tonality.label as NSString,
                             (it.bpm.map { "\($0)" } ?? "-") as NSString, it.variants.count, it.duration,
                             it.isOneShot ? "1shot" as NSString : "" as NSString, it.rawName as NSString))
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--detect"), i + 1 < args.count {
            for path in args[(i + 1)...] {
                do {
                    let t0 = Date()
                    let r = try KeyDetector.analyze(url: URL(fileURLWithPath: path))
                    let cands = r.candidates.map { "\($0.key.shortName)=\(String(format: "%.2f", $0.score))" }.joined(separator: " ")
                    print("\((path as NSString).lastPathComponent): \(r.key.name) conf=\(String(format: "%.2f", r.confidence)) bpm=\(r.bpm.map { String(format: "%.1f", $0) } ?? "-") [\(cands)] \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
                } catch {
                    print("\(path): error \(error)")
                }
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--render"), i + 2 < args.count {
            let items = LibraryScanner.scan(root: URL(fileURLWithPath: args[i + 1]))
            let key = MusicalKey(root: 9, mode: .minor)
            let picks = items.filter { $0.hasKeys }.prefix(3)
            let lanes = picks.enumerated().map { idx, it in
                MixLane(url: it.resolve(project: key, relativeMatch: true, override: nil).url, offset: Double(idx) * 2, volume: 0.8)
            }
            do {
                try AudioManager.renderMix(lanes: Array(lanes), to: URL(fileURLWithPath: args[i + 2]))
                print("rendered \(lanes.count) lanes: " + picks.map { $0.name }.joined(separator: ", "))
            } catch { print("render error \(error)") }
            exit(0)
        }
        if let i = args.firstIndex(of: "--bench"), i + 1 < args.count {
            let items = LibraryScanner.scan(root: URL(fileURLWithPath: args[i + 1])).filter { $0.hasKeys }
            var exact = 0, rootOK = 0, sameScale = 0, total = 0
            for it in items {
                for r in [it.availableRoots.first!, it.availableRoots[it.availableRoots.count / 2]] {
                    guard let u = it.variants[r] else { continue }
                    let stem = u.deletingPathExtension().lastPathComponent
                    let isMinorFile = stem.range(of: #"[A-G][#b]?m[\):\-]"#, options: .regularExpression) != nil
                    let mode: KeyMode = isMinorFile || it.tonality == .minor ? .minor : .major
                    let expected = MusicalKey(root: r, mode: mode)
                    guard let res = try? KeyDetector.analyze(url: u) else { continue }
                    total += 1
                    if res.key == expected { exact += 1 }
                    if res.key.root == expected.root { rootOK += 1 }
                    if res.key == expected || res.key == expected.relative { sameScale += 1 }
                }
            }
            print("profile=\(KeyDetector.profileSet) n=\(total) exact=\(exact) root=\(rootOK) sameScale=\(sameScale)")
            exit(0)
        }
        if let i = args.firstIndex(of: "--compose"), i + 2 < args.count {
            let items = LibraryScanner.scan(root: URL(fileURLWithPath: args[i + 1]))
            let prompt = args[i + 2]
            let intent = PromptParser.parse(prompt)
            print("intent: dur=\(intent.duration) mode=\(intent.mode) matched=\(intent.matched) key=\(intent.explicitKey?.name ?? "-") bpm=\(intent.bpm.map(String.init) ?? "-")")
            let a = OfflineComposer.compose(ComposeRequest(prompt: prompt, duration: nil, forcedKey: nil, forcedBPM: nil, seed: 42), items: items)
            print("\(a.title) | \(a.key.name) \(a.bpm)bpm \(a.duration)s")
            print(a.summary)
            let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            for l in a.lanes {
                let it = byID[l.itemID]!
                let len = l.effectiveLength(fileDuration: it.duration)
                print(String(format: "  %5.1f→%5.1f  vol %.2f fi %.1f fo %.1f  %-26@ %@", l.offset, l.offset + len, l.volume,
                             l.fadeIn ?? 0, l.fadeOut ?? 0, it.name as NSString, (l.note ?? "") as NSString))
            }
            if i + 3 < args.count {
                let lanes = a.lanes.compactMap { l -> MixLane? in
                    guard let it = byID[l.itemID] else { return nil }
                    let r = it.resolve(project: a.key, relativeMatch: true, override: l.keyOverride)
                    return MixLane(url: r.url, offset: l.offset, volume: l.volume, length: l.length, fadeIn: l.fadeIn ?? 0, fadeOut: l.fadeOut ?? 0)
                }
                do { try AudioManager.renderMix(lanes: lanes, to: URL(fileURLWithPath: args[i + 3])); print("rendered → \(args[i + 3])") }
                catch { print("render error \(error)") }
            }
            exit(0)
        }
        // `ScoreStudio --profile-test [dir]`: checks the peak/level measurement on synthetic files with a known peak,
        // then prints the profile of every audio file in `dir` (optional).
        if let i = args.firstIndex(of: "--profile-test") {
            var ok = true
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("profile-test", isDirectory: true)
            try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            // (file length, peak time, gain): an impact 20 ms in, a whoosh peaking mid-file, a riser peaking before a 2 s tail.
            let cases: [(String, Double, Double, Float)] = [("hit", 2.0, 0.02, 0.9), ("whoosh", 2.4, 1.1, 0.5), ("riser", 6.0, 4.0, 0.25)]
            for (name, len, peakAt, gain) in cases {
                let url = tmp.appendingPathComponent("\(name).wav")
                let sr = 48000.0
                let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
                let n = AVAudioFrameCount(len * sr)
                let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
                buf.frameLength = n
                for f in 0..<Int(n) {
                    let t = Double(f) / sr
                    // Envelope: rise to the peak, then decay; noise-like carrier.
                    let env = t <= peakAt ? (peakAt > 0 ? pow(t / peakAt, 2) : 1) : exp(-(t - peakAt) * 3)
                    let v = Float(env * sin(2 * .pi * 220 * t + sin(t * 37) * 3)) * gain
                    buf.floatChannelData![0][f] = v; buf.floatChannelData![1][f] = v
                }
                try? FileManager.default.removeItem(at: url)
                do {
                    let file = try AVAudioFile(forWriting: url, settings: fmt.settings)
                    try file.write(from: buf)
                } catch { print("write failed \(error)"); ok = false; continue }
                guard let p = SoundProfiler.measure(url: url) else { print("\(name): measure failed"); ok = false; continue }
                let err = abs(p.peak - peakAt)
                print(String(format: "%@: peak %.3fs (expected %.3fs, err %.0f ms) onset %.3fs level %.1f dB samplePeak %.1f dB",
                             name, p.peak, peakAt, err * 1000, p.onset, p.loudness, p.samplePeakDB))
                if err > 0.03 { ok = false }
            }
            // Placement: a hit whose peak is 0.5 s in must start 0.5 s before the target.
            let hitURL = tmp.appendingPathComponent("whoosh.wav")
            let item = SoundItem(id: "t1", name: "Test Hit", rawName: "Test Hit", pack: "T", categoryID: "T/Hits", category: "Hits", subcategory: nil, order: 1, categoryOrder: 1, tonality: .atonal, bpm: nil, isOneShot: true, variants: [:], singleURL: hitURL, duration: 2.4, sampleRate: 48000)
            if let p = SoundProfiler.shared.profile(item) {
                let al = VideoSFXComposer.alignOffset(for: item, targetTime: 5.0, alignment: "hit_at_start", requestedLength: 2.4, videoDuration: 20)
                print(String(format: "placement: target 5.000s → file starts %.3fs, peak lands %.3fs, gain %+.1f dB",
                             al.offset, al.offset + p.peak, 20 * log10(Double(SoundProfiler.shared.levelGain(item)))))
                if abs(al.offset + p.peak - 5.0) > 0.011 { ok = false }
            } else { ok = false }
            if i + 1 < args.count {
                let dir = URL(fileURLWithPath: args[i + 1])
                let exts: Set<String> = ["wav", "aif", "aiff", "mp3", "m4a", "caf", "flac"]
                let files = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
                    .filter { exts.contains($0.pathExtension.lowercased()) }.prefix(40)
                let t0 = Date()
                for f in files {
                    if let p = SoundProfiler.measure(url: f) {
                        print(String(format: "  %6.2fs peak  %6.1f dB  %@", p.peak, p.loudness, f.lastPathComponent))
                    }
                }
                print(String(format: "measured %d files in %.2fs", files.count, Date().timeIntervalSince(t0)))
            }
            print(ok ? "PROFILE TEST PASS" : "PROFILE TEST FAIL")
            exit(ok ? 0 : 1)
        }
        if args.contains("--quota-test") {
            let sample = """
            {"error":{"code":429,"message":"You exceeded your current quota. Please retry in 23.5s.","status":"RESOURCE_EXHAUSTED","details":[{"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":[{"quotaMetric":"generativelanguage.googleapis.com/generate_content_free_tier_requests","quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier","quotaValue":"250"}]},{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"23s"}]}}
            """
            let json = (try? JSONSerialization.jsonObject(with: Data(sample.utf8))) as? [String: Any] ?? [:]
            let q = QuotaInfo.parse(json, message: "You exceeded your current quota. Please retry in 23.5s.")
            print(q, "→", GeminiError.quota(q).localizedDescription)
            print("next reset:", QuotaMonitor.nextReset)
            print(GeminiClient.arrangerModels(["gemini-2.5-flash", "gemini-3.8-flash", "gemini-3.8-flash-tts", "gemini-4-carbon", "gemini-omni-1.2-flash", "gemini-3.5-flash-lite", "gemini-3-flash-preview", "gemini-flash-latest", "gemini-pro-latest", "gemini-3.5-transcribe"]))
            let dsSample = """
            ```json
            {"title":"Intro DeepSeek","summary":"Thử giải mã JSON DeepSeek","key_root":"D","key_mode":"Minor","bpm":120.0,"duration":30,"sections":[{"name":"Mở màn","start":0,"end":30,"energy":0.8,"description":"Kịch tính"}],"layers":[{"sound_id":"s1","start":0,"length":20,"volume":0.7,"reason":"Lớp nền"}]}
            ```
            """
            let dummy = SoundItem(id: "d1", name: "Pad", rawName: "Pad", pack: "P", categoryID: "P/C", category: "Pads", subcategory: nil, order: 1, categoryOrder: 1, tonality: .minor, bpm: nil, isOneShot: false, variants: [:], singleURL: URL(fileURLWithPath: "/tmp/a.wav"), duration: 30, sampleRate: 44100)
            let arr = try! GeminiComposer.buildArrangement(from: dsSample, req: ComposeRequest(prompt: "test", duration: 30, forcedKey: nil, forcedBPM: nil, seed: 1), items: [dummy], map: ["s1": dummy], bpms: [90, 120], engineLabel: "DeepSeek · deepseek-chat", usage: TokenUsage(prompt: 1000, output: 200, total: 1200))
            print("deepseek decode ok:", arr.title, arr.key.name, arr.bpm, arr.engine, arr.lanes.count)
            print("deepseek rank:", DeepSeekClient.arrangerModels(["deepseek-chat", "deepseek-reasoner", "deepseek-flash", "deepseek-v4-pro"]))
            print("deepseek key fix:", DeepSeekClient.normalizeKey("c9b95b1234567890abcdef123456f1b1"))
            print("openai rank:", OpenAIClient.arrangerModels(["gpt-4o", "whisper-1", "gpt-5-mini", "gpt-4.1-mini", "text-embedding-3-large", "gpt-5", "o4-mini"]))
            print("openai key parse:", OpenAIClient.normalizeKey("OPENAI_API_KEY=\"sk-proj-AbCdEf1234567890_XyZ987654\""))
            print("semver check:", SemVer("1.3.0") > SemVer("1.2.0"), SemVer("v1.2.10") > SemVer("1.2.9"), SemVer("1.2.0") == SemVer("v1.2"))
            let rcSample = """
            {"config_version":3,"extra_sfx_rules":[{"category":"Whooshes","keywords":["hyperwhip"]}],"extra_composer_presets":[{"icon":"sparkles","title":"Preset Mây","prompt":"Nhạc thử"}]}
            """
            let rc = try! JSONDecoder().decode(RemoteConfig.self, from: Data(rcSample.utf8))
            RemoteConfigStore.shared.apply(rc, persist: false)
            print("remote config hot rule:", LibraryScanner.classifyPersonal(name: "Cinematic Hyperwhip 01") ?? "nil", "presets:", rc.extra_composer_presets?.count ?? 0)
            Keychain.set("  \"Bearer sk-test-1234567890abcd\"\n ", "__selftest__")
            let gotKey = Keychain.get("__selftest__") ?? ""
            print("keychain roundtrip:", gotKey == "sk-test-1234567890abcd", Keychain.masked(gotKey))
            Keychain.set("", "__selftest__")
            exit(0)
        }
        if let i = args.firstIndex(of: "--peaks"), i + 1 < args.count {
            let t0 = Date()
            let p = WaveformCache.compute(url: URL(fileURLWithPath: args[i + 1]), buckets: 600)
            print("peaks \(p.count) max=\(p.max() ?? 0) in \(Date().timeIntervalSince(t0))s")
            exit(0)
        }
    }
}
