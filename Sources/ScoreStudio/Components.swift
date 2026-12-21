import SwiftUI
import AppKit

// MARK: - Theme

enum Theme {
    // Native macOS look: follow the user's system accent colour and light/dark appearance.
    static let accent = Color.accentColor
    static let accent2 = Color(nsColor: .tertiaryLabelColor)
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let panelStroke = Color(nsColor: .separatorColor)
}

// MARK: - Waveform

struct WaveformView: View {
    let peaks: [Float]
    var progress: Double? = nil
    var color: Color = Theme.accent
    var baseOpacity: Double = 0.35
    var barWidth: CGFloat = 2
    var gap: CGFloat = 1
    var normalize = true

    var body: some View {
        Canvas { ctx, size in
            guard !peaks.isEmpty, size.width > 2 else {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height / 2))
                p.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                ctx.stroke(p, with: .color(color.opacity(0.25)), lineWidth: 1)
                return
            }
            let step = barWidth + gap
            let count = max(1, Int(size.width / step))
            let maxPeak = normalize ? max(0.0001, peaks.max() ?? 1) : 1
            let mid = size.height / 2
            let progX = progress.map { CGFloat($0) * size.width }
            for i in 0..<count {
                let a = Int(Double(i) / Double(count) * Double(peaks.count))
                let b = max(a + 1, Int(Double(i + 1) / Double(count) * Double(peaks.count)))
                var m: Float = 0
                for j in a..<min(b, peaks.count) { m = max(m, peaks[j]) }
                let h = max(1, CGFloat(m / maxPeak) * size.height * 0.95)
                let x = CGFloat(i) * step
                let rect = CGRect(x: x, y: mid - h / 2, width: barWidth, height: h)
                let played = progX.map { x <= $0 } ?? false
                ctx.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                         with: .color(played ? color : color.opacity(baseOpacity)))
            }
            if let px = progX, progress ?? 0 > 0 {
                var line = Path()
                line.move(to: CGPoint(x: px, y: 0))
                line.addLine(to: CGPoint(x: px, y: size.height))
                ctx.stroke(line, with: .color(.white.opacity(0.9)), lineWidth: 1.2)
            }
        }
    }
}

struct AsyncWaveform: View {
    let url: URL
    var progress: Double? = nil
    var color: Color = Theme.accent
    var baseOpacity: Double = 0.35
    var barWidth: CGFloat = 2
    var gap: CGFloat = 1
    @State private var peaks: [Float]

    init(url: URL, progress: Double? = nil, color: Color = Theme.accent, baseOpacity: Double = 0.35,
         barWidth: CGFloat = 2, gap: CGFloat = 1) {
        self.url = url
        self.progress = progress
        self.color = color
        self.baseOpacity = baseOpacity
        self.barWidth = barWidth
        self.gap = gap
        _peaks = State(initialValue: WaveformCache.shared.cached(url) ?? [])
    }

    var body: some View {
        WaveformView(peaks: peaks, progress: progress, color: color, baseOpacity: baseOpacity, barWidth: barWidth, gap: gap)
            .task(id: url) {
                if let c = WaveformCache.shared.cached(url) { peaks = c; return }
                peaks = []
                let p = await WaveformCache.shared.peaks(for: url)
                if !Task.isCancelled { peaks = p }
            }
    }
}

/// Waveform whose progress follows the preview clock only when `url` is the one playing.
struct LivePreviewWaveform: View {
    let url: URL
    var color: Color = Theme.accent
    var barWidth: CGFloat = 2
    var gap: CGFloat = 1
    var interactive = false
    var onSeek: ((Double) -> Void)? = nil
    @EnvironmentObject var audio: AudioManager

    var body: some View {
        let active = audio.previewURL == url && audio.isPreviewPlaying
        GeometryReader { geo in
            Group {
                if active {
                    ClockedPreviewWaveform(url: url, duration: audio.previewDuration, color: color, barWidth: barWidth, gap: gap)
                } else {
                    AsyncWaveform(url: url, progress: nil, color: color, barWidth: barWidth, gap: gap)
                }
            }
            .contentShape(Rectangle())
            .gesture(interactive ? DragGesture(minimumDistance: 0).onEnded { v in
                onSeek?(max(0, min(1, v.location.x / geo.size.width)))
            } : nil)
        }
    }
}

private struct ClockedPreviewWaveform: View {
    let url: URL
    let duration: Double
    let color: Color
    let barWidth: CGFloat
    let gap: CGFloat
    @EnvironmentObject var clock: PlaybackClock
    var body: some View {
        AsyncWaveform(url: url, progress: duration > 0 ? clock.previewTime / duration : nil,
                      color: color, barWidth: barWidth, gap: gap)
    }
}

// MARK: - Badges

struct Pill: View {
    let text: String
    var color: Color = .secondary
    var filled = false
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 3) {
            if let s = systemImage { Image(systemName: s).font(.system(size: 9, weight: .bold)) }
            Text(text).font(.system(size: 10.5, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .foregroundStyle(filled ? Color.white : color)
        .background(
            Capsule().fill(filled ? color : color.opacity(0.14))
        )
        .overlay(Capsule().strokeBorder(color.opacity(filled ? 0 : 0.25), lineWidth: 0.5))
        .fixedSize()
    }
}

struct KeyBadge: View {
    let item: SoundItem
    let resolved: ResolvedSound
    let projectMode: KeyMode

    var body: some View {
        if let r = resolved.root {
            let modeSuffix: String = {
                switch item.tonality {
                case .minor: return "m"
                case .major: return ""
                default: return projectMode == .minor && !resolved.isRelative ? "m" : ""
                }
            }()
            Pill(text: PitchClass.name(r) + modeSuffix + (resolved.isRelative ? " ⇄" : "") + (resolved.isOverride ? " •" : ""),
                 color: resolved.isOverride ? .orange : Theme.accent, filled: true)
                .help(resolved.isRelative ? "Dùng tông tương đối (cùng bộ nốt với tông dự án)" :
                        resolved.isOverride ? "Bạn đang chọn tông thủ công" : "Khớp tông dự án")
        } else {
            Pill(text: "Tự do", color: .gray, systemImage: "infinity")
                .help("Âm không có cao độ cố định – dùng với mọi tông")
        }
    }
}

// MARK: - Circle of fifths

struct AnnularSector: Shape {
    var start: Angle
    var end: Angle
    var innerRatio: CGFloat
    var outerRatio: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var p = Path()
        p.addArc(center: c, radius: r * outerRatio, startAngle: start, endAngle: end, clockwise: false)
        p.addArc(center: c, radius: r * innerRatio, startAngle: end, endAngle: start, clockwise: true)
        p.closeSubpath()
        return p
    }
}

struct CircleOfFifthsView: View {
    @Binding var key: MusicalKey
    var size: CGFloat = 300
    static let fifths = [0, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10, 5]

    private func isNeighbor(_ k: MusicalKey) -> Bool {
        k == key.relative || k == key.dominant || k == key.subdominant ||
        k == key.relative.dominant || k == key.relative.subdominant
    }

    var body: some View {
        ZStack {
            ForEach(0..<12, id: \.self) { i in
                let majorRoot = Self.fifths[i]
                let start = Angle.degrees(Double(i) * 30 - 105)
                let end = Angle.degrees(Double(i) * 30 - 75)
                let maj = MusicalKey(root: majorRoot, mode: .major)
                let min = maj.relative
                sector(maj, start: start, end: end, inner: 0.64, outer: 1.0)
                sector(min, start: start, end: end, inner: 0.34, outer: 0.63)
                label(maj.shortName, index: i, radius: 0.82, selected: key == maj, size: 15)
                label(min.shortName, index: i, radius: 0.485, selected: key == min, size: 12)
            }
            VStack(spacing: 2) {
                Text(key.shortName).font(.system(size: 24, weight: .bold, design: .rounded))
                Text(key.camelot).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private func sector(_ k: MusicalKey, start: Angle, end: Angle, inner: CGFloat, outer: CGFloat) -> some View {
        let shape = AnnularSector(start: start, end: end, innerRatio: inner, outerRatio: outer)
        let selected = key == k
        let neighbor = isNeighbor(k)
        shape
            .fill(selected ? Theme.accent : neighbor ? Theme.accent.opacity(0.32) :
                    (k.mode == .major ? Color.primary.opacity(0.07) : Color.primary.opacity(0.035)))
            .overlay(shape.stroke(Color.black.opacity(0.5), lineWidth: 1))
            .contentShape(shape)
            .onTapGesture { withAnimation(.snappy(duration: 0.2)) { key = k } }
            .help("\(k.name) · \(k.camelot)")
    }

    private func label(_ text: String, index: Int, radius: CGFloat, selected: Bool, size: CGFloat) -> some View {
        let a = (Double(index) * 30 - 90) * .pi / 180
        let r = self.size / 2 * radius
        return Text(text)
            .font(.system(size: size, weight: selected ? .heavy : .semibold, design: .rounded))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .offset(x: CGFloat(cos(a)) * r, y: CGFloat(sin(a)) * r)
            .allowsHitTesting(false)
    }
}

// MARK: - Piano

struct PianoKeyboard: View {
    /// pitch classes that are clickable
    var available: Set<Int>
    var highlighted: Int?
    var outlined: Int?
    var secondary: Set<Int> = []
    var onTap: (Int) -> Void

    private let whites = [0, 2, 4, 5, 7, 9, 11]
    private let blacks: [(pc: Int, afterWhite: Int)] = [(1, 0), (3, 1), (6, 3), (8, 4), (10, 5)]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width / 7
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                ForEach(Array(whites.enumerated()), id: \.offset) { i, pc in
                    keyView(pc: pc, black: false)
                        .frame(width: w - 2, height: h)
                        .offset(x: CGFloat(i) * w + 1)
                }
                ForEach(blacks, id: \.pc) { b in
                    keyView(pc: b.pc, black: true)
                        .frame(width: w * 0.62, height: h * 0.6)
                        .offset(x: CGFloat(b.afterWhite + 1) * w - w * 0.31)
                }
            }
        }
    }

    @ViewBuilder
    private func keyView(pc: Int, black: Bool) -> some View {
        let enabled = available.contains(pc)
        let isHi = highlighted == pc
        let isOut = outlined == pc
        let isSec = secondary.contains(pc)
        let base: Color = black ? Color(white: 0.12) : Color(white: 0.88)
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isHi ? Theme.accent : isSec ? Theme.accent.opacity(0.45) : base.opacity(enabled ? 1 : 0.35))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isOut ? Color.orange : Color.black.opacity(0.6), lineWidth: isOut ? 2.5 : 0.8)
            )
            .overlay(alignment: .bottom) {
                Text(PitchClass.name(pc))
                    .font(.system(size: black ? 8.5 : 10, weight: .bold, design: .rounded))
                    .foregroundStyle(isHi ? .white : black ? .white.opacity(0.85) : .black.opacity(0.7))
                    .padding(.bottom, 4)
            }
            .contentShape(Rectangle())
            .onTapGesture { if enabled { onTap(pc) } }
            .help(PitchClass.longName(pc))
    }
}

// MARK: - Misc

struct SectionHeader: View {
    let title: String
    var systemImage: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let s = systemImage { Image(systemName: s) }
            Text(title.uppercased())
        }
        .font(.system(size: 10.5, weight: .bold))
        .foregroundStyle(.secondary)
        .tracking(0.6)
    }
}

struct PanelBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.panelStroke))
    }
}

extension View {
    func panel() -> some View { modifier(PanelBackground()) }
}

// MARK: - Dragging a sound file out to other apps (CapCut, Final Cut, Premiere, Resolve, Finder)
//
// SwiftUI's `.onDrag` with `NSItemProvider(contentsOf:)` hands the file over as a
// file *promise*. Finder and Premiere accept promises, but CapCut and Final Cut only
// take a plain file URL, so the drop did nothing there. This AppKit drag source puts
// the real file URL on the pasteboard (public.file-url, plus the legacy filenames
// type AppKit derives from it), and offers copy only, so a drop on Finder never
// moves the file out of the library.

extension View {
    /// Lets the user drag `url` out of the app as a real file.
    func fileDragSource(_ url: URL) -> some View {
        background(FileDragSourceRepresentable(url: url))
    }
}

private struct FileDragSourceRepresentable: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> FileDragSourceView {
        let v = FileDragSourceView()
        v.url = url
        return v
    }
    func updateNSView(_ nsView: FileDragSourceView, context: Context) {
        nsView.url = url
    }
}

final class FileDragSourceView: NSView, NSDraggingSource {
    var url: URL?

    // One app-wide mouse monitor serves every drag source on screen. SwiftUI draws the
    // row's content above this view, so the view itself never gets mouse events.
    private static var sources = NSHashTable<FileDragSourceView>.weakObjects()
    private static var monitor: Any?
    private static weak var pressed: FileDragSourceView?
    private static var downEvent: NSEvent?
    private static var dragging = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { Self.register(self) } else { Self.sources.remove(self) }
    }

    private static func register(_ v: FileDragSourceView) {
        sources.add(v)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
            handle(event)
        }
    }

    private func contains(_ event: NSEvent) -> Bool {
        guard let w = window, event.window === w, !isHiddenOrHasHiddenAncestor else { return false }
        let p = convert(event.locationInWindow, from: nil)
        return bounds.contains(p) && visibleRect.contains(p)
    }

    private static func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            dragging = false
            pressed = sources.allObjects.first { $0.url != nil && $0.contains(event) }
            downEvent = pressed == nil ? nil : event
            return event
        case .leftMouseDragged:
            guard !dragging, let v = pressed, let down = downEvent else { return event }
            let dx = event.locationInWindow.x - down.locationInWindow.x
            let dy = event.locationInWindow.y - down.locationInWindow.y
            guard dx * dx + dy * dy >= 16 else { return event }
            dragging = true
            v.startDrag(with: down)
            return nil
        case .leftMouseUp:
            pressed = nil
            downEvent = nil
            dragging = false
            return event
        default:
            return event
        }
    }

    private func startDrag(with event: NSEvent) {
        guard let url else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 48, height: 48)
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), contents: icon)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : [.copy, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        Self.pressed = nil
        Self.downEvent = nil
        Self.dragging = false
    }
}

// MARK: - Rock-solid AppKit text field (always accepts typing, click focus, and ⌘V in sheets/scrollviews)

final class PasteableNSTextField: NSTextField {
    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
                switch chars {
                case "v":
                    if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) { return true }
                case "c":
                    if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
                case "x":
                    if NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self) { return true }
                case "a":
                    if NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: self) { return true }
                case "z":
                    if NSApp.sendAction(Selector(("undo:")), to: nil, from: self) { return true }
                default:
                    break
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct AppKitKeyField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var onSubmit: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> PasteableNSTextField {
        let tf = PasteableNSTextField(frame: .zero)
        tf.placeholderString = placeholder
        tf.isEditable = true
        tf.isSelectable = true
        tf.isBezeled = true
        tf.bezelStyle = .roundedBezel
        tf.usesSingleLineMode = true
        tf.lineBreakMode = .byTruncatingMiddle
        tf.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tf.delegate = context.coordinator
        tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return tf
    }

    func updateNSView(_ nsView: PasteableNSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.placeholderString != placeholder {
            nsView.placeholderString = placeholder
        }
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AppKitKeyField
        init(_ parent: AppKitKeyField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            parent.text = tf.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit?()
                return true
            }
            return false
        }
    }
}

/// Native AppKit modal prompt fallback – works even if any window/sheet focus is weird.
@MainActor
func promptAPIKeyModal(title: String, message: String, placeholder: String) -> String? {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.addButton(withTitle: "Lưu key")
    alert.addButton(withTitle: "Dán từ Clipboard & Lưu")
    alert.addButton(withTitle: "Huỷ")

    let input = PasteableNSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 26))
    input.placeholderString = placeholder
    input.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    if let clip = NSPasteboard.general.string(forType: .string) {
        let cleaned = Keychain.sanitize(clip)
        if cleaned.hasPrefix("sk-") || cleaned.hasPrefix("AIza") {
            input.stringValue = cleaned
        }
    }
    alert.accessoryView = input
    alert.window.initialFirstResponder = input

    let resp = alert.runModal()
    if resp == .alertFirstButtonReturn {
        let v = Keychain.sanitize(input.stringValue)
        return v.isEmpty ? nil : v
    } else if resp == .alertSecondButtonReturn {
        if let clip = NSPasteboard.general.string(forType: .string) {
            let v = Keychain.sanitize(clip)
            return v.isEmpty ? nil : v
        }
    }
    return nil
}

// MARK: - Layouts that give way when the window gets narrow

/// A toolbar-like row that keeps its full form while it fits, then switches to a compact
/// form (shorter labels, icons only), and as a last resort scrolls sideways instead of
/// pushing the window wider or clipping controls off the edge.
struct AdaptiveRow<Content: View>: View {
    @ViewBuilder var content: (_ compact: Bool) -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            content(false)
            content(true)
            ScrollView(.horizontal, showsIndicators: false) {
                content(true).fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

/// Lays chips out left to right and wraps them onto new lines, like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                y += lineH + lineSpacing
                x = 0
                lineH = 0
            }
            x += s.width + spacing
            lineH = max(lineH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width.map { min($0, widest) } ?? widest, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                y += lineH + lineSpacing
                x = bounds.minX
                lineH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
    }
}

/// Shows a label's title and icon, or only its icon when space is short (the title stays
/// available to VoiceOver and as the tooltip set with `.help`).
struct CompactLabelStyle: LabelStyle {
    var compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        if compact {
            Label(configuration).labelStyle(.iconOnly)
        } else {
            Label(configuration).labelStyle(.titleAndIcon)
        }
    }
}

extension View {
    func compactLabel(_ compact: Bool) -> some View { labelStyle(CompactLabelStyle(compact: compact)) }
}
