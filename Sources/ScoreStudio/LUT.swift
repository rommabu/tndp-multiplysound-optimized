import Foundation
import SwiftUI
import AppKit
import AVFoundation
import CoreImage

// MARK: - LUT library
//
// LUTs are .cube files (3D) read from one or more folders the person chooses (default ~/Movies/LUTs),
// plus a few looks built into the app so grading works before any file is added. Each LUT gets mood
// tags from its name so the AI can pick one for a scene. Cube data is parsed once and cached for the
// video compositor, which runs off the main thread.

struct LUTItem: Identifiable, Hashable {
    /// File path, or "builtin:<key>" for a look made by the app.
    let id: String
    let name: String
    let url: URL?
    var tags: [String]
    var isBuiltin: Bool { url == nil }
}

/// Parsed cube data, ready for CIColorCubeWithColorSpace.
final class LUTCube: @unchecked Sendable {
    let size: Int
    let data: Data
    init(size: Int, data: Data) { self.size = size; self.data = data }

    /// The filter that applies this cube to an image.
    func filter(_ image: CIImage) -> CIImage {
        guard let f = CIFilter(name: "CIColorCubeWithColorSpace") else { return image }
        f.setValue(image, forKey: kCIInputImageKey)
        f.setValue(size, forKey: "inputCubeDimension")
        f.setValue(data, forKey: "inputCubeData")
        f.setValue(CGColorSpace(name: CGColorSpace.sRGB), forKey: "inputColorSpace")
        return f.outputImage ?? image
    }

    /// The cube mixed with the original by `intensity` (0 = untouched, 1 = full look).
    func apply(_ image: CIImage, intensity: Double) -> CIImage {
        let graded = filter(image)
        guard intensity < 0.999 else { return graded }
        guard intensity > 0.001, let mix = CIFilter(name: "CIDissolveTransition") else { return image }
        mix.setValue(image, forKey: kCIInputImageKey)
        mix.setValue(graded, forKey: kCIInputTargetImageKey)
        mix.setValue(intensity, forKey: kCIInputTimeKey)
        return mix.outputImage ?? graded
    }
}

enum LUTStore {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: LUTCube] = [:]

    /// Cube for a LUT id, parsed on first use. Safe from any thread.
    static func cube(for id: String) -> LUTCube? {
        lock.lock()
        if let c = cache[id] { lock.unlock(); return c }
        lock.unlock()
        let made: LUTCube?
        if id.hasPrefix("builtin:") {
            made = Builtin(rawValue: String(id.dropFirst(8))).map { makeCube($0.transform) }
        } else {
            made = parseCube(URL(fileURLWithPath: id))
        }
        if let m = made {
            lock.lock(); cache[id] = m; lock.unlock()
        }
        return made
    }

    static func invalidate(_ id: String) {
        lock.lock(); cache[id] = nil; lock.unlock()
    }

    /// Reads a 3D .cube (Adobe/Resolve format). 1D LUTs are not supported.
    static func parseCube(_ url: URL) -> LUTCube? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) ?? String(contentsOf: url, encoding: .isoLatin1) else { return nil }
        var size = 0
        var dmin: [Float] = [0, 0, 0], dmax: [Float] = [1, 1, 1]
        var values: [Float] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let head = parts.first else { continue }
            switch head.uppercased() {
            case "LUT_3D_SIZE": size = Int(parts.dropFirst().first ?? "") ?? 0
            case "LUT_1D_SIZE": return nil
            case "DOMAIN_MIN": dmin = parts.dropFirst().compactMap { Float($0) }
            case "DOMAIN_MAX": dmax = parts.dropFirst().compactMap { Float($0) }
            case "TITLE", "LUT_3D_INPUT_RANGE", "LUT_1D_INPUT_RANGE": continue
            default:
                if parts.count >= 3, let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                    values.append(contentsOf: [r, g, b])
                }
            }
        }
        guard size >= 2, size <= 128, values.count == size * size * size * 3, dmin.count == 3, dmax.count == 3 else { return nil }
        var rgba = [Float](repeating: 1, count: size * size * size * 4)
        for i in 0..<(size * size * size) {
            for c in 0..<3 {
                let span = max(0.000001, dmax[c] - dmin[c])
                rgba[i * 4 + c] = min(1, max(0, (values[i * 3 + c] - dmin[c]) / span))
            }
        }
        return LUTCube(size: size, data: rgba.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    // MARK: Built-in looks

    enum Builtin: String, CaseIterable {
        case warm, cool, tealOrange, filmBW, faded, punch, night

        var name: String {
            switch self {
            case .warm: return "Ấm (nắng chiều)"
            case .cool: return "Lạnh (xanh trong)"
            case .tealOrange: return "Teal & Orange điện ảnh"
            case .filmBW: return "Đen trắng film"
            case .faded: return "Phai màu (vintage)"
            case .punch: return "Tương phản mạnh"
            case .night: return "Đêm xanh (moody)"
            }
        }

        var tags: [String] {
            switch self {
            case .warm: return ["warm", "sunset", "bright", "hopeful"]
            case .cool: return ["cool", "cold", "clean", "day"]
            case .tealOrange: return ["cinematic", "teal", "orange", "action", "epic"]
            case .filmBW: return ["bw", "film", "dramatic", "sad"]
            case .faded: return ["vintage", "faded", "memory", "calm"]
            case .punch: return ["contrast", "action", "sport", "vivid"]
            case .night: return ["night", "dark", "moody", "tense", "blue"]
            }
        }

        typealias RGB = (Float, Float, Float)

        var transform: (RGB) -> RGB {
            func luma(_ c: RGB) -> Float { 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2 }
            func s(_ x: Float, _ k: Float) -> Float { // S-curve around 0.5
                let y = x - 0.5
                return 0.5 + y * (1 + k) - 4 * k * y * y * y
            }
            switch self {
            case .warm: return { c in (c.0 * 1.06 + 0.02, c.1 * 1.01, c.2 * 0.88) }
            case .cool: return { c in (c.0 * 0.9, c.1 * 0.99, c.2 * 1.08 + 0.02) }
            case .tealOrange:
                return { c in
                    let l = luma(c)
                    let t = (l - 0.5) * 2 // -1 shadows … +1 highlights
                    let push: RGB = t >= 0 ? (1.0, 0.62, 0.32) : (0.08, 0.42, 0.48)
                    let k = min(0.32, abs(t) * 0.32)
                    return (s(c.0 * (1 - k) + push.0 * k * l * 1.4, 0.15),
                            s(c.1 * (1 - k) + push.1 * k * l * 1.4, 0.15),
                            s(c.2 * (1 - k) + push.2 * k * l * 1.4, 0.15))
                }
            case .filmBW:
                return { c in let l = s(luma(c), 0.3); return (l, l, l * 0.98) }
            case .faded:
                return { c in
                    let l = luma(c)
                    func f(_ x: Float) -> Float { 0.07 + 0.84 * (x * 0.8 + l * 0.2) }
                    return (f(c.0) + 0.015, f(c.1), f(c.2) - 0.01)
                }
            case .punch:
                return { c in
                    let l = luma(c)
                    func sat(_ x: Float) -> Float { l + (x - l) * 1.25 }
                    return (s(sat(c.0), 0.35), s(sat(c.1), 0.35), s(sat(c.2), 0.35))
                }
            case .night:
                return { c in
                    let l = luma(c)
                    func d(_ x: Float) -> Float { pow(max(0, l + (x - l) * 0.7), 1.25) }
                    return (d(c.0) * 0.85, d(c.1) * 0.95, d(c.2) * 1.12 + 0.03)
                }
            }
        }
    }

    static func makeCube(_ f: (Builtin.RGB) -> Builtin.RGB, size: Int = 33) -> LUTCube {
        var rgba = [Float](repeating: 1, count: size * size * size * 4)
        let n = Float(size - 1)
        var i = 0
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let o = f((Float(r) / n, Float(g) / n, Float(b) / n))
                    rgba[i] = min(1, max(0, o.0)); rgba[i + 1] = min(1, max(0, o.1)); rgba[i + 2] = min(1, max(0, o.2))
                    i += 4
                }
            }
        }
        return LUTCube(size: size, data: rgba.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    /// Mood tags guessed from a LUT's file name.
    static func tags(forName name: String) -> [String] {
        let n = name.lowercased()
        let map: [(String, [String])] = [
            ("warm", ["warm"]), ("sun", ["warm", "bright"]), ("gold", ["warm", "bright"]), ("orange", ["orange", "warm"]),
            ("teal", ["teal", "cinematic"]), ("cool", ["cool"]), ("cold", ["cool", "cold"]), ("blue", ["cool", "blue"]),
            ("film", ["film"]), ("kodak", ["film", "warm"]), ("fuji", ["film", "cool"]), ("portra", ["film", "warm"]),
            ("bw", ["bw"]), ("b&w", ["bw"]), ("mono", ["bw"]), ("noir", ["bw", "dark"]),
            ("vintage", ["vintage", "faded"]), ("fade", ["faded"]), ("retro", ["vintage"]),
            ("night", ["night", "dark"]), ("dark", ["dark", "moody"]), ("moody", ["moody"]), ("horror", ["dark", "tense"]),
            ("cine", ["cinematic"]), ("movie", ["cinematic"]), ("epic", ["epic", "cinematic"]), ("action", ["action"]),
            ("vivid", ["vivid"]), ("pop", ["vivid"]), ("contrast", ["contrast"]), ("log", ["log"]), ("rec709", ["log"]),
            ("green", ["green", "nature"]), ("forest", ["nature", "green"]), ("still", ["calm"]), ("soft", ["calm", "soft"]),
            ("wedding", ["warm", "soft"]), ("food", ["warm", "vivid"]),
        ]
        var out: [String] = []
        for (k, t) in map where n.contains(k) { for x in t where !out.contains(x) { out.append(x) } }
        return out
    }
}

@MainActor
final class LUTLibrary: ObservableObject {
    static let shared = LUTLibrary()

    static let defaultFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/LUTs")

    @Published private(set) var folders: [URL]
    @Published private(set) var items: [LUTItem] = []

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: "lutFolders") ?? []
        folders = saved.isEmpty ? [LUTLibrary.defaultFolder] : saved.map { URL(fileURLWithPath: $0) }
        reload()
    }

    private func save() {
        UserDefaults.standard.set(folders.map(\.path), forKey: "lutFolders")
    }

    func reload() {
        var out = LUTStore.Builtin.allCases.map { LUTItem(id: "builtin:\($0.rawValue)", name: $0.name, url: nil, tags: $0.tags) }
        let fm = FileManager.default
        var seen = Set<String>()
        for folder in folders {
            guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for case let u as URL in e where u.pathExtension.lowercased() == "cube" && !seen.contains(u.path) {
                seen.insert(u.path)
                let name = u.deletingPathExtension().lastPathComponent
                out.append(LUTItem(id: u.path, name: name, url: u, tags: LUTStore.tags(forName: name + " " + u.deletingLastPathComponent().lastPathComponent)))
            }
        }
        items = out
    }

    func item(_ id: String?) -> LUTItem? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    func addFolderPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = true
        p.prompt = "Thêm thư mục LUT"
        guard p.runModal() == .OK else { return }
        for u in p.urls where !folders.contains(u) { folders.append(u) }
        save()
        reload()
    }

    func removeFolder(_ u: URL) {
        folders.removeAll { $0 == u }
        save()
        reload()
    }

    /// Copies .cube files into the first folder (created if needed).
    func importFiles(_ urls: [URL]) {
        let cubes = urls.filter { $0.pathExtension.lowercased() == "cube" }
        guard !cubes.isEmpty else { return }
        let dest = folders.first ?? LUTLibrary.defaultFolder
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        for u in cubes {
            let to = dest.appendingPathComponent(u.lastPathComponent)
            if !FileManager.default.fileExists(atPath: to.path) { try? FileManager.default.copyItem(at: u, to: to) }
        }
        if !folders.contains(dest) { folders.insert(dest, at: 0); save() }
        reload()
    }

    func importPanel() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.init(filenameExtension: "cube") ?? .data]
        p.prompt = "Nhập LUT"
        if p.runModal() == .OK { importFiles(p.urls) }
    }

    /// Stand-in picture for previews before any footage is loaded: sky, skin tone, foliage, shadow.
    static let sampleImage: NSImage = {
        let img = NSImage(size: NSSize(width: 240, height: 135))
        img.lockFocus()
        NSGradient(colors: [NSColor(calibratedRed: 0.35, green: 0.6, blue: 0.9, alpha: 1),
                            NSColor(calibratedRed: 0.95, green: 0.75, blue: 0.55, alpha: 1)])?
            .draw(in: NSRect(x: 0, y: 0, width: 240, height: 135), angle: -90)
        NSColor(calibratedRed: 0.86, green: 0.64, blue: 0.5, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 90, y: 30, width: 60, height: 70)).fill()
        NSColor(calibratedRed: 0.2, green: 0.45, blue: 0.2, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 240, height: 28)).fill()
        NSColor(white: 0.08, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(x: 190, y: 0, width: 50, height: 60)).fill()
        img.unlockFocus()
        return img
    }()

    /// A small preview of `image` through a LUT.
    static func preview(_ image: NSImage, lutID: String, intensity: Double = 1) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let cube = LUTStore.cube(for: lutID) else { return nil }
        let out = cube.apply(CIImage(cgImage: cg), intensity: intensity)
        let ctx = CIContext()
        guard let res = ctx.createCGImage(out, from: CIImage(cgImage: cg).extent) else { return nil }
        return NSImage(cgImage: res, size: image.size)
    }
}

// MARK: - Video compositor that places clips (like the layer instructions) and applies each clip's LUT

final class LUTInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = false
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid

    let trackID: CMPersistentTrackID
    /// Top-left-origin transform from the source frame into the output frame (as for layer instructions).
    let transform: CGAffineTransform
    let sourceSize: CGSize
    let renderSize: CGSize
    let lutID: String?
    let intensity: Double

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, transform: CGAffineTransform, sourceSize: CGSize,
         renderSize: CGSize, lutID: String?, intensity: Double) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.requiredSourceTrackIDs = [NSNumber(value: trackID)]
        self.transform = transform
        self.sourceSize = sourceSize
        self.renderSize = renderSize
        self.lutID = lutID
        self.intensity = intensity
    }
}

final class LUTCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "scorestudio.lutcompositor")

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [self] in
            guard let ins = request.videoCompositionInstruction as? LUTInstruction,
                  let src = request.sourceFrame(byTrackID: ins.trackID),
                  let out = request.renderContext.newPixelBuffer() else {
                request.finish(with: NSError(domain: "LUTCompositor", code: 1))
                return
            }
            let srcH = CGFloat(CVPixelBufferGetHeight(src))
            let outW = CGFloat(CVPixelBufferGetWidth(out)), outH = CGFloat(CVPixelBufferGetHeight(out))
            // Core Image is bottom-left; the transform is top-left: flip in, transform, flip out.
            let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: srcH)
            let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: outH)
            var img = CIImage(cvPixelBuffer: src)
                .transformed(by: flipIn.concatenating(ins.transform).concatenating(flipOut))
            if let id = ins.lutID, let cube = LUTStore.cube(for: id) {
                img = cube.apply(img, intensity: ins.intensity)
            }
            let rect = CGRect(x: 0, y: 0, width: outW, height: outH)
            let black = CIImage(color: .black).cropped(to: rect)
            img = img.composited(over: black).cropped(to: rect)
            ciContext.render(img, to: out, bounds: rect, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            request.finish(withComposedVideoFrame: out)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}
