import SwiftUI
import AppKit

@main
struct ScoreStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = LibraryStore()
    @StateObject private var audio = AudioManager.shared

    init() {
        LegacySettings.importIfNeeded()
        SelfTest.runIfRequested()
    }

    var body: some Scene {
        WindowGroup("ToneCut") {
            ContentView()
                .environmentObject(store)
                .environmentObject(audio)
                .environmentObject(audio.clock)
                .frame(minWidth: 860, minHeight: 580)
        }
        .defaultSize(width: 1440, height: 900)
        .windowToolbarStyle(.unified)
        .commands { AppCommands(store: store, audio: audio) }

        Settings {
            SettingsView()
                .environmentObject(store)
        }
    }
}

/// The app used to ship under another bundle identifier. macOS keys preferences by identifier, so
/// copy the old ones (library folders, favourites, options) over on the first launch.
enum LegacySettings {
    private static let oldIdentifier = "com.tainguyen.scorestudio"
    private static let doneKey = "importedLegacySettings"

    static func importIfNeeded() {
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleIdentifier != oldIdentifier,
              !defaults.bool(forKey: doneKey) else { return }
        for (key, value) in defaults.persistentDomain(forName: oldIdentifier) ?? [:]
        where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: doneKey)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let out = args[i + 1]
            LibraryStore.suspendPersistence = true
            let scenario = args.firstIndex(of: "--scenario").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "list"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                MainActor.assumeIsolated { Snapshot.prepare(scenario) }
            }
            let delay: Double = scenario == "video" ? 8.5 : 7.0
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { Snapshot.capture(to: out) }
                exit(0)
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
enum Snapshot {
    static func prepare(_ scenario: String) {
        guard let store = LibraryStore.current else { return }
        AudioManager.shared.previewVolume = 0
        let args = CommandLine.arguments
        let size = args.firstIndex(of: "--size").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }?
            .split(separator: "x").compactMap { Double($0) }
        let w = size?.count == 2 ? size![0] : 1500, h = size?.count == 2 ? size![1] : 900
        NSApp.windows.first { $0.isVisible }?.setContentSize(NSSize(width: w, height: h))
        switch scenario {
        case "aiedit":
            store.showInspector = false
            store.selection = .aiEdit
        case "composer":
            store.showInspector = false
            store.selection = .composer
            store.compose(prompt: "Intro 30 giây cho video hành động, kịch tính, có khoảng trầm lắng ở giữa rồi bùng nổ ở cuối, kết bằng một cú hit để hiện logo.",
                          duration: nil, forcedKey: nil, forcedBPM: nil, autoplay: false)
        case "video":
            store.showInspector = false
            store.selection = .videoSFX
            let args = CommandLine.arguments
            let vidPath = args.firstIndex(of: "--demo-video").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "/tmp/sfx_demo.mp4"
            let url = URL(fileURLWithPath: vidPath)
            if FileManager.default.fileExists(atPath: url.path) {
                store.videoSFXMode = .sfxAndAmbience
                store.videoSFXDensity = .cinematic
                store.loadVideo(url, switchToStudio: true, autoComposeSFX: false)
                Task { @MainActor in
                    while store.isAnalyzingVideo {
                        try? await Task.sleep(nanoseconds: 150_000_000)
                    }
                    if let va = store.videoAnalysis {
                        let req = VideoSFXRequest(analysis: va, mode: .sfxAndAmbience, density: .cinematic,
                                                  hint: "Nhấn mạnh chuyển cảnh nhanh và cú hit hiện logo cuối",
                                                  forcedKey: nil, preferAddedLibraries: true, seed: 42)
                        let arr = VideoSFXComposer.composeOffline(req, items: store.items)
                        store.applyArrangement(arr)
                        store.lastVideoArrangement = arr
                        if let firstItem = arr.lanes.first?.itemID { store.selectedItemID = firstItem }
                        AudioManager.shared.seekVideo(to: min(5.2, va.duration * 0.45))
                    }
                }
            }
        case "stack":
            let named = ["Cloud Light", "Cello 1", "Piano Pattern", "War Drums", "Sharp Ascent", "Boom & Brass"]
                .compactMap { name in store.items.first { $0.name == name } }
            let chosen: [SoundItem]
            if named.count >= 4 {
                chosen = named
            } else {
                var byCat: [String] = []
                var varied: [SoundItem] = []
                for it in store.items where varied.count < 6 {
                    if !byCat.contains(it.category) {
                        byCat.append(it.category)
                        varied.append(it)
                    }
                }
                for it in store.items where varied.count < 6 && !varied.contains(it) {
                    varied.append(it)
                }
                chosen = varied
            }
            store.stack = chosen.enumerated().map { i, it in
                StackLane(itemID: it.id, offset: Double(i) * 2.4, volume: 0.82, fadeIn: i == 0 ? 1.2 : 0.2, fadeOut: 1.5)
            }
            store.selection = .stack
            store.selectedItemID = store.stack.first?.itemID
        case "category":
            if let c = store.categories.first(where: { $0.name.contains("Hits") }) { store.selection = .category(c.id) }
            store.selectedItemID = store.filteredItems.first?.id
        default:
            store.selection = .all
            store.selectedItemID = (store.items.first(where: { $0.name == "Cello 1" })
                ?? store.items.first(where: { $0.hasKeys })
                ?? store.items.first)?.id
        }
    }

    static func capture(to path: String) {
        guard let win = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = win.contentView?.superview ?? win.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

struct AppCommands: Commands {
    @ObservedObject var store: LibraryStore
    @ObservedObject var audio: AudioManager

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Kiểm tra cập nhật…") {
                AppUpdater.shared.showUpdateSheet = true
                if AppUpdater.shared.hasConfiguredFeed {
                    Task { await AppUpdater.shared.checkForUpdates(silent: false) }
                }
            }
        }
        CommandGroup(after: .newItem) {
            Button("Chọn thư mục thư viện…") { store.chooseLibraryFolder() }
                .keyboardShortcut("o", modifiers: [.command])
            Button("Mở Video để ghép AI SFX…") { store.openVideoPanel() }
                .keyboardShortcut("o", modifiers: [.command, .control])
            Button("Mở bài nhạc tham chiếu…") { store.openReferencePanel() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Quét lại thư viện") { store.rescan() }
                .keyboardShortcut("r", modifiers: [.command])
            Divider()
            Button("Xuất Video kèm SFX…") { store.exportVideoWithSFX() }
                .keyboardShortcut("e", modifiers: [.command, .control])
                .disabled(store.videoURL == nil)
            Button("Xuất Stack ra WAV…") { store.exportStack() }
                .keyboardShortcut("e", modifiers: [.command])
            Button("Xuất Stack ra FCPXML…") { store.exportFCPXML() }
                .keyboardShortcut("e", modifiers: [.command, .option])
            Button("Thêm thư mục vào Kho của tôi…") { store.addPersonalFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Xuất toàn bộ Yêu thích…") { store.exportFavorites() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandMenu("Phát") {
            Button("Phát / Dừng âm đang chọn") { store.togglePlaySelected() }
                .keyboardShortcut(.return, modifiers: [.command])
            Button("Dừng tất cả") { audio.stopAll() }
                .keyboardShortcut(".", modifiers: [.command])
            Toggle("Lặp khi nghe thử", isOn: $audio.loopPreview)
                .keyboardShortcut("l", modifiers: [.command])
            Toggle("Tự phát khi chọn", isOn: $store.autoPlayOnSelect)
            Divider()
            Button("Phát / Dừng bài tham chiếu") { audio.toggleReference() }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button(audio.isStackPlaying ? "Dừng Stack" : "Phát Stack") {
                if audio.isStackPlaying { audio.stopStack() } else { store.playStack() }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
        }
        CommandMenu("Tông") {
            Button("Lên nửa cung") { store.transposeProject(1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Xuống nửa cung") { store.transposeProject(-1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Đổi Major ⇄ Minor") { store.toggleProjectMode() }
                .keyboardShortcut("m", modifiers: [.command, .option])
            Button("Chuyển sang tông tương đối (\(store.projectKey.relative.shortName))") {
                store.projectKey = store.projectKey.relative
            }
            .keyboardShortcut("k", modifiers: [.command, .option])
            Toggle("Khớp tông tương đối cho âm Major/Minor", isOn: $store.relativeMatch)
        }
        CommandMenu("Âm thanh") {
            Button("Yêu thích / Bỏ yêu thích") {
                if let it = store.selectedItem { store.toggleFavorite(it) }
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            Button("Thêm vào Stack") {
                if let it = store.selectedItem { store.addToStack(it) }
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            Button("Copy file (dán vào Finder/Premiere)") {
                if let it = store.selectedItem { store.copyFileToPasteboard(it) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Hiện trong Finder") {
                if let it = store.selectedItem { store.revealInFinder(it) }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            Button("Kiểm tra sức khoẻ thư viện…") { store.showDoctor = true }
        }
        CommandGroup(after: .sidebar) {
            Button(store.showInspector ? "Ẩn bảng chi tiết" : "Hiện bảng chi tiết") { store.showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
