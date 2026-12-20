import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SidebarSelection: Hashable {
    case all, favorites, recents, stack, composer, videoSFX, aiEdit
    case category(String)
}

enum TonalityFilter: String, CaseIterable, Identifiable {
    case all, major, minor, anyKey
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "Tất cả"
        case .major: return "Major"
        case .minor: return "Minor"
        case .anyKey: return "Mọi tông"
        }
    }
    func matches(_ t: Tonality) -> Bool {
        switch self {
        case .all: return true
        case .major: return t == .major || t == .both || t == .unspecified
        case .minor: return t == .minor || t == .both || t == .unspecified
        case .anyKey: return t == .anyKey || t == .atonal
        }
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case pack, name, durationAsc, durationDesc
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pack: return "Theo thứ tự gói"
        case .name: return "Theo tên"
        case .durationAsc: return "Ngắn → dài"
        case .durationDesc: return "Dài → ngắn"
        }
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    static let defaultRoot = "/Volumes/Lexar/Tai Nguyen/SFX"
    static weak var current: LibraryStore?

    /// Snapshot/testing mode writes to a throwaway domain so the user's data is never touched.
    nonisolated(unsafe) static var suspendPersistence = false
    private let defaults: UserDefaults = LibraryStore.suspendPersistence
        ? (UserDefaults(suiteName: "scorestudio.snapshot") ?? .standard) : .standard
    let audio = AudioManager.shared

    // Library
    @Published var rootPath: String { didSet { defaults.set(rootPath, forKey: "rootPath") } }
    @Published private(set) var items: [SoundItem] = []
    @Published private(set) var categories: [CategoryInfo] = []
    @Published private(set) var isScanning = false
    @Published private(set) var lastScanDate: Date?
    private var itemIndex: [String: SoundItem] = [:]
    private var urlIndex: [URL: (String, Int?)] = [:]

    // Key
    @Published var projectKey: MusicalKey {
        didSet {
            if let d = try? JSONEncoder().encode(projectKey) { defaults.set(d, forKey: "projectKey") }
            if oldValue != projectKey { keyOverrides = [:]; replayIfNeeded() }
        }
    }
    @Published var relativeMatch: Bool { didSet { defaults.set(relativeMatch, forKey: "relativeMatch"); replayIfNeeded() } }
    @Published var keyOverrides: [String: Int] = [:]

    // Browse
    @Published var selection: SidebarSelection = .all
    @Published var selectedItemID: String?
    @Published var searchText = ""
    @Published var tonalityFilter: TonalityFilter = .all
    @Published var bpmFilter: Int? = nil
    @Published var sortOrder: SortOrder = .pack
    @Published var autoPlayOnSelect: Bool { didSet { defaults.set(autoPlayOnSelect, forKey: "autoPlay") } }
    @Published var autoApplyDetectedKey: Bool { didSet { defaults.set(autoApplyDetectedKey, forKey: "autoApplyKey") } }
    @Published var showInspector = true

    // Persistence
    @Published var favorites: Set<String> { didSet { defaults.set(Array(favorites), forKey: "favorites") } }
    @Published var recents: [String] { didSet { defaults.set(recents, forKey: "recents") } }

    // Stack
    @Published var stack: [StackLane] { didSet { saveStack() } }
    @Published var stackGridBPM: Int { didSet { defaults.set(stackGridBPM, forKey: "gridBPM") } }
    @Published var stackSnap: Bool { didSet { defaults.set(stackSnap, forKey: "snap") } }
    @Published var isExporting = false
    @Published var exportProgress: Double = 0

    // Reference
    @Published var referenceAnalysis: ReferenceAnalysis?
    @Published var isAnalyzing = false
    @Published var analysisError: String?

    // UI
    @Published var showDoctor = false
    @Published var toast: String?
    private var toastTask: Task<Void, Never>?

    init() {
        rootPath = defaults.string(forKey: "rootPath") ?? LibraryStore.defaultRoot
        if let d = defaults.data(forKey: "projectKey"), let k = try? JSONDecoder().decode(MusicalKey.self, from: d) {
            projectKey = k
        } else {
            projectKey = .default
        }
        relativeMatch = defaults.object(forKey: "relativeMatch") as? Bool ?? true
        autoPlayOnSelect = defaults.object(forKey: "autoPlay") as? Bool ?? true
        autoApplyDetectedKey = defaults.object(forKey: "autoApplyKey") as? Bool ?? true
        favorites = Set(defaults.stringArray(forKey: "favorites") ?? [])
        recents = defaults.stringArray(forKey: "recents") ?? []
        if let d = defaults.data(forKey: "stack"), let s = try? JSONDecoder().decode([StackLane].self, from: d) {
            stack = s
        } else {
            stack = []
        }
        stackGridBPM = defaults.object(forKey: "gridBPM") as? Int ?? 120
        stackSnap = defaults.object(forKey: "snap") as? Bool ?? true
        LibraryStore.current = self
        Task { await detectClaude() }
        if !defaults.bool(forKey: "migratedDeepSeek41Flash") {
            defaults.set(true, forKey: "migratedDeepSeek41Flash")
            if deepSeekModel.isEmpty || deepSeekModel == "deepseek-chat" {
                deepSeekModel = "deepseek-flash"
            }
        }
        rescan()
        if hasDeepSeekKey {
            if let raw = Keychain.get("deepseek") {
                let norm = DeepSeekClient.normalizeKey(raw, baseURL: deepSeekBaseURL)
                if norm != raw { Keychain.set(norm, "deepseek") }
            }
            Task { await verifyDeepSeek() }
        }
        if hasOpenAIKey {
            Task { await verifyOpenAI() }
        }
        // Auto-rescan when an external drive (e.g. Lexar) is plugged in / removed
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.libraryExists { self.rescan() } else { self.items = []; self.categories = [] }
                    self.objectWillChange.send()
                }
            }
        }
    }

    private func saveStack() {
        if let d = try? JSONEncoder().encode(stack) { defaults.set(d, forKey: "stack") }
    }

    // MARK: Scan

    var libraryExists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: rootPath, isDirectory: &isDir) && isDir.boolValue
    }

    // MARK: Personal SFX folders & hidden packs

    @Published var personalRoots: [String] = UserDefaults.standard.stringArray(forKey: "personalRoots") ?? [] {
        didSet { defaults.set(personalRoots, forKey: "personalRoots") }
    }
    @Published var hiddenPacks: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hiddenPacks") ?? []) {
        didSet { defaults.set(Array(hiddenPacks), forKey: "hiddenPacks"); applyVisibility() }
    }
    @Published private(set) var allItems: [SoundItem] = []

    struct PackInfo: Identifiable { let name: String; let count: Int; let personal: Bool; var id: String { name } }

    var personalPackNames: Set<String> { Set(personalRoots.map { URL(fileURLWithPath: $0).lastPathComponent }) }

    var allPacks: [PackInfo] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for it in allItems {
            if counts[it.pack] == nil { order.append(it.pack) }
            counts[it.pack, default: 0] += 1
        }
        let personal = personalPackNames
        return order.map { PackInfo(name: $0, count: counts[$0] ?? 0, personal: personal.contains($0)) }
    }

    static func packDisplayName(_ p: String) -> String {
        let l = p.lowercased()
        if l.hasSuffix("pt 1") { return "Vol 1 · Phần 1 (Nhạc nền)" }
        if l.hasSuffix("pt 2") { return "Vol 1 · Phần 2 (SFX dựng phim)" }
        if l.contains("vol 3") || l.contains("vol. 3") { return "Vol 3 · Story Loops & Tonal" }
        if l.contains("chptrs") || l.contains("ambient") { return "Film Score Collection · Ambient" }
        return p
    }

    func hidePack(_ name: String) {
        hiddenPacks.insert(name)
        if case .category(let c) = selection, c.hasPrefix(name + "/") { selection = .all }
        showToast("Đã ẩn “\(name)” – bật lại ở mục Đã ẩn")
    }
    func showPack(_ name: String) { hiddenPacks.remove(name) }

    func addPersonalFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = true
        p.prompt = "Thêm vào kho"
        p.message = "Chọn thư mục nhạc hoặc SFX của bạn – app tự quét, nhận diện tông/BPM và kết hợp vào AI Soạn nhạc"
        guard p.runModal() == .OK else { return }
        addPersonalFolders(p.urls)
    }

    func addPersonalFolders(_ urls: [URL]) {
        var added = 0
        for u in urls {
            let path = u.standardizedFileURL.path
            if path == URL(fileURLWithPath: rootPath).standardizedFileURL.path || personalRoots.contains(path) { continue }
            personalRoots.append(path)
            added += 1
        }
        if added > 0 { showToast("Đã thêm \(added) thư mục vào Kho của tôi"); rescan() }
    }

    func removePersonalFolder(_ pack: String) {
        personalRoots.removeAll { URL(fileURLWithPath: $0).lastPathComponent == pack }
        hiddenPacks.remove(pack)
        rescan()
    }

    // MARK: First-run setup (extract downloaded archives)

    @Published var isExtracting = false
    @Published var setupLog: [String] = []

    func chooseArchivesAndExtract() {
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = false
        open.allowsMultipleSelection = true
        open.message = "Chọn các file nén pack đã tải (.zip, .rar, .7z)"
        open.prompt = "Tiếp tục"
        guard open.runModal() == .OK, !open.urls.isEmpty else { return }
        let dest = NSOpenPanel()
        dest.canChooseFiles = false
        dest.canChooseDirectories = true
        dest.canCreateDirectories = true
        dest.message = "Chọn thư mục đích để giải nén (nên có đủ dung lượng trống – 4 pack khoảng 30 GB)"
        dest.prompt = "Giải nén vào đây"
        guard dest.runModal() == .OK, let d = dest.url else { return }
        extractArchives(open.urls, to: d)
    }

    func extractArchives(_ files: [URL], to dest: URL) {
        guard !isExtracting else { return }
        isExtracting = true
        setupLog = ["Bắt đầu giải nén \(files.count) file vào \(dest.path)…"]
        Task.detached(priority: .userInitiated) {
            var ok = 0
            for f in files {
                await MainActor.run { self.setupLog.append("→ \(f.lastPathComponent)") }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
                p.arguments = ["-xf", f.path, "-C", dest.path]
                let err = Pipe()
                p.standardError = err
                do {
                    try p.run()
                    p.waitUntilExit()
                    if p.terminationStatus == 0 {
                        ok += 1
                        await MainActor.run { self.setupLog.append("   ✓ xong") }
                    } else {
                        let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                        await MainActor.run { self.setupLog.append("   ✗ lỗi: \(msg.prefix(120))") }
                    }
                } catch {
                    await MainActor.run { self.setupLog.append("   ✗ \(error.localizedDescription)") }
                }
            }
            let done = ok
            await MainActor.run {
                self.isExtracting = false
                self.setupLog.append("Hoàn tất: \(done)/\(files.count) file.")
                if done > 0 {
                    self.rootPath = dest.path
                    self.showToast("Đã giải nén – đang quét thư viện")
                    self.rescan()
                }
            }
        }
    }

    func rescan() {
        guard !isScanning else { return }
        let root = URL(fileURLWithPath: rootPath, isDirectory: true)
        let mainOK = libraryExists
        let extras = personalRoots.map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard mainOK || !extras.isEmpty else { allItems = []; items = []; categories = []; return }
        isScanning = true
        Task.detached(priority: .userInitiated) {
            var scanned = mainOK ? LibraryScanner.scan(root: root) : []
            for e in extras { scanned.append(contentsOf: LibraryScanner.scanPersonal(root: e)) }
            let final = scanned
            await MainActor.run { self.applyScan(final) }
        }
    }

    private func applyScan(_ scanned: [SoundItem]) {
        allItems = scanned
        isScanning = false
        lastScanDate = Date()
        applyVisibility()
    }

    /// Recompute the visible library (hidden packs removed) and all lookup indexes.
    private func applyVisibility() {
        let scanned = allItems.filter { !hiddenPacks.contains($0.pack) }
        items = scanned
        itemIndex = Dictionary(allItems.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var uidx: [URL: (String, Int?)] = [:]
        for it in allItems {
            if let s = it.singleURL { uidx[s.standardizedFileURL] = (it.id, nil) }
            for (r, u) in it.variants { uidx[u.standardizedFileURL] = (it.id, r) }
        }
        urlIndex = uidx
        var cats: [String: CategoryInfo] = [:]
        var orderList: [String] = []
        for it in scanned {
            if cats[it.categoryID] == nil {
                cats[it.categoryID] = CategoryInfo(id: it.categoryID, name: it.category, pack: it.pack, order: it.categoryOrder, count: 0)
                orderList.append(it.categoryID)
            }
            cats[it.categoryID]!.count += 1
        }
        categories = orderList.compactMap { cats[$0] }
        isScanning = false
        lastScanDate = Date()
        if selectedItemID == nil { selectedItemID = nil }
    }

    func chooseLibraryFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Chọn thư viện"
        panel.message = "Chọn thư mục chứa các Sound Pack (ví dụ thư mục SFX)"
        if panel.runModal() == .OK, let u = panel.url {
            rootPath = u.path
            rescan()
        }
    }

    // MARK: Lookup

    func item(_ id: String?) -> SoundItem? {
        guard let id else { return nil }
        return itemIndex[id]
    }

    func item(forURL url: URL) -> (SoundItem, Int?)? {
        guard let (id, r) = urlIndex[url.standardizedFileURL], let it = itemIndex[id] else { return nil }
        return (it, r)
    }

    var selectedItem: SoundItem? { item(selectedItemID) }

    func resolved(_ item: SoundItem) -> ResolvedSound {
        item.resolve(project: projectKey, relativeMatch: relativeMatch, override: keyOverrides[item.id])
    }

    func resolved(lane: StackLane) -> (SoundItem, ResolvedSound)? {
        guard let it = item(lane.itemID) else { return nil }
        return (it, it.resolve(project: projectKey, relativeMatch: relativeMatch, override: lane.keyOverride))
    }

    // MARK: Filtering

    var bpmOptions: [Int] {
        Array(Set(items.compactMap { $0.bpm })).sorted()
    }

    var filteredItems: [SoundItem] {
        var base: [SoundItem]
        switch selection {
        case .all, .stack, .composer, .videoSFX, .aiEdit: base = items
        case .favorites: base = items.filter { favorites.contains($0.id) }
        case .recents: base = recents.compactMap { itemIndex[$0] }
        case .category(let c): base = items.filter { $0.categoryID == c }
        }
        if tonalityFilter != .all { base = base.filter { tonalityFilter.matches($0.tonality) } }
        if let b = bpmFilter { base = base.filter { $0.bpm == b } }
        let q = searchText.trimmingCharacters(in: .whitespaces)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if !q.isEmpty {
            let terms = q.split(separator: " ").map(String.init)
            base = base.filter { it in terms.allSatisfy { it.searchBlob.contains($0) } }
        }
        if selection == .recents && sortOrder == .pack { return base }
        switch sortOrder {
        case .pack: break
        case .name: base.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .durationAsc: base.sort { $0.duration < $1.duration }
        case .durationDesc: base.sort { $0.duration > $1.duration }
        }
        return base
    }

    var selectionTitle: String {
        switch selection {
        case .all: return "Tất cả âm thanh"
        case .favorites: return "Yêu thích"
        case .recents: return "Nghe gần đây"
        case .stack: return "Stack"
        case .composer: return "AI Soạn nhạc"
        case .videoSFX: return "Video AI SFX"
        case .aiEdit: return "AI Edit"
        case .category(let c): return categories.first { $0.id == c }?.name ?? "Danh mục"
        }
    }

    // MARK: Playback

    func play(_ item: SoundItem) {
        let r = resolved(item)
        audio.playPreview(url: r.url)
        noteRecent(item.id)
    }

    func toggle(_ item: SoundItem) {
        let r = resolved(item)
        if audio.isPreviewPlaying && audio.previewURL == r.url { audio.stopPreview() }
        else { play(item) }
    }

    func isPlaying(_ item: SoundItem) -> Bool {
        guard audio.isPreviewPlaying, let u = audio.previewURL else { return false }
        if u == item.singleURL { return true }
        return item.variants.values.contains(u)
    }

    func togglePlaySelected() {
        guard let it = selectedItem else { return }
        toggle(it)
    }

    func audition(_ item: SoundItem, root: Int) {
        keyOverrides[item.id] = root
        selectedItemID = item.id
        play(item)
    }

    func clearOverride(_ item: SoundItem) {
        keyOverrides[item.id] = nil
        if isPlaying(item) { play(item) }
    }

    private func replayIfNeeded() {
        guard audio.isPreviewPlaying, let u = audio.previewURL, let (it, _) = item(forURL: u) else { return }
        let r = resolved(it)
        if r.url != u { audio.playPreview(url: r.url) }
    }

    private func noteRecent(_ id: String) {
        var r = recents.filter { $0 != id }
        r.insert(id, at: 0)
        if r.count > 60 { r = Array(r.prefix(60)) }
        recents = r
    }

    func selectNext(_ delta: Int) {
        let list = filteredItems
        guard !list.isEmpty else { return }
        let idx = list.firstIndex { $0.id == selectedItemID } ?? -1
        let n = max(0, min(list.count - 1, idx + delta))
        selectedItemID = list[n].id
    }

    // MARK: Key

    func transposeProject(_ semis: Int) { projectKey = projectKey.transposed(semis) }
    func toggleProjectMode() { projectKey = MusicalKey(root: projectKey.root, mode: projectKey.mode == .major ? .minor : .major) }

    // MARK: Favorites

    func toggleFavorite(_ item: SoundItem) {
        if favorites.contains(item.id) { favorites.remove(item.id) } else { favorites.insert(item.id) }
    }

    // MARK: Stack ops

    func addToStack(_ item: SoundItem, at offset: Double? = nil, keyOverride: Int? = nil) {
        let end = stack.compactMap { lane -> Double? in
            guard let it = self.item(lane.itemID) else { return nil }
            return lane.offset + lane.effectiveLength(fileDuration: it.duration)
        }.max() ?? 0
        let off = offset ?? (stack.isEmpty ? 0 : max(0, end - min(2, item.duration * 0.25)))
        stack.append(StackLane(itemID: item.id, offset: off, keyOverride: keyOverride ?? keyOverrides[item.id]))
        showToast("Đã thêm “\(item.name)” vào Stack")
    }

    func removeLane(_ id: UUID) { stack.removeAll { $0.id == id } }

    func duplicateLane(_ id: UUID) {
        guard let l = stack.first(where: { $0.id == id }) else { return }
        var n = l
        n.id = UUID()
        n.offset += item(l.itemID).map { l.effectiveLength(fileDuration: $0.duration) } ?? 1
        stack.append(n)
    }

    var stackLength: Double {
        stack.compactMap { l in item(l.itemID).map { l.offset + l.effectiveLength(fileDuration: $0.duration) } }.max() ?? 0
    }

    func stackMixLanes() -> [MixLane] {
        stack.filter { !$0.muted }.compactMap { lane in
            guard let (_, r) = resolved(lane: lane) else { return nil }
            return MixLane(url: r.url, offset: lane.offset, volume: lane.volume,
                           length: lane.length, fadeIn: lane.fadeIn ?? 0, fadeOut: lane.fadeOut ?? 0)
        }
    }

    // MARK: AI arrangement

    @Published var previousStack: [StackLane]? = nil
    @Published var lastArrangement: Arrangement? = nil
    @Published var aiEngine: AIEngine = AIEngine(rawValue: UserDefaults.standard.string(forKey: "aiEngine") ?? "auto") ?? .auto {
        didSet { defaults.set(aiEngine.rawValue, forKey: "aiEngine") }
    }
    @Published var autoPrefer: String = UserDefaults.standard.string(forKey: "autoPrefer") ?? "deepseek" {
        didSet { defaults.set(autoPrefer, forKey: "autoPrefer") }
    }
    @Published var deepSeekModel: String = UserDefaults.standard.string(forKey: "deepSeekModel") ?? "deepseek-flash" {
        didSet { defaults.set(deepSeekModel, forKey: "deepSeekModel") }
    }
    @Published var deepSeekThinking: Bool = UserDefaults.standard.bool(forKey: "deepSeekThinking") {
        didSet { defaults.set(deepSeekThinking, forKey: "deepSeekThinking") }
    }
    @Published var deepSeekBaseURL: String = UserDefaults.standard.string(forKey: "deepSeekBaseURL") ?? "" {
        didSet { defaults.set(deepSeekBaseURL, forKey: "deepSeekBaseURL") }
    }
    @Published var deepSeekModels: [String] = DeepSeekClient.defaultModels
    @Published var hasDeepSeekKey: Bool = !(Keychain.get("deepseek") ?? "").isEmpty
    @Published var deepSeekStatus: String?
    @Published var deepSeekBalance: DeepSeekBalance?

    @Published var openAIModel: String = UserDefaults.standard.string(forKey: "openAIModel") ?? "gpt-5-mini" {
        didSet { defaults.set(openAIModel, forKey: "openAIModel") }
    }
    @Published var openAIBaseURL: String = UserDefaults.standard.string(forKey: "openAIBaseURL") ?? "" {
        didSet { defaults.set(openAIBaseURL, forKey: "openAIBaseURL") }
    }
    @Published var openAIModels: [String] = OpenAIClient.defaultModels
    @Published var hasOpenAIKey: Bool = !(Keychain.get("openai") ?? "").isEmpty
    @Published var openAIStatus: String?
    @Published var openAIQuotaOk: Bool = true

    // Claude through the locally installed Claude Code CLI (uses the user's Claude Pro/Max sign-in, no API key)
    @Published var claudeModel: String = UserDefaults.standard.string(forKey: "claudeModel") ?? "sonnet" {
        didSet { defaults.set(claudeModel, forKey: "claudeModel") }
    }
    @Published var claudeCLIPath: String = UserDefaults.standard.string(forKey: "claudeCLIPath") ?? "" {
        didSet { defaults.set(claudeCLIPath, forKey: "claudeCLIPath") }
    }
    /// Executable found on this Mac (nil = Claude Code not installed / not found).
    @Published var claudeExecutable: URL?
    @Published var claudeStatus: String?
    /// False after Claude Code reported "not logged in" or a plan usage limit; reset on a good check.
    @Published var claudeReady: Bool = true
    var hasClaudeCLI: Bool { claudeExecutable != nil }

    @Published var geminiModel: String = UserDefaults.standard.string(forKey: "geminiModel") ?? "" {
        didSet { defaults.set(geminiModel, forKey: "geminiModel") }
    }
    @Published var geminiModels: [String] = []
    @Published var hasGeminiKey: Bool = !(Keychain.get("gemini") ?? "").isEmpty
    @Published var isComposing = false
    @Published var composeStatus: String?
    @Published var composeStartedAt: Date?
    private var composeTask: Task<Void, Never>?
    @Published var composeError: String?
    @Published var geminiStatus: String?
    @Published var recentPrompts: [String] = UserDefaults.standard.stringArray(forKey: "recentPrompts") ?? [] {
        didSet { defaults.set(recentPrompts, forKey: "recentPrompts") }
    }
    @Published var composeSourceMode: ComposeSourceMode = ComposeSourceMode(rawValue: UserDefaults.standard.string(forKey: "composeSourceMode") ?? "allBlend") ?? .allBlend {
        didSet { defaults.set(composeSourceMode.rawValue, forKey: "composeSourceMode") }
    }
    @Published var composeDisabledPacks: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "composeDisabledPacks") ?? []) {
        didSet { defaults.set(Array(composeDisabledPacks), forKey: "composeDisabledPacks") }
    }

    var composeCandidateItems: [SoundItem] {
        switch composeSourceMode {
        case .allBlend:
            return items
        case .addedOnly:
            return items.filter { $0.id.hasPrefix("my:") }
        case .customPacks:
            return items.filter { !composeDisabledPacks.contains($0.pack) }
        }
    }

    func toggleComposePack(_ packName: String) {
        if composeDisabledPacks.contains(packName) {
            composeDisabledPacks.remove(packName)
        } else {
            composeDisabledPacks.insert(packName)
        }
    }

    private var emptyComposeLibraryMessage: String {
        if items.isEmpty {
            return "Thư viện đang trống – hãy cắm ổ / chọn thư mục hoặc bấm + Thêm kho nhạc / SFX…"
        }
        switch composeSourceMode {
        case .addedOnly:
            return "Chưa có âm thanh trong Kho thêm vào – hãy bấm “+ Thêm kho nhạc / SFX…” hoặc chọn “Kết hợp tất cả kho”"
        case .customPacks:
            return "Chưa bật kho nhạc nào – hãy tick ít nhất 1 kho ở mục Kho nhạc khi soạn"
        case .allBlend:
            return "Thư viện đang trống – hãy cắm ổ / chọn thư mục"
        }
    }

    var maskedOpenAIKey: String { Keychain.masked(Keychain.get("openai") ?? "") }
    var maskedDeepSeekKey: String { Keychain.masked(Keychain.get("deepseek") ?? "") }
    var maskedGeminiKey: String { Keychain.masked(Keychain.get("gemini") ?? "") }

    func setOpenAIKey(_ key: String) {
        let k = OpenAIClient.normalizeKey(key)
        Keychain.set(k, "openai")
        hasOpenAIKey = !k.isEmpty
        openAIStatus = k.isEmpty ? nil : "✓ Đã lưu key (\(Keychain.masked(k))) · đang kiểm tra…"
        openAIQuotaOk = true
        if !k.isEmpty {
            autoPrefer = "openai"
            if aiEngine != .chatgpt { aiEngine = .auto }
            showToast("Đã lưu ChatGPT (OpenAI) API key")
            Task { await verifyOpenAI(explicitKey: k) }
        } else {
            showToast("Đã xoá ChatGPT API key")
        }
    }

    /// Look for the `claude` command (off the main thread: may ask the login shell).
    func detectClaude() async {
        let custom = claudeCLIPath
        let found = await Task.detached { ClaudeCodeClient.locate(customPath: custom) }.value
        claudeExecutable = found
        if found == nil {
            claudeStatus = custom.isEmpty
                ? "Chưa tìm thấy Claude Code trên máy này"
                : "✗ Không có lệnh claude chạy được tại \(custom)"
        } else if claudeStatus == nil || claudeStatus?.hasPrefix("Chưa tìm thấy") == true || claudeStatus?.hasPrefix("✗") == true {
            claudeStatus = "Đã tìm thấy Claude Code tại \(found!.path) · bấm Kiểm tra để thử đăng nhập"
        }
    }

    /// Finds the CLI, reads its version, and sends a tiny prompt to confirm it is signed in.
    @discardableResult
    func verifyClaude() async -> Bool {
        claudeStatus = "Đang tìm Claude Code…"
        await detectClaude()
        guard let exe = claudeExecutable else { claudeReady = false; return false }
        let client = ClaudeCodeClient(executable: exe, model: claudeModel.isEmpty ? "sonnet" : claudeModel, timeout: 120)
        do {
            let v = try await client.version()
            claudeStatus = "Claude Code \(v) · đang gửi thử 1 câu hỏi ngắn…"
            let t0 = Date()
            let usage = try await client.ping()
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            QuotaMonitor.shared.record(model: "claude-\(client.model)", kind: "ping", ok: true, tokens: usage, error: nil)
            claudeReady = true
            claudeStatus = "✓ Claude Code \(v) đã đăng nhập · \(client.model) trả lời sau \(ms) ms"
            return true
        } catch {
            QuotaMonitor.shared.record(model: "claude-\(client.model)", kind: "ping", ok: false, tokens: nil, error: error)
            claudeReady = false
            claudeStatus = "⚠ " + ClaudeCodeError.describe(error)
            return false
        }
    }

    /// One Claude attempt chain (chosen model, then Sonnet as fallback). Returns nil and appends to `errors` on failure.
    private func runClaudeAttempts(kind: String, errors: inout [String], status: (String, Bool) -> String,
                                   _ body: (ClaudeCodeClient) async throws -> Arrangement) async -> Arrangement? {
        if claudeExecutable == nil { await detectClaude() }
        guard let exe = claudeExecutable else {
            errors.append("Claude: \(ClaudeCodeError.notInstalled.localizedDescription)")
            return nil
        }
        let primary = claudeModel.isEmpty ? "sonnet" : claudeModel
        var attempts = [primary]
        if primary != "sonnet" { attempts.append("sonnet") }
        for (n, model) in attempts.enumerated() {
            if Task.isCancelled { return nil }
            composeStatus = status(model, errors.isEmpty && n == 0)
            let client = ClaudeCodeClient(executable: exe, model: model)
            do {
                var r = try await body(client)
                QuotaMonitor.shared.record(model: "claude-\(model)", kind: kind, ok: true, tokens: r.tokenUsage, error: nil)
                claudeReady = true
                if !errors.isEmpty {
                    r.notice = "\(errors.joined(separator: "; ")) → đã tự chuyển sang \(r.engine)."
                }
                return r
            } catch {
                if Task.isCancelled || error is CancellationError { return nil }
                QuotaMonitor.shared.record(model: "claude-\(model)", kind: kind, ok: false, tokens: nil, error: error)
                switch error as? ClaudeCodeError {
                case .notLoggedIn?, .usageLimit?, .notInstalled?: claudeReady = false
                default: break
                }
                errors.append("Claude (\(model)): \(ClaudeCodeError.describe(error))")
                if !ClaudeCodeError.isRetryableWithOtherModel(error) { return nil }
            }
        }
        return nil
    }

    @discardableResult
    func verifyOpenAI(explicitKey: String? = nil) async -> Bool {
        let raw = explicitKey ?? Keychain.get("openai") ?? ""
        let key = OpenAIClient.normalizeKey(raw)
        if !key.isEmpty && key != raw {
            Keychain.set(key, "openai")
            objectWillChange.send()
        }
        guard !key.isEmpty else { openAIStatus = "Chưa nhập key"; return false }
        openAIStatus = "Đang kiểm tra kết nối OpenAI…"
        let initialModel = openAIModel.isEmpty ? "gpt-5-mini" : openAIModel
        let client = OpenAIClient(apiKey: key, model: initialModel, baseURL: openAIBaseURL)
        do {
            let names = try await client.listModels()
            openAIModels = names
            if openAIModel.isEmpty || (!names.isEmpty && !names.contains(openAIModel)) {
                openAIModel = OpenAIClient.pickBest(names)
            }
            let activeClient = OpenAIClient(apiKey: key, model: openAIModel, baseURL: openAIBaseURL)
            let t0 = Date()
            if let usage = try? await activeClient.ping() {
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                let ctx = OpenAIClient.contextLimits(for: openAIModel)
                QuotaMonitor.shared.record(model: openAIModel, kind: "ping", ok: true, tokens: usage, error: nil)
                QuotaMonitor.shared.pingResults[openAIModel] = PingResult(
                    model: openAIModel, date: Date(), ok: true, latencyMs: ms,
                    inputTokenLimit: ctx.input, outputTokenLimit: ctx.output, error: nil, quota: nil
                )
                openAIQuotaOk = true
                openAIStatus = "✓ Key hợp lệ · \(openAIModel) OK (\(ms) ms) · \(names.count) model khả dụng"
            } else {
                openAIStatus = "✓ Key hợp lệ · \(names.count) model khả dụng"
            }
            return true
        } catch {
            let probeModel = openAIModel.isEmpty ? "gpt-4.1-mini" : openAIModel
            let probe = OpenAIClient(apiKey: key, model: probeModel, baseURL: openAIBaseURL)
            do {
                let t0 = Date()
                let usage = try await probe.ping()
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                let ctx = OpenAIClient.contextLimits(for: probeModel)
                QuotaMonitor.shared.record(model: probeModel, kind: "ping", ok: true, tokens: usage, error: nil)
                QuotaMonitor.shared.pingResults[probeModel] = PingResult(
                    model: probeModel, date: Date(), ok: true, latencyMs: ms,
                    inputTokenLimit: ctx.input, outputTokenLimit: ctx.output, error: nil, quota: nil
                )
                openAIModel = probeModel
                openAIQuotaOk = true
                openAIStatus = "✓ Key hoạt động tốt · \(probeModel) (\(ms) ms)"
                return true
            } catch let pingErr {
                if case .insufficientQuota = pingErr as? OpenAIError {
                    openAIQuotaOk = false
                    openAIStatus = "⚠ Key đúng nhưng tài khoản OpenAI hết tín dụng API (insufficient_quota)"
                    return false
                }
                openAIStatus = "⚠ Đã lưu key, nhưng kiểm tra báo: " + OpenAIError.describe(pingErr)
                return false
            }
        }
    }

    func setDeepSeekKey(_ key: String) {
        let k = DeepSeekClient.normalizeKey(key, baseURL: deepSeekBaseURL)
        Keychain.set(k, "deepseek")
        hasDeepSeekKey = !k.isEmpty
        deepSeekStatus = k.isEmpty ? nil : "✓ Đã lưu key (\(Keychain.masked(k))) · đang kiểm tra…"
        deepSeekBalance = nil
        if !k.isEmpty {
            autoPrefer = "deepseek"
            if aiEngine != .deepseek { aiEngine = .auto }
            showToast("Đã lưu DeepSeek API key")
            Task { await verifyDeepSeek(explicitKey: k) }
        } else {
            showToast("Đã xoá DeepSeek API key")
        }
    }

    @discardableResult
    func verifyDeepSeek(explicitKey: String? = nil) async -> Bool {
        let raw = explicitKey ?? Keychain.get("deepseek") ?? ""
        let key = DeepSeekClient.normalizeKey(raw, baseURL: deepSeekBaseURL)
        if !key.isEmpty && key != raw {
            Keychain.set(key, "deepseek")
            objectWillChange.send()
        }
        guard !key.isEmpty else { deepSeekStatus = "Chưa nhập key"; return false }
        deepSeekStatus = "Đang kiểm tra kết nối DeepSeek…"
        let initialModel = key.hasPrefix("sk-or-") && !deepSeekModel.contains("/")
            ? "deepseek/deepseek-v4.1-flash"
            : (deepSeekModel.isEmpty ? "deepseek-flash" : deepSeekModel)
        let client = DeepSeekClient(apiKey: key, model: initialModel, baseURL: deepSeekBaseURL, thinking: deepSeekThinking)
        do {
            let names = try await client.listModels()
            deepSeekModels = names
            if deepSeekModel.isEmpty || (!names.isEmpty && !names.contains(deepSeekModel)) {
                deepSeekModel = DeepSeekClient.pickBest(names)
            }
            let activeClient = DeepSeekClient(apiKey: key, model: deepSeekModel, baseURL: deepSeekBaseURL, thinking: false)
            var pingNote = ""
            let t0 = Date()
            if let usage = try? await activeClient.ping() {
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                let ctx = DeepSeekClient.contextLimits(for: deepSeekModel)
                QuotaMonitor.shared.record(model: deepSeekModel, kind: "ping", ok: true, tokens: usage, error: nil)
                QuotaMonitor.shared.pingResults[deepSeekModel] = PingResult(
                    model: deepSeekModel, date: Date(), ok: true, latencyMs: ms,
                    inputTokenLimit: ctx.input, outputTokenLimit: ctx.output, error: nil, quota: nil
                )
                pingNote = " · \(deepSeekModel) OK (\(ms) ms)"
            }
            if let bal = try? await client.fetchBalance() {
                deepSeekBalance = bal
                if bal.isAvailable {
                    deepSeekStatus = "✓ Key hợp lệ\(pingNote) · Số dư: \(bal.formatted)"
                } else {
                    deepSeekStatus = "⚠ Key hợp lệ nhưng hết số dư (\(bal.formatted))"
                }
            } else {
                deepSeekStatus = "✓ Key hợp lệ\(pingNote) · \(names.count) model khả dụng"
            }
            return true
        } catch {
            // Fallback: some gateways block GET /models while POST /chat/completions works!
            let probe = DeepSeekClient(apiKey: key, model: initialModel, baseURL: deepSeekBaseURL, thinking: false)
            do {
                let t0 = Date()
                let usage = try await probe.ping()
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                let ctx = DeepSeekClient.contextLimits(for: initialModel)
                QuotaMonitor.shared.record(model: initialModel, kind: "ping", ok: true, tokens: usage, error: nil)
                QuotaMonitor.shared.pingResults[initialModel] = PingResult(
                    model: initialModel, date: Date(), ok: true, latencyMs: ms,
                    inputTokenLimit: ctx.input, outputTokenLimit: ctx.output, error: nil, quota: nil
                )
                deepSeekModel = initialModel
                if !deepSeekModels.contains(initialModel) { deepSeekModels.insert(initialModel, at: 0) }
                deepSeekStatus = "✓ Key hoạt động tốt · \(initialModel) (\(ms) ms)"
                return true
            } catch let pingErr {
                if case .insufficientBalance = pingErr as? DeepSeekError {
                    deepSeekBalance = DeepSeekBalance(isAvailable: false, formatted: "$0.00")
                    deepSeekStatus = "⚠ Đã lưu key nhưng tài khoản hết số dư (402)"
                    return false
                }
                deepSeekStatus = "⚠ Đã lưu key, nhưng kiểm tra báo: " + DeepSeekError.describe(pingErr)
                return false
            }
        }
    }

    func setGeminiKey(_ key: String) {
        let k = Keychain.sanitize(key)
        Keychain.set(k, "gemini")
        hasGeminiKey = !k.isEmpty
        geminiStatus = k.isEmpty ? nil : "✓ Đã lưu key (\(Keychain.masked(k))) · đang kiểm tra…"
        if !k.isEmpty {
            showToast("Đã lưu Gemini API key")
            Task { await verifyGemini(explicitKey: k) }
        } else {
            showToast("Đã xoá Gemini API key")
        }
    }

    @discardableResult
    func verifyGemini(explicitKey: String? = nil) async -> Bool {
        let key = Keychain.sanitize(explicitKey ?? Keychain.get("gemini") ?? "")
        guard !key.isEmpty else { geminiStatus = "Chưa nhập key"; return false }
        geminiStatus = "Đang kiểm tra…"
        do {
            let names = try await GeminiClient(apiKey: key, model: "").listModels()
            geminiModels = names.filter { $0.hasPrefix("gemini") }.sorted()
            if geminiModel.isEmpty || !names.contains(geminiModel), let best = GeminiClient.pickBest(names) {
                geminiModel = best
            }
            geminiStatus = "✓ Key hợp lệ · \(names.count) model khả dụng"
            return true
        } catch {
            geminiStatus = "⚠ Đã lưu key, nhưng kiểm tra báo: " + error.localizedDescription
            return false
        }
    }

    var hasActiveCloudAI: Bool {
        let oaReady = hasOpenAIKey && openAIQuotaOk
        let dsReady = hasDeepSeekKey && (deepSeekBalance?.isAvailable ?? true)
        switch aiEngine {
        case .offline: return false
        case .chatgpt: return oaReady
        case .claude: return hasClaudeCLI && claudeReady
        case .deepseek: return dsReady
        case .gemini: return hasGeminiKey
        case .auto: return oaReady || dsReady || hasGeminiKey || (hasClaudeCLI && claudeReady)
        }
    }

    private var shortDeepSeekLabel: String {
        if let bal = deepSeekBalance {
            if !bal.isAvailable { return "DeepSeek (hết số dư)" }
            let firstTok = bal.formatted.components(separatedBy: " ").first ?? bal.formatted
            return "DeepSeek · \(firstTok)"
        }
        return "DeepSeek"
    }

    private var shortOpenAILabel: String {
        if !openAIQuotaOk { return "ChatGPT (hết hạn mức)" }
        return openAIModel.isEmpty ? "ChatGPT" : "ChatGPT · \(openAIModel)"
    }

    var activeProvidersInAutoOrder: [String] {
        let oaReady = hasOpenAIKey && openAIQuotaOk
        let dsReady = hasDeepSeekKey && (deepSeekBalance?.isAvailable ?? true)
        let allOrder: [String]
        switch autoPrefer {
        case "openai", "chatgpt":
            allOrder = ["openai", "deepseek", "gemini", "claude"]
        case "gemini":
            allOrder = ["gemini", "openai", "deepseek", "claude"]
        case "claude":
            allOrder = ["claude", "openai", "deepseek", "gemini"]
        default:
            allOrder = ["deepseek", "openai", "gemini", "claude"]
        }
        let healthy = allOrder.filter {
            ($0 == "openai" && oaReady) || ($0 == "deepseek" && dsReady) || ($0 == "gemini" && hasGeminiKey)
                || ($0 == "claude" && hasClaudeCLI && claudeReady)
        }
        let fallbackConfigured = allOrder.filter { p in
            !healthy.contains(p) && ((p == "openai" && hasOpenAIKey) || (p == "deepseek" && hasDeepSeekKey)
                || (p == "claude" && hasClaudeCLI))
        }
        return healthy + fallbackConfigured
    }

    var effectiveEngineLabel: String {
        switch aiEngine {
        case .offline: return "Offline"
        case .chatgpt: return hasOpenAIKey ? shortOpenAILabel : "ChatGPT (chưa có key)"
        case .claude: return hasClaudeCLI ? "Claude · \(claudeModel)" : "Claude (chưa cài Claude Code)"
        case .deepseek: return hasDeepSeekKey ? shortDeepSeekLabel : "DeepSeek (chưa có key)"
        case .gemini: return hasGeminiKey ? "Gemini" : "Gemini (chưa có key)"
        case .auto:
            guard let first = activeProvidersInAutoOrder.first else { return "Offline" }
            switch first {
            case "openai": return shortOpenAILabel
            case "claude": return "Claude · \(claudeModel)"
            case "deepseek": return shortDeepSeekLabel
            case "gemini": return "Gemini"
            default: return "Offline"
            }
        }
    }

    func compose(prompt: String, duration: Double?, forcedKey: MusicalKey?, forcedBPM: Int?, autoplay: Bool = true) {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !isComposing else { return }
        if !isScanning && composeCandidateItems.isEmpty {
            composeError = emptyComposeLibraryMessage
            return
        }
        isComposing = true
        composeError = nil
        var rp = recentPrompts.filter { $0 != p }
        rp.insert(p, at: 0)
        recentPrompts = Array(rp.prefix(12))
        let req = ComposeRequest(prompt: p, duration: duration, forcedKey: forcedKey, forcedBPM: forcedBPM,
                                 seed: UInt64.random(in: 1...UInt64.max),
                                 preferAddedLibraries: composeSourceMode != .addedOnly)

        let oaKey = Keychain.get("openai") ?? ""
        let dsKey = Keychain.get("deepseek") ?? ""
        let gmKey = Keychain.get("gemini") ?? ""

        var providers: [String] = []
        var missingKeyNotice: String? = nil
        switch aiEngine {
        case .offline:
            providers = []
        case .chatgpt:
            if !oaKey.isEmpty { providers = ["openai"] }
            else { missingKeyNotice = "Chưa có ChatGPT API key – đã dùng bộ quy tắc offline." }
        case .claude:
            providers = ["claude"]
        case .deepseek:
            if !dsKey.isEmpty { providers = ["deepseek"] }
            else { missingKeyNotice = "Chưa có DeepSeek API key – đã dùng bộ quy tắc offline." }
        case .gemini:
            if !gmKey.isEmpty { providers = ["gemini"] }
            else { missingKeyNotice = "Chưa có Gemini API key – đã dùng bộ quy tắc offline." }
        case .auto:
            providers = activeProvidersInAutoOrder
        }

        composeStartedAt = Date()
        composeTask = Task {
            while isScanning { try? await Task.sleep(nanoseconds: 200_000_000) }
            let lib = composeCandidateItems
            guard !lib.isEmpty else {
                composeError = emptyComposeLibraryMessage
                isComposing = false
                return
            }

            var got: Arrangement? = nil
            var errors: [String] = []

            for prov in providers {
                if Task.isCancelled || got != nil { break }
                if prov == "openai" {
                    let primary = openAIModel.isEmpty ? "gpt-5-mini" : openAIModel
                    var attempts = [primary]
                    for fb in ["gpt-5-mini", "gpt-4.1-mini", "gpt-4o-mini"] where !attempts.contains(fb) {
                        attempts.append(fb)
                    }
                    for (n, model) in attempts.enumerated() {
                        if Task.isCancelled { break }
                        composeStatus = (errors.isEmpty && n == 0)
                            ? "Đang hỏi ChatGPT (\(model))…"
                            : "Thử lại bằng ChatGPT (\(model))…"
                        let client = OpenAIClient(apiKey: oaKey, model: model, baseURL: openAIBaseURL)
                        do {
                            var r = try await OpenAIComposer.compose(req, items: lib, client: client)
                            QuotaMonitor.shared.record(model: model, kind: "compose", ok: true, tokens: r.tokenUsage, error: nil)
                            openAIQuotaOk = true
                            if !errors.isEmpty {
                                r.notice = "\(errors.joined(separator: "; ")) → đã tự chuyển sang \(r.engine)."
                            }
                            got = r
                            break
                        } catch {
                            if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                            QuotaMonitor.shared.record(model: model, kind: "compose", ok: false, tokens: nil, error: error)
                            if case .insufficientQuota = error as? OpenAIError {
                                openAIQuotaOk = false
                            }
                            errors.append("ChatGPT (\(model)): \(OpenAIError.describe(error))")
                            if !OpenAIError.isRetryableWithOtherModel(error) { break }
                        }
                    }
                } else if prov == "claude" {
                    got = await runClaudeAttempts(kind: "compose", errors: &errors, status: { model, first in
                        first ? "Đang hỏi Claude (\(model)) qua Claude Code…" : "Thử lại bằng Claude (\(model))…"
                    }) { client in
                        try await ClaudeComposer.compose(req, items: lib, client: client)
                    }
                } else if prov == "deepseek" {
                    let primary = deepSeekModel.isEmpty ? "deepseek-flash" : deepSeekModel
                    var attempts = [primary]
                    for fb in ["deepseek-flash", "deepseek-chat"] where !attempts.contains(fb) {
                        attempts.append(fb)
                    }
                    for (n, model) in attempts.enumerated() {
                        if Task.isCancelled { break }
                        let prefix = errors.isEmpty && n == 0 ? "Đang hỏi DeepSeek (\(model))…" : "Thử lại bằng DeepSeek (\(model))…"
                        composeStatus = prefix
                        let client = DeepSeekClient(apiKey: dsKey, model: model, baseURL: deepSeekBaseURL, thinking: n == 0 ? deepSeekThinking : false)
                        do {
                            var r = try await DeepSeekComposer.compose(req, items: lib, client: client)
                            QuotaMonitor.shared.record(model: model, kind: "compose", ok: true, tokens: r.tokenUsage, error: nil)
                            if !errors.isEmpty {
                                r.notice = "\(errors.joined(separator: "; ")) → đã tự chuyển sang \(r.engine)."
                            }
                            got = r
                            break
                        } catch {
                            if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                            QuotaMonitor.shared.record(model: model, kind: "compose", ok: false, tokens: nil, error: error)
                            if case .insufficientBalance = error as? DeepSeekError {
                                deepSeekBalance = DeepSeekBalance(isAvailable: false, formatted: deepSeekBalance?.formatted ?? "$0.00")
                            }
                            errors.append("DeepSeek (\(model)): \(DeepSeekError.describe(error))")
                            if !DeepSeekError.isRetryableWithOtherDeepSeekModel(error) { break }
                        }
                    }
                } else if prov == "gemini" {
                    if geminiModel.isEmpty { await verifyGemini() }
                    let primary = geminiModel.isEmpty ? "gemini-flash-latest" : geminiModel
                    let fallback = GeminiClient.pickBest(geminiModels.filter { !QuotaMonitor.shared.deadModels.contains($0) && $0 != primary })
                    var attempts = [primary]
                    if let f = fallback { attempts.append(f) }
                    for (n, model) in attempts.enumerated() {
                        if Task.isCancelled { break }
                        composeStatus = (errors.isEmpty && n == 0) ? "Đang hỏi \(model)…" : "Thử lại bằng \(model)…"
                        let client = GeminiClient(apiKey: gmKey, model: model)
                        do {
                            var r = try await GeminiComposer.compose(req, items: lib, client: client)
                            QuotaMonitor.shared.record(model: model, kind: "compose", ok: true, tokens: r.tokenUsage, error: nil)
                            if !errors.isEmpty {
                                r.notice = "\(errors.joined(separator: "; ")) → đã tự chuyển sang \(r.engine)."
                            }
                            got = r
                            break
                        } catch {
                            if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                            QuotaMonitor.shared.record(model: model, kind: "compose", ok: false, tokens: nil, error: error)
                            errors.append("\(model): \(GeminiError.describe(error))")
                            if !GeminiError.isRetryableWithOtherModel(error) { break }
                        }
                    }
                }
            }

            if Task.isCancelled {
                isComposing = false
                composeStatus = nil
                return
            }

            var result: Arrangement
            if let g = got {
                result = g
            } else {
                result = await Task.detached { OfflineComposer.compose(req, items: lib) }.value
                if !errors.isEmpty {
                    result.notice = "AI lỗi (\(errors.joined(separator: "; "))) – đã dùng bộ quy tắc offline."
                } else if let m = missingKeyNotice {
                    result.notice = m
                }
            }
            applyArrangement(result)
            isComposing = false
            composeStatus = nil
            if autoplay { playStack(from: 0) }
        }
    }

    func cancelCompose() {
        composeTask?.cancel()
        composeTask = nil
        isComposing = false
        composeStatus = nil
        showToast("Đã huỷ soạn nhạc")
    }

    func applyArrangement(_ a: Arrangement, setKey: Bool = true) {
        audio.stopStack()
        previousStack = stack
        if setKey { projectKey = a.key }
        stackGridBPM = a.bpm
        stack = a.lanes
        lastArrangement = a
    }

    func undoArrangement() {
        guard let p = previousStack else { return }
        audio.stopStack()
        stack = p
        previousStack = nil
        showToast("Đã khôi phục Stack trước đó")
    }

    func playStack(from: Double = 0) {
        audio.stopPreview()
        let syncVid = (selection == .videoSFX || selection == .aiEdit) || (selection == .stack && videoURL != nil)
        audio.syncVideoWithStack = syncVid
        let minDur = syncVid ? timelineDuration : 0
        audio.playStack(lanes: stackMixLanes(), from: from, minDuration: minDur)
    }

    // MARK: Video AI SFX Studio

    @Published var videoURL: URL? = nil
    @Published var videoAnalysis: VideoAnalysis? = nil
    @Published var isAnalyzingVideo: Bool = false
    @Published var videoAnalyzeStatus: String = ""
    @Published var videoAnalyzeProgress: Double = 0
    @Published var videoError: String? = nil
    @Published var lastVideoArrangement: Arrangement? = nil
    private var videoAnalyzeTask: Task<Void, Never>? = nil

    @Published var videoSFXMode: VideoSFXMode = VideoSFXMode(rawValue: UserDefaults.standard.string(forKey: "videoSFXMode") ?? "sfxOnly") ?? .sfxOnly {
        didSet { defaults.set(videoSFXMode.rawValue, forKey: "videoSFXMode") }
    }
    @Published var videoSFXDensity: VideoSFXDensity = VideoSFXDensity(rawValue: UserDefaults.standard.string(forKey: "videoSFXDensity") ?? "balanced") ?? .balanced {
        didSet { defaults.set(videoSFXDensity.rawValue, forKey: "videoSFXDensity") }
    }
    @Published var videoSFXHint: String = ""
    @Published var snapToVideoCuts: Bool = true
    @Published var appendVideoSFXToExistingStack: Bool = false

    static func isVideoFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["mp4", "mov", "m4v", "avi", "mkv", "webm"].contains(ext) { return true }
        if let ut = UTType(filenameExtension: ext), ut.conforms(to: .movie) || ut.conforms(to: .video) { return true }
        return false
    }

    func openVideoPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .video]
        p.allowsMultipleSelection = false
        p.prompt = "Mở Video"
        p.message = "Chọn video để tự động nhận dạng cảnh quay, chuyển động và dùng AI thêm SFX khớp khung hình"
        if p.runModal() == .OK, let u = p.url {
            loadVideo(u, switchToStudio: true)
        }
    }

    func loadVideo(_ url: URL, switchToStudio: Bool = true, autoComposeSFX: Bool = false) {
        videoAnalyzeTask?.cancel()
        timelineBuildTask?.cancel()
        audio.stopStack()
        videoURL = url
        videoClips = []
        selectedVideoClipID = nil
        videoTimelineUndo.removeAll()
        timelineBuilt = nil
        videoAnalysis = nil
        videoError = nil
        isAnalyzingVideo = true
        videoAnalyzeStatus = "Đang nạp video…"
        videoAnalyzeProgress = 0.02
        audio.loadVideo(url: url)
        if switchToStudio { selection = .videoSFX }

        timelineBuildTask = Task {
            do {
                let clip = try await VideoTimelineBuilder.makeClip(url: url)
                guard !Task.isCancelled else { return }
                self.videoClips = [clip]
                self.rebuildVideoTimeline(at: 0, analyzeAfter: 0, autoComposeSFX: autoComposeSFX, reloadPlayer: false)
            } catch {
                guard !Task.isCancelled else { return }
                self.isAnalyzingVideo = false
                self.videoError = error.localizedDescription
            }
        }
    }

    func clearVideo() {
        videoAnalyzeTask?.cancel()
        timelineBuildTask?.cancel()
        audio.stopStack()
        audio.clearVideo()
        videoURL = nil
        videoClips = []
        selectedVideoClipID = nil
        videoTimelineUndo.removeAll()
        timelineBuilt = nil
        videoAnalysis = nil
        videoError = nil
        lastVideoArrangement = nil
        isAnalyzingVideo = false
    }

    // MARK: Video timeline editing (multi-clip)

    /// Clips of the Video studio timeline, played end to end.
    @Published private(set) var videoClips: [VideoClip] = []
    @Published var selectedVideoClipID: UUID? = nil
    @Published private(set) var videoTimelineUndo: [(clips: [VideoClip], stack: [StackLane])] = []
    private var timelineBuilt: VideoTimelineBuilder.Built? = nil
    private var timelineBuildTask: Task<Void, Never>? = nil

    /// Length of the edited timeline (falls back to the analysis while the first clip loads).
    var timelineDuration: Double {
        let d = videoClips.totalDuration
        return d > 0 ? d : (videoAnalysis?.duration ?? 0)
    }

    func openAddVideoClipsPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .video]
        p.allowsMultipleSelection = true
        p.prompt = "Thêm vào timeline"
        p.message = "Chọn một hoặc nhiều video để nối vào cuối timeline"
        if p.runModal() == .OK { addVideoClips(p.urls) }
    }

    /// Appends files to the timeline (or inserts them before clip `index`).
    func addVideoClips(_ urls: [URL], at index: Int? = nil) {
        let vids = urls.filter { LibraryStore.isVideoFile($0) }
        guard !vids.isEmpty else { return }
        if videoClips.isEmpty && videoURL == nil {
            loadVideo(vids[0], switchToStudio: true)
            if vids.count > 1 {
                let rest = Array(vids.dropFirst())
                Task {
                    // Wait for the first clip, then append the rest behind it.
                    while self.videoClips.isEmpty && self.videoURL != nil && self.videoError == nil {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                    self.addVideoClips(rest)
                }
            }
            return
        }
        Task {
            var made: [VideoClip] = []
            for u in vids {
                do { made.append(try await VideoTimelineBuilder.makeClip(url: u)) }
                catch { self.showToast(error.localizedDescription) }
            }
            guard !made.isEmpty else { return }
            var next = self.videoClips
            let at = min(max(0, index ?? next.count), next.count)
            next.insert(contentsOf: made, at: at)
            self.applyVideoTimelineEdit(next, toast: "Đã thêm \(made.count) clip vào timeline")
            self.selectedVideoClipID = made.first?.id
        }
    }

    /// Cuts the clip under `time` in two (⌘B, like Final Cut's Blade).
    func splitVideoClip(at time: Double) {
        guard let i = videoClips.index(at: time) else { return }
        let start = videoClips.startTimes[i]
        let c = videoClips[i]
        let local = time - start
        guard local >= VideoClip.minLength, c.length - local >= VideoClip.minLength else {
            showToast("Đặt đầu phát vào giữa clip để tách")
            return
        }
        var a = c
        a.sourceEnd = c.sourceStart + local
        var b = c
        b.id = UUID()
        b.sourceStart = a.sourceEnd
        var next = videoClips
        next.replaceSubrange(i...i, with: [a, b])
        applyVideoTimelineEdit(next, toast: "Đã tách clip tại \(formatTimePrecise(time))")
        selectedVideoClipID = b.id
    }

    func deleteVideoClip(_ id: UUID) {
        guard let i = videoClips.firstIndex(where: { $0.id == id }) else { return }
        guard videoClips.count > 1 else { showToast("Timeline cần ít nhất một clip. Dùng nút đóng để bỏ video."); return }
        var next = videoClips
        next.remove(at: i)
        applyVideoTimelineEdit(next, toast: "Đã xoá clip, các lớp SFX phía sau dồn theo")
        selectedVideoClipID = next[min(i, next.count - 1)].id
    }

    func duplicateVideoClip(_ id: UUID) {
        guard let i = videoClips.firstIndex(where: { $0.id == id }) else { return }
        var copy = videoClips[i]
        copy.id = UUID()
        var next = videoClips
        next.insert(copy, at: i + 1)
        applyVideoTimelineEdit(next, toast: "Đã nhân bản clip")
        selectedVideoClipID = copy.id
    }

    /// Replaces the whole timeline (AI Edit). Works on an empty studio too.
    func replaceVideoTimeline(_ next: [VideoClip], toast: String?) {
        guard !next.isEmpty else { return }
        if videoClips.isEmpty {
            videoAnalyzeTask?.cancel()
            timelineBuildTask?.cancel()
            audio.stopStack()
            videoURL = next[0].url
            videoAnalysis = nil
            videoError = nil
            videoTimelineUndo.append(([], stack))
            videoClips = next
            rebuildVideoTimeline(at: 0, analyzeAfter: 0)
            if let t = toast { showToast(t) }
        } else {
            applyVideoTimelineEdit(next, toast: toast)
        }
    }

    /// Sets the played range of a clip, in source seconds.
    func trimVideoClip(_ id: UUID, sourceStart: Double, sourceEnd: Double) {
        guard let i = videoClips.firstIndex(where: { $0.id == id }) else { return }
        var c = videoClips[i]
        let s = max(0, min(sourceStart, c.sourceDuration - VideoClip.minLength))
        let e = min(c.sourceDuration, max(sourceEnd, s + VideoClip.minLength))
        guard abs(s - c.sourceStart) > 0.001 || abs(e - c.sourceEnd) > 0.001 else { return }
        c.sourceStart = s
        c.sourceEnd = e
        var next = videoClips
        next[i] = c
        applyVideoTimelineEdit(next, toast: nil)
    }

    /// Moves a clip so it ends up at `position` in the new order.
    func moveVideoClip(_ id: UUID, to position: Int) {
        guard let i = videoClips.firstIndex(where: { $0.id == id }) else { return }
        var next = videoClips
        let c = next.remove(at: i)
        let at = min(max(0, position), next.count)
        guard at != i else { return }
        next.insert(c, at: at)
        applyVideoTimelineEdit(next, toast: "Đã đổi thứ tự clip")
    }

    func undoVideoTimelineEdit() {
        guard let last = videoTimelineUndo.popLast() else { return }
        audio.stopStack()
        if last.clips.isEmpty {
            let keepUndo = videoTimelineUndo
            clearVideo()
            videoTimelineUndo = keepUndo
            stack = last.stack
            showToast("Đã hoàn tác: timeline trống")
            return
        }
        videoClips = last.clips
        stack = last.stack
        if let sel = selectedVideoClipID, !videoClips.contains(where: { $0.id == sel }) { selectedVideoClipID = nil }
        rebuildVideoTimeline(at: min(audio.clock.stackTime, videoClips.totalDuration), analyzeAfter: 0.8)
        showToast("Đã hoàn tác thao tác dựng")
    }

    /// Commits a new clip list. SFX layers follow the footage they sat on (a layer whose footage was
    /// cut away is removed; layers past the end move with the end), then picture and analysis refresh.
    private func applyVideoTimelineEdit(_ next: [VideoClip], toast: String?) {
        guard !next.isEmpty else { return }
        audio.stopStack()
        let old = videoClips
        videoTimelineUndo.append((old, stack))
        if videoTimelineUndo.count > 50 { videoTimelineUndo.removeFirst() }

        let oldTotal = old.totalDuration
        let delta = next.totalDuration - oldTotal
        var dropped = 0
        var lanes: [StackLane] = []
        for var lane in stack {
            if lane.offset >= oldTotal - 0.0005 {
                lane.offset = max(0, lane.offset + delta)
            } else if let loc = old.sourceLocation(at: lane.offset),
                      let t = next.timelineTime(clipID: loc.clip.id, url: loc.clip.url, sourceTime: loc.sourceTime) {
                lane.offset = (t * 1000).rounded() / 1000
            } else {
                dropped += 1
                continue
            }
            lanes.append(lane)
        }
        videoClips = next
        if lanes != stack { stack = lanes }

        let playhead = min(audio.clock.stackTime, max(0, next.totalDuration - 0.05))
        rebuildVideoTimeline(at: playhead, analyzeAfter: 0.8)
        if var msg = toast {
            if dropped > 0 { msg += " · bỏ \(dropped) lớp SFX nằm trên đoạn đã cắt" }
            showToast(msg)
        } else if dropped > 0 {
            showToast("Bỏ \(dropped) lớp SFX nằm trên đoạn đã cắt")
        }
    }

    /// Rebuilds the composition for the current clips, reloads the player, then re-analyzes after a
    /// short pause (so a burst of trims analyzes once).
    private func rebuildVideoTimeline(at time: Double, analyzeAfter delay: Double,
                                      autoComposeSFX: Bool = false, reloadPlayer: Bool = true) {
        timelineBuildTask?.cancel()
        videoAnalyzeTask?.cancel()
        let clips = videoClips
        guard !clips.isEmpty else { return }
        videoURL = clips[0].url
        isAnalyzingVideo = true
        videoAnalyzeStatus = "Đang dựng lại timeline…"
        videoAnalyzeProgress = 0.02

        timelineBuildTask = Task {
            do {
                let built = try await VideoTimelineBuilder.build(clips)
                guard !Task.isCancelled else { return }
                self.timelineBuilt = built
                if reloadPlayer {
                    self.audio.loadVideo(asset: built.asset, videoComposition: built.videoComposition, at: time)
                }
                if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                guard !Task.isCancelled else { return }
                self.analyzeVideoTimeline(built, url: clips[0].url, autoComposeSFX: autoComposeSFX)
            } catch {
                guard !Task.isCancelled else { return }
                self.isAnalyzingVideo = false
                self.videoError = error.localizedDescription
            }
        }
    }

    private func analyzeVideoTimeline(_ built: VideoTimelineBuilder.Built, url: URL, autoComposeSFX: Bool) {
        videoAnalyzeTask?.cancel()
        let firstLoad = videoAnalysis == nil
        let asset = built.asset
        let small = built.smallVideoComposition(maxWidth: 384)
        let display: CGSize? = built.layout == nil ? nil : built.renderSize
        videoAnalyzeTask = Task {
            do {
                let res = try await Task.detached(priority: .userInitiated) {
                    try await VideoAnalyzer.analyze(asset: asset, url: url, videoComposition: small, displaySize: display) { msg, prog in
                        Task { @MainActor in
                            LibraryStore.current?.videoAnalyzeStatus = msg
                            LibraryStore.current?.videoAnalyzeProgress = prog
                        }
                    }
                }.value
                guard !Task.isCancelled else { return }
                self.videoAnalysis = res
                self.isAnalyzingVideo = false
                self.videoAnalyzeStatus = ""
                self.videoAnalyzeProgress = 1.0
                if firstLoad {
                    if let dk = res.detectedMusicKey, self.stack.isEmpty {
                        self.projectKey = dk
                    }
                    if let db = res.detectedMusicBPM, self.stack.isEmpty {
                        self.stackGridBPM = db
                    }
                    self.showToast("Đã nhận dạng video: \(res.shots.count) cảnh · \(res.cutTimes.count) điểm cắt")
                }
                if autoComposeSFX {
                    self.composeVideoSFX(autoplay: true)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.isAnalyzingVideo = false
                self.videoError = error.localizedDescription
            }
        }
    }

    func composeVideoSFX(autoplay: Bool = true) {
        guard videoURL != nil, !isComposing else { return }
        if !isScanning && composeCandidateItems.isEmpty {
            composeError = emptyComposeLibraryMessage
            return
        }
        isComposing = true
        composeError = nil

        let oaKey = Keychain.get("openai") ?? ""
        let dsKey = Keychain.get("deepseek") ?? ""
        let gmKey = Keychain.get("gemini") ?? ""

        var providers: [String] = []
        var missingKeyNotice: String? = nil
        switch aiEngine {
        case .offline:
            providers = []
        case .chatgpt:
            if !oaKey.isEmpty { providers = ["openai"] }
            else { missingKeyNotice = "Chưa có ChatGPT API key – đã dùng bộ quy tắc Video AI Offline." }
        case .claude:
            providers = ["claude"]
        case .deepseek:
            if !dsKey.isEmpty { providers = ["deepseek"] }
            else { missingKeyNotice = "Chưa có DeepSeek API key – đã dùng bộ quy tắc Video AI Offline." }
        case .gemini:
            if !gmKey.isEmpty { providers = ["gemini"] }
            else { missingKeyNotice = "Chưa có Gemini API key – đã dùng bộ quy tắc Video AI Offline." }
        case .auto:
            providers = activeProvidersInAutoOrder
        }

        composeStartedAt = Date()
        composeTask = Task {
            while isScanning || isAnalyzingVideo {
                composeStatus = isAnalyzingVideo ? "Đang chờ nhận dạng video xong…" : "Đang quét thư viện…"
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard let analysis = videoAnalysis else {
                composeError = videoError ?? "Chưa nhận dạng được video – hãy thử chọn lại file video"
                isComposing = false
                composeStatus = nil
                return
            }
            let lib = composeCandidateItems
            guard !lib.isEmpty else {
                composeError = emptyComposeLibraryMessage
                isComposing = false
                composeStatus = nil
                return
            }

            let req = VideoSFXRequest(
                analysis: analysis,
                mode: videoSFXMode,
                density: videoSFXDensity,
                hint: videoSFXHint,
                forcedKey: appendVideoSFXToExistingStack ? projectKey : nil,
                preferAddedLibraries: composeSourceMode != .addedOnly,
                seed: UInt64.random(in: 1...UInt64.max)
            )

            var got: Arrangement? = nil
            var errors: [String] = []

            for prov in providers {
                if Task.isCancelled || got != nil { break }
                if prov == "openai" {
                    let primary = openAIModel.isEmpty ? "gpt-5-mini" : openAIModel
                    var attempts = [primary]
                    for fb in ["gpt-5-mini", "gpt-4.1-mini", "gpt-4o-mini"] where !attempts.contains(fb) {
                        attempts.append(fb)
                    }
                    for (n, model) in attempts.enumerated() {
                        if Task.isCancelled { break }
                        composeStatus = (errors.isEmpty && n == 0)
                            ? "ChatGPT Vision (\(model)) đang xem khung hình & ghép SFX…"
                            : "Thử lại bằng ChatGPT (\(model))…"
                        let client = OpenAIClient(apiKey: oaKey, model: model, baseURL: openAIBaseURL)
                        do {
                            var r = try await VideoSFXComposer.composeWithOpenAI(req, items: lib, client: client)
                            QuotaMonitor.shared.record(model: model, kind: "video-sfx", ok: true, tokens: r.tokenUsage, error: nil)
                            openAIQuotaOk = true
                            if !errors.isEmpty {
                                r.notice = "\(errors.joined(separator: "; ")) → đã tự chuyển sang \(r.engine)."
                            }
                            got = r
                            break
                        } catch {
                            if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                            QuotaMonitor.shared.record(model: model, kind: "video-sfx", ok: false, tokens: nil, error: error)
                            if case .insufficientQuota = error as? OpenAIError {
                                openAIQuotaOk = false
                            }
                            errors.append("ChatGPT (\(model)): \(OpenAIError.describe(error))")
                            if !OpenAIError.isRetryableWithOtherModel(error) { break }
                        }
                    }
                } else if prov == "claude" {
                    got = await runClaudeAttempts(kind: "video-sfx", errors: &errors, status: { model, first in
                        first ? "Claude Vision (\(model)) đang xem khung hình & ghép SFX qua Claude Code…" : "Thử lại bằng Claude (\(model))…"
                    }) { client in
                        try await VideoSFXComposer.composeWithClaude(req, items: lib, client: client)
                    }
                } else if prov == "deepseek" {
                    let primary = deepSeekModel.isEmpty ? "deepseek-flash" : deepSeekModel
                    var attempts = [primary]
                    for fb in ["deepseek-flash", "deepseek-chat"] where !attempts.contains(fb) {
                        attempts.append(fb)
                    }
                    for (n, model) in attempts.enumerated() {
                        if Task.isCancelled { break }
                        composeStatus = (errors.isEmpty && n == 0)
                            ? "Đang phân tích cảnh video bằng DeepSeek (\(model))…"
                            : "Thử lại bằng DeepSeek (\(model))…"
                        let client = DeepSeekClient(apiKey: dsKey, model: model, baseURL: deepSeekBaseURL, thinking: n == 0 ? deepSeekThinking : false)
                        do {
                            var r = try await VideoSFXComposer.composeWithDeepSeek(req, items: lib, client: client)
                            QuotaMonitor.shared.record(model: model, kind: "video-sfx", ok: true, tokens: r.tokenUsage, error: nil)
                            if !errors.isEmpty {
                                r.notice = "\(errors.joined(separator: "; ")) → đã tự chuyển sang \(r.engine)."
                            }
                            got = r
                            break
                        } catch {
                            if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                            QuotaMonitor.shared.record(model: model, kind: "video-sfx", ok: false, tokens: nil, error: error)
                            if case .insufficientBalance = error as? DeepSeekError {
                                deepSeekBalance = DeepSeekBalance(isAvailable: false, formatted: deepSeekBalance?.formatted ?? "$0.00")
                            }
                            errors.append("DeepSeek (\(model)): \(DeepSeekError.describe(error))")
                            if !DeepSeekError.isRetryableWithOtherDeepSeekModel(error) { break }
                        }
                    }
                } else if prov == "gemini" {
                    if geminiModel.isEmpty { await verifyGemini() }
                    let primary = geminiModel.isEmpty ? "gemini-flash-latest" : geminiModel
                    let fallback = GeminiClient.pickBest(geminiModels.filter { !QuotaMonitor.shared.deadModels.contains($0) && $0 != primary })
                    var attempts = [primary]
                    if let f = fallback { attempts.append(f) }
                    for (n, model) in attempts.enumerated() {
                        if Task.isCancelled { break }
                        composeStatus = (errors.isEmpty && n == 0)
                            ? "Gemini Vision (\(model)) đang xem khung hình & ghép SFX…"
                            : "Thử lại bằng \(model)…"
                        let client = GeminiClient(apiKey: gmKey, model: model)
                        do {
                            var r = try await VideoSFXComposer.composeWithGemini(req, items: lib, client: client)
                            QuotaMonitor.shared.record(model: model, kind: "video-sfx", ok: true, tokens: r.tokenUsage, error: nil)
                            if !errors.isEmpty {
                                r.notice = "\(errors.joined(separator: "; ")) → đã tự chuyển sang \(r.engine)."
                            }
                            got = r
                            break
                        } catch {
                            if Task.isCancelled || (error as? URLError)?.code == .cancelled { break }
                            QuotaMonitor.shared.record(model: model, kind: "video-sfx", ok: false, tokens: nil, error: error)
                            errors.append("\(model): \(GeminiError.describe(error))")
                            if !GeminiError.isRetryableWithOtherModel(error) { break }
                        }
                    }
                }
            }

            if Task.isCancelled {
                isComposing = false
                composeStatus = nil
                return
            }

            var result: Arrangement
            if let g = got {
                result = g
            } else {
                composeStatus = "Đang ghép SFX theo điểm cắt & chuyển động video…"
                result = await Task.detached { VideoSFXComposer.composeOffline(req, items: lib) }.value
                if !errors.isEmpty {
                    result.notice = "AI lỗi (\(errors.joined(separator: "; "))) – đã dùng Video AI Offline."
                } else if let m = missingKeyNotice {
                    result.notice = m
                }
            }

            // Record what each layer is anchored to and how it ranks, for the "AI giải thích" window.
            result.lanes = LaneExplainer.annotate(result.lanes, analysis: analysis, items: lib, key: result.key,
                                                  engine: result.engine, preferUser: composeSourceMode != .addedOnly)

            audio.stopStack()
            previousStack = stack
            if appendVideoSFXToExistingStack && !stack.isEmpty {
                stack = (stack + result.lanes).sorted { $0.offset < $1.offset }
            } else {
                projectKey = result.key
                stackGridBPM = result.bpm
                stack = result.lanes
            }
            lastVideoArrangement = result
            lastArrangement = result
            isComposing = false
            composeStatus = nil
            showToast("Đã ghép \(result.lanes.count) lớp SFX vào video")
            if autoplay { playStack(from: 0) }
        }
    }

    func exportVideoWithSFX() {
        guard let vURL = videoURL else { showToast("Chưa có video để xuất"); return }
        let lanes = stackMixLanes()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        let baseName = vURL.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(baseName)_SFX.mp4"
        panel.message = "Xuất video đã ghép toàn bộ các lớp SFX & nhạc trong Stack (MP4 / MOV chất lượng cao)"
        guard panel.runModal() == .OK, let outURL = panel.url else { return }

        let origVol = audio.videoVolume
        let origMuted = audio.videoMuted
        isExporting = true
        exportProgress = 0
        Task {
            do {
                let built = try await VideoTimelineBuilder.build(self.videoClips)
                try await VideoExporter.export(
                    videoAsset: built.asset,
                    videoComposition: built.videoComposition,
                    lanes: lanes,
                    originalVideoVolume: origVol,
                    muteOriginalVideo: origMuted,
                    to: outURL
                ) { p in
                    Task { @MainActor in LibraryStore.current?.exportProgress = p }
                }
                self.isExporting = false
                self.showToast("Đã xuất video \(outURL.lastPathComponent)")
                NSWorkspace.shared.activateFileViewerSelecting([outURL])
            } catch {
                self.isExporting = false
                self.showToast("Lỗi xuất video: \(error.localizedDescription)")
            }
        }
    }

    func exportFCPXML() {
        let clips: [FCPXMLExporter.Clip] = stack.filter { !$0.muted }.compactMap { lane in
            guard let (it, r) = resolved(lane: lane) else { return nil }
            let len = lane.effectiveLength(fileDuration: it.duration)
            return FCPXMLExporter.Clip(url: r.url, name: it.name, offset: lane.offset, length: len,
                                       fileDuration: it.duration, volume: lane.volume,
                                       fadeIn: lane.fadeIn ?? 0, fadeOut: lane.fadeOut ?? 0)
        }
        guard !clips.isEmpty || videoURL != nil else { showToast("Stack đang trống"); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "fcpxml") ?? .xml]
        let stem = videoURL?.deletingPathExtension().lastPathComponent ?? "Stack_\(projectKey.shortName)_\(stackGridBPM)bpm"
        panel.nameFieldStringValue = "\(stem)_SFX.fcpxml"
        panel.message = "Xuất sang FCPXML (Final Cut Pro / DaVinci Resolve) – gồm cả video (nếu có) và từng lớp SFX trên timeline"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let videoSpine: FCPXMLExporter.VideoSpine? = {
            guard let vu = videoURL, let va = videoAnalysis else { return nil }
            let segs = videoClips.isEmpty
                ? [FCPXMLExporter.VideoSpine.Segment(url: vu, sourceStart: 0, length: va.duration, sourceDuration: va.duration)]
                : videoClips.map { FCPXMLExporter.VideoSpine.Segment(url: $0.url, sourceStart: $0.sourceStart, length: $0.length, sourceDuration: $0.sourceDuration) }
            return FCPXMLExporter.VideoSpine(
                segments: segs, width: va.width, height: va.height,
                fps: va.fps, hasAudio: va.hasAudio,
                volume: audio.videoMuted ? 0 : audio.videoVolume
            )
        }()
        let xml = FCPXMLExporter.build(projectName: "TNDP x FCXPVN x Multiplysound \(stem)", clips: clips, bpm: stackGridBPM, video: videoSpine)
        do {
            try xml.write(to: url, atomically: true, encoding: .utf8)
            showToast("Đã xuất \(url.lastPathComponent) (\(clips.count) lớp)")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            showToast("Lỗi xuất FCPXML: \(error.localizedDescription)")
        }
    }

    func exportStack() {
        let lanes = stackMixLanes()
        guard !lanes.isEmpty else { showToast("Stack đang trống"); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "Stack_\(projectKey.shortName)_\(stackGridBPM)bpm.wav"
        panel.message = "Xuất bản mix của Stack (WAV 24-bit / 48 kHz, có limiter chống vỡ tiếng)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isExporting = true
        exportProgress = 0
        Task.detached(priority: .userInitiated) {
            do {
                try AudioManager.renderMix(lanes: lanes, to: url) { p in
                    Task { @MainActor in self.exportProgress = p }
                }
                await MainActor.run {
                    self.isExporting = false
                    self.showToast("Đã xuất \(url.lastPathComponent)")
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.showToast("Lỗi xuất: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: Files

    func revealInFinder(_ item: SoundItem) {
        NSWorkspace.shared.activateFileViewerSelecting([resolved(item).url])
    }

    func copyPath(_ item: SoundItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(resolved(item).url.path, forType: .string)
        showToast("Đã copy đường dẫn")
    }

    func copyFileToPasteboard(_ item: SoundItem) {
        let u = resolved(item).url as NSURL
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([u])
        showToast("Đã copy file – dán (⌘V) vào Finder hoặc phần mềm dựng")
    }

    private func pickFolder(_ message: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Chọn"
        p.message = message
        return p.runModal() == .OK ? p.url : nil
    }

    func exportCurrent(_ item: SoundItem) {
        guard let dir = pickFolder("Sao chép file (đúng tông hiện tại) tới thư mục…") else { return }
        let src = resolved(item).url
        copy(src, into: dir)
        showToast("Đã sao chép \(src.lastPathComponent)")
        NSWorkspace.shared.activateFileViewerSelecting([dir.appendingPathComponent(src.lastPathComponent)])
    }

    func exportAllKeys(_ item: SoundItem) {
        guard let dir = pickFolder("Xuất cả 12 tông của “\(item.name)” tới thư mục…") else { return }
        let sub = dir.appendingPathComponent(item.name.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let urls = item.hasKeys ? item.availableRoots.compactMap { item.variants[$0] } : [item.anyURL]
        for u in urls { copy(u, into: sub) }
        showToast("Đã xuất \(urls.count) file")
        NSWorkspace.shared.activateFileViewerSelecting([sub])
    }

    func exportFavorites() {
        let favs = items.filter { favorites.contains($0.id) }
        guard !favs.isEmpty else { showToast("Chưa có mục yêu thích"); return }
        guard let dir = pickFolder("Xuất toàn bộ Yêu thích theo tông \(projectKey.name) tới…") else { return }
        let sub = dir.appendingPathComponent("TNDP x FCXPVN x Multiplysound Favorites (\(projectKey.shortName))", isDirectory: true)
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        for it in favs { copy(resolved(it).url, into: sub) }
        showToast("Đã xuất \(favs.count) file yêu thích")
        NSWorkspace.shared.activateFileViewerSelecting([sub])
    }

    private func copy(_ src: URL, into dir: URL) {
        let dst = dir.appendingPathComponent(src.lastPathComponent)
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
        try? fm.copyItem(at: src, to: dst)
    }

    // MARK: Reference

    func openReferencePanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio, .mpeg4Audio, .mp3, .wav, .aiff, .movie, .mpeg4Movie, .quickTimeMovie]
        p.allowsMultipleSelection = false
        p.message = "Chọn bài nhạc nền (hoặc video) để dò tông & BPM"
        if p.runModal() == .OK, let u = p.url { loadReference(u) }
    }

    func loadReference(_ url: URL) {
        audio.loadReference(url: url, autoplay: true)
        referenceAnalysis = nil
        analysisError = nil
        isAnalyzing = true
        Task.detached(priority: .userInitiated) {
            do {
                let res = try KeyDetector.analyze(url: url)
                await MainActor.run {
                    self.referenceAnalysis = res
                    self.isAnalyzing = false
                    if self.autoApplyDetectedKey {
                        self.projectKey = res.key
                        self.showToast("Đã đặt tông dự án: \(res.key.name)")
                    }
                }
            } catch {
                await MainActor.run {
                    self.isAnalyzing = false
                    self.analysisError = "Không đọc/dò được file này"
                }
            }
        }
    }

    func clearReference() {
        audio.clearReference()
        referenceAnalysis = nil
        analysisError = nil
    }

    // MARK: Toast

    func showToast(_ s: String) {
        toast = s
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { self.toast = nil }
        }
    }
}
