import Foundation
import AppKit
import CryptoKit

// MARK: - Bundled Update Configuration

struct BundledUpdateConfig: Codable {
    var version: String = "1.2.0"
    var build: Int = 12
    var github_repo: String = ""
    var manifest_url: String = ""
    var remote_config_url: String = ""

    static func load() -> BundledUpdateConfig {
        if let url = Bundle.main.url(forResource: "update_config", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let cfg = try? JSONDecoder().decode(BundledUpdateConfig.self, from: data) {
            return cfg
        }
        return BundledUpdateConfig()
    }
}

// MARK: - Semantic Versioning Helper

struct SemVer: Comparable, CustomStringConvertible {
    let parts: [Int]
    let raw: String

    init(_ rawString: String) {
        var cleaned = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("v") { cleaned.removeFirst() }
        if let dash = cleaned.firstIndex(of: "-") { cleaned = String(cleaned[..<dash]) }
        self.raw = cleaned
        self.parts = cleaned.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    }

    var description: String { raw.isEmpty ? "1.0.0" : raw }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        let n = max(lhs.parts.count, rhs.parts.count)
        for i in 0..<n {
            let a = i < lhs.parts.count ? lhs.parts[i] : 0
            let b = i < rhs.parts.count ? rhs.parts[i] : 0
            if a != b { return a < b }
        }
        return false
    }

    static func == (lhs: SemVer, rhs: SemVer) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

// MARK: - Solution 3: Hot Remote Config (OTA AI Models, Presets, Prompts & SFX Rules without App Restart)

struct RemotePreset: Codable, Hashable, Identifiable {
    var id: String { title }
    var icon: String
    var title: String
    var prompt: String
}

struct RemoteSFXRule: Codable, Hashable {
    var category: String
    var keywords: [String]
}

struct RemoteRecommendedModels: Codable, Hashable {
    var openai_default: String?
    var openai_models: [String]?
    var deepseek_default: String?
    var deepseek_models: [String]?
    var gemini_models: [String]?
}

struct RemoteConfig: Codable, Hashable {
    var config_version: Int = 1
    var updated_at: String? = nil
    var announcement: String? = nil
    var recommended_models: RemoteRecommendedModels? = nil
    var extra_composer_presets: [RemotePreset]? = nil
    var extra_sfx_rules: [RemoteSFXRule]? = nil
    var composer_system_append: String? = nil
    var video_sfx_system_append: String? = nil
}

final class RemoteConfigStore: @unchecked Sendable {
    static let shared = RemoteConfigStore()

    private let lock = NSLock()
    private var _current: RemoteConfig

    var current: RemoteConfig {
        lock.lock()
        defer { lock.unlock() }
        return _current
    }

    private static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ScoreStudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("remote_config_cache.json")
    }

    private init() {
        if let d = try? Data(contentsOf: Self.cacheURL),
           let c = try? JSONDecoder().decode(RemoteConfig.self, from: d) {
            _current = c
        } else if let bundled = Bundle.main.url(forResource: "remote_config", withExtension: "json"),
                  let d = try? Data(contentsOf: bundled),
                  let c = try? JSONDecoder().decode(RemoteConfig.self, from: d) {
            _current = c
        } else {
            _current = RemoteConfig()
        }
    }

    func apply(_ cfg: RemoteConfig, persist: Bool = true) {
        lock.lock()
        _current = cfg
        lock.unlock()
        if persist, !LibraryStore.suspendPersistence,
           let d = try? JSONEncoder().encode(cfg) {
            try? d.write(to: Self.cacheURL, options: [.atomic])
        }
    }
}

// MARK: - Solution 1: OTA In-App Auto-Updater (GitHub Releases + Custom version.json + Local ZIP)

struct ReleaseManifest: Codable, Identifiable, Equatable {
    var id: String { "\(version)-\(build ?? 0)" }
    var version: String
    var build: Int?
    var published_at: String?
    var notes: String?
    var zip_url: String
    var sha256: String?
    var size_bytes: Int64?
    var remote_config_url: String?
}

@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate(Date)
        case updateAvailable(ReleaseManifest)
        case downloading(Double)
        case verifying
        case extracting
        case installing
        case failed(String)
    }

    private let defaults: UserDefaults = LibraryStore.suspendPersistence
        ? (UserDefaults(suiteName: "scorestudio.snapshot") ?? .standard) : .standard
    private let bundled = BundledUpdateConfig.load()

    @Published var phase: Phase = .idle
    @Published var availableRelease: ReleaseManifest? = nil
    @Published var showUpdateSheet: Bool = false
    @Published var remoteConfig: RemoteConfig = RemoteConfigStore.shared.current
    @Published var lastConfigSyncDate: Date? = nil
    @Published var configSyncStatus: String? = nil

    /// User-configurable or pre-bundled GitHub repo (`owner/repo` or full GitHub URL)
    @Published var githubRepo: String {
        didSet { defaults.set(githubRepo, forKey: "updaterGithubRepo") }
    }
    /// Optional direct URL to `version.json` (HTTPS or `file://` for private hosting / LAN)
    @Published var customManifestURL: String {
        didSet { defaults.set(customManifestURL, forKey: "updaterManifestURL") }
    }
    /// Optional direct URL to `remote_config.json`
    @Published var customRemoteConfigURL: String {
        didSet { defaults.set(customRemoteConfigURL, forKey: "updaterRemoteConfigURL") }
    }
    @Published var autoCheckOnLaunch: Bool {
        didSet { defaults.set(autoCheckOnLaunch, forKey: "updaterAutoCheck") }
    }
    @Published var skippedVersion: String {
        didSet { defaults.set(skippedVersion, forKey: "updaterSkippedVersion") }
    }
    @Published var announcementDismissed: String {
        didSet { defaults.set(announcementDismissed, forKey: "updaterDismissedAnnouncement") }
    }

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? bundled.version
    }

    var currentBuild: Int {
        if let s = Bundle.main.infoDictionary?["CFBundleVersion"] as? String, let n = Int(s) { return n }
        return bundled.build
    }

    var hasConfiguredFeed: Bool {
        !normalizedGithubSlug.isEmpty || !customManifestURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasConfiguredRemoteConfig: Bool {
        !customRemoteConfigURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !normalizedGithubSlug.isEmpty
    }

    /// Extracts `owner/repo` whether the user enters `owner/repo` or `https://github.com/owner/repo/...`
    var normalizedGithubSlug: String {
        var s = githubRepo.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = bundled.github_repo.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !s.isEmpty else { return "" }
        s = s.replacingOccurrences(of: "https://github.com/", with: "")
            .replacingOccurrences(of: "http://github.com/", with: "")
            .replacingOccurrences(of: ".git", with: "")
        let comps = s.split(separator: "/").map(String.init)
        guard comps.count >= 2 else { return "" }
        return "\(comps[0])/\(comps[1])"
    }

    var effectiveManifestURL: URL? {
        let custom = customManifestURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = custom.isEmpty ? bundled.manifest_url.trimmingCharacters(in: .whitespacesAndNewlines) : custom
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("/") { return URL(fileURLWithPath: raw) }
        return URL(string: raw)
    }

    var effectiveRemoteConfigURL: URL? {
        let custom = customRemoteConfigURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = custom.isEmpty ? bundled.remote_config_url.trimmingCharacters(in: .whitespacesAndNewlines) : custom
        if !raw.isEmpty {
            if raw.hasPrefix("/") { return URL(fileURLWithPath: raw) }
            return URL(string: raw)
        }
        let slug = normalizedGithubSlug
        if !slug.isEmpty {
            return URL(string: "https://raw.githubusercontent.com/\(slug)/main/remote_config.json")
        }
        return nil
    }

    private init() {
        let savedRepo = defaults.string(forKey: "updaterGithubRepo") ?? ""
        githubRepo = savedRepo.isEmpty ? bundled.github_repo : savedRepo
        let savedManifest = defaults.string(forKey: "updaterManifestURL") ?? ""
        customManifestURL = savedManifest.isEmpty ? bundled.manifest_url : savedManifest
        let savedRC = defaults.string(forKey: "updaterRemoteConfigURL") ?? ""
        customRemoteConfigURL = savedRC.isEmpty ? bundled.remote_config_url : savedRC
        autoCheckOnLaunch = defaults.object(forKey: "updaterAutoCheck") as? Bool ?? true
        skippedVersion = defaults.string(forKey: "updaterSkippedVersion") ?? ""
        announcementDismissed = defaults.string(forKey: "updaterDismissedAnnouncement") ?? ""

        if !LibraryStore.suspendPersistence {
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await self.refreshRemoteConfig(silent: true)
                if self.autoCheckOnLaunch && self.hasConfiguredFeed {
                    await self.checkForUpdates(silent: true)
                }
            }
        }
    }

    // MARK: - Solution 3: Sync Remote Config

    func refreshRemoteConfig(silent: Bool = false) async {
        guard let url = effectiveRemoteConfigURL else {
            if !silent { configSyncStatus = "Chưa cấu hình nguồn Remote Config (nhập GitHub repo hoặc URL JSON)" }
            return
        }
        if !silent { configSyncStatus = "Đang đồng bộ cấu hình mới…" }
        do {
            let data = try await Self.fetchData(from: url, timeout: 15)
            let cfg = try JSONDecoder().decode(RemoteConfig.self, from: data)
            RemoteConfigStore.shared.apply(cfg, persist: true)
            remoteConfig = cfg
            lastConfigSyncDate = Date()
            applyRemoteModelsToLibraryStore(cfg)
            configSyncStatus = "✓ Đã cập nhật cấu hình đám mây (v\(cfg.config_version))"
        } catch {
            if !silent {
                configSyncStatus = "⚠ Không tải được cấu hình mới: \(error.localizedDescription)"
            }
        }
    }

    private func applyRemoteModelsToLibraryStore(_ cfg: RemoteConfig) {
        guard let store = LibraryStore.current, let rec = cfg.recommended_models else { return }
        if let oa = rec.openai_models, !oa.isEmpty {
            for m in oa.reversed() where !store.openAIModels.contains(m) {
                store.openAIModels.insert(m, at: 0)
            }
        }
        if let ds = rec.deepseek_models, !ds.isEmpty {
            for m in ds.reversed() where !store.deepSeekModels.contains(m) {
                store.deepSeekModels.insert(m, at: 0)
            }
        }
        if let gm = rec.gemini_models, !gm.isEmpty {
            for m in gm.reversed() where !store.geminiModels.contains(m) {
                store.geminiModels.insert(m, at: 0)
            }
        }
    }

    // MARK: - Solution 1: Check for App Updates

    func isNewer(_ manifest: ReleaseManifest) -> Bool {
        let remoteVer = SemVer(manifest.version)
        let localVer = SemVer(currentVersion)
        if remoteVer != localVer { return remoteVer > localVer }
        if let rb = manifest.build { return rb > currentBuild }
        return false
    }

    func checkForUpdates(silent: Bool = false) async {
        guard hasConfiguredFeed else {
            if !silent {
                phase = .failed("Chưa điền nguồn cập nhật (GitHub Repo hoặc URL version.json). Hãy nhập ở mục Nguồn cập nhật bên dưới.")
                showUpdateSheet = true
            }
            return
        }
        phase = .checking
        do {
            let manifest = try await fetchLatestManifest()
            // If manifest also specifies a remote_config_url, sync it right away!
            if let rcStr = manifest.remote_config_url, let rcURL = URL(string: rcStr),
               let rcData = try? await Self.fetchData(from: rcURL, timeout: 12),
               let cfg = try? JSONDecoder().decode(RemoteConfig.self, from: rcData) {
                RemoteConfigStore.shared.apply(cfg, persist: true)
                remoteConfig = cfg
                lastConfigSyncDate = Date()
                applyRemoteModelsToLibraryStore(cfg)
            }

            if isNewer(manifest) {
                availableRelease = manifest
                phase = .updateAvailable(manifest)
                if !silent || manifest.version != skippedVersion {
                    if !silent { showUpdateSheet = true }
                }
            } else {
                availableRelease = nil
                phase = .upToDate(Date())
                if !silent {
                    LibraryStore.current?.showToast("Bạn đang dùng phiên bản mới nhất (v\(currentVersion))")
                }
            }
        } catch {
            if !silent {
                phase = .failed("Không kiểm tra được bản cập nhật: \(error.localizedDescription)")
            } else {
                phase = .idle
            }
        }
    }

    private func fetchLatestManifest() async throws -> ReleaseManifest {
        // 1. Direct manifest URL takes priority if configured
        if let url = effectiveManifestURL {
            let data = try await Self.fetchData(from: url, timeout: 20)
            var manifest = try JSONDecoder().decode(ReleaseManifest.self, from: data)
            // Resolve relative zip_url against manifest URL if needed
            if !manifest.zip_url.contains("://") && !manifest.zip_url.hasPrefix("/") {
                manifest.zip_url = url.deletingLastPathComponent().appendingPathComponent(manifest.zip_url).absoluteString
            }
            return manifest
        }

        // 2. Otherwise query GitHub Releases API (`GET /repos/<owner>/<repo>/releases/latest`)
        let slug = normalizedGithubSlug
        guard !slug.isEmpty, let apiURL = URL(string: "https://api.github.com/repos/\(slug)/releases/latest") else {
            throw NSError(domain: "Updater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Nguồn GitHub Repo không hợp lệ"])
        }
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("ScoreStudio-Updater/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            if code == 404 {
                throw NSError(domain: "Updater", code: 404, userInfo: [NSLocalizedDescriptionKey: "Chưa có bản Release nào trên GitHub repo \(slug)"])
            }
            throw NSError(domain: "Updater", code: code, userInfo: [NSLocalizedDescriptionKey: "GitHub API trả về mã \(code)"])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Updater", code: 2, userInfo: [NSLocalizedDescriptionKey: "Dữ liệu GitHub Release không hợp lệ"])
        }

        let assets = (json["assets"] as? [[String: Any]]) ?? []
        // If release includes a `version.json` asset, parse it directly for exact build & sha256!
        if let verAsset = assets.first(where: { ($0["name"] as? String)?.lowercased() == "version.json" }),
           let dl = verAsset["browser_download_url"] as? String,
           let dlURL = URL(string: dl),
           let vData = try? await Self.fetchData(from: dlURL, timeout: 15),
           var parsed = try? JSONDecoder().decode(ReleaseManifest.self, from: vData) {
            if (parsed.notes ?? "").isEmpty, let body = json["body"] as? String, !body.isEmpty {
                parsed.notes = body
            }
            return parsed
        }

        // Otherwise build ReleaseManifest directly from GitHub Release fields & `.zip` asset
        let tag = (json["tag_name"] as? String) ?? "1.0.0"
        let cleanVer = tag.lowercased().hasPrefix("v") ? String(tag.dropFirst()) : tag
        let body = (json["body"] as? String) ?? ""
        let pubDate = (json["published_at"] as? String).map { String($0.prefix(10)) }

        guard let zipAsset = assets.first(where: {
            let n = ($0["name"] as? String)?.lowercased() ?? ""
            return n.hasSuffix(".zip") && (n.contains("tndp") || n.contains("fcxp") || n.contains("multiply") || n.contains("macos") || n.contains("app") || assets.count == 1)
        }) ?? assets.first(where: { (($0["name"] as? String)?.lowercased() ?? "").hasSuffix(".zip") }),
              let zipURL = zipAsset["browser_download_url"] as? String else {
            throw NSError(domain: "Updater", code: 3, userInfo: [NSLocalizedDescriptionKey: "Release v\(cleanVer) chưa đính kèm file .zip cài đặt"])
        }

        var sha: String? = nil
        if let digest = zipAsset["digest"] as? String, digest.lowercased().hasPrefix("sha256:") {
            sha = String(digest.dropFirst("sha256:".count))
        } else if let r = body.range(of: #"[A-Fa-f0-9]{64}"#, options: .regularExpression) {
            sha = String(body[r]).lowercased()
        }
        let size = (zipAsset["size"] as? NSNumber)?.int64Value
        let rcAssetURL = assets.first(where: { ($0["name"] as? String)?.lowercased() == "remote_config.json" })?["browser_download_url"] as? String

        return ReleaseManifest(
            version: cleanVer,
            build: nil,
            published_at: pubDate,
            notes: body,
            zip_url: zipURL,
            sha256: sha,
            size_bytes: size,
            remote_config_url: rcAssetURL
        )
    }

    // MARK: - Download, Verify SHA-256, Extract & Atomic Swap + Relaunch

    func installAvailableUpdate() async {
        guard let rel = availableRelease else { return }
        await downloadAndInstall(manifest: rel)
    }

    /// Offline / local `.zip` update option: user picks a downloaded `.zip` and app upgrades itself in-place!
    func chooseAndInstallLocalZip() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip, .archive]
        panel.allowsMultipleSelection = false
        panel.prompt = "Cập nhật ngay"
        panel.message = "Chọn gói cập nhật TNDP x FCXPVN x Multiplysound (.zip) – dữ liệu, API key và thư viện của bạn được giữ nguyên 100%"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let localManifest = ReleaseManifest(
            version: "Bản từ file",
            build: nil,
            published_at: nil,
            notes: url.lastPathComponent,
            zip_url: url.absoluteString,
            sha256: nil,
            size_bytes: nil,
            remote_config_url: nil
        )
        showUpdateSheet = true
        Task { await downloadAndInstall(manifest: localManifest) }
    }

    func downloadAndInstall(manifest: ReleaseManifest) async {
        let targetAppURL = Bundle.main.bundleURL
        guard targetAppURL.pathExtension == "app" else {
            phase = .failed("Đang chạy từ binary dòng lệnh (không phải gói TNDP x FCXPVN x Multiplysound.app) nên không thể tự ghi đè.")
            return
        }
        let parentDir = targetAppURL.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: parentDir) else {
            phase = .failed("Thư mục chứa ứng dụng (\(parentDir)) đang ở chế độ chỉ đọc (ví dụ ổ DMG). Hãy kéo TNDP x FCXPVN x Multiplysound.app vào thư mục /Applications rồi bấm Cập nhật lại.")
            return
        }

        let stageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scorestudio_ota_\(UUID().uuidString)", isDirectory: true)
        let zipDest = stageDir.appendingPathComponent("update.zip")
        let extractDir = stageDir.appendingPathComponent("extracted", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

            // 1. Download (or copy if file:// / local path)
            phase = .downloading(0.02)
            let srcURL: URL? = manifest.zip_url.hasPrefix("/")
                ? URL(fileURLWithPath: manifest.zip_url)
                : URL(string: manifest.zip_url)
            guard let downloadURL = srcURL else {
                throw NSError(domain: "Updater", code: 10, userInfo: [NSLocalizedDescriptionKey: "Đường dẫn tải không hợp lệ"])
            }
            if !downloadURL.isFileURL && downloadURL.scheme?.lowercased() != "https" {
                throw NSError(domain: "Updater", code: 10, userInfo: [NSLocalizedDescriptionKey: "Chỉ chấp nhận bản cập nhật tải qua HTTPS."])
            }

            if downloadURL.isFileURL {
                try FileManager.default.copyItem(at: downloadURL, to: zipDest)
                phase = .downloading(1.0)
            } else {
                try await downloadWithProgress(from: downloadURL, to: zipDest) { prog in
                    Task { @MainActor in
                        if case .downloading = self.phase {
                            self.phase = .downloading(prog)
                        }
                    }
                }
            }

            // 2. Cryptographic SHA-256 verification (required for downloaded updates)
            let expectedRaw = manifest.sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let isHex64 = expectedRaw.count == 64 && expectedRaw.allSatisfy { $0.isHexDigit }
            if !downloadURL.isFileURL && !isHex64 {
                try? FileManager.default.removeItem(at: stageDir)
                throw NSError(domain: "Updater", code: 15, userInfo: [
                    NSLocalizedDescriptionKey: "Bản phát hành không có mã SHA-256 nên không thể xác minh. Đã huỷ cập nhật."
                ])
            }
            if isHex64 {
                phase = .verifying
                let actual = try Self.sha256Hex(of: zipDest)
                guard actual == expectedRaw else {
                    try? FileManager.default.removeItem(at: stageDir)
                    throw NSError(domain: "Updater", code: 11, userInfo: [
                        NSLocalizedDescriptionKey: "Mã kiểm tra toàn vẹn SHA-256 không khớp! Đã huỷ cập nhật để bảo vệ ứng dụng hiện tại."
                    ])
                }
            }

            // 3. Extract archive via `/usr/bin/ditto -x -k`
            phase = .extracting
            let extractedApp = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                try Self.extractAndValidateZip(zipURL: zipDest, into: extractDir)
            }.value

            // 4. Spawn detached atomic installer script & quit current process
            phase = .installing
            try Self.launchAtomicSwapAndRestart(newAppURL: extractedApp, targetAppURL: targetAppURL, stageDir: stageDir)

            try? await Task.sleep(nanoseconds: 250_000_000)
            NSApp.terminate(nil)
            try? await Task.sleep(nanoseconds: 600_000_000)
            exit(0)
        } catch {
            try? FileManager.default.removeItem(at: stageDir)
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: - Low-level Helpers (nonisolated for background execution & CLI SelfTest)

    nonisolated static func fetchData(from url: URL, timeout: TimeInterval) async throws -> Data {
        if url.isFileURL {
            return try Data(contentsOf: url)
        }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = timeout
        req.setValue("ScoreStudio-Updater", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "Updater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Máy chủ trả về lỗi HTTP \(http.statusCode)"
            ])
        }
        return data
    }

    private func downloadWithProgress(from url: URL, to dst: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 300
        req.setValue("ScoreStudio-Updater/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "Updater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Tải gói cập nhật thất bại (HTTP \(http.statusCode))"
            ])
        }
        let expected = resp.expectedContentLength
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let handle = try FileHandle(forWritingTo: dst)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var received: Int64 = 0
        var lastReported: Double = 0

        for try await b in bytes {
            buffer.append(b)
            if buffer.count >= 65_536 {
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expected > 0 {
                    let p = min(0.99, Double(received) / Double(expected))
                    if p - lastReported >= 0.02 {
                        lastReported = p
                        onProgress(p)
                    }
                }
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
        }
        onProgress(1.0)
    }

    nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func extractAndValidateZip(zipURL: URL, into extractDir: URL) throws -> URL {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zipURL.path, extractDir.path]
        let errPipe = Pipe()
        p.standardError = errPipe
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let errMsg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "lỗi giải nén"
            throw NSError(domain: "Updater", code: 12, userInfo: [NSLocalizedDescriptionKey: "Không giải nén được gói cập nhật: \(errMsg)"])
        }

        // Locate `.app` bundle inside extractDir (supports both root `.app` and nested package folder)
        guard let foundApp = findAppBundle(in: extractDir) else {
            throw NSError(domain: "Updater", code: 13, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy gói .app trong file .zip tải về."])
        }

        let plistURL = foundApp.appendingPathComponent("Contents/Info.plist")
        let plistDict = NSDictionary(contentsOf: plistURL) as? [String: Any]
        let execName = (plistDict?["CFBundleExecutable"] as? String) ?? "ScoreStudio"
        let execURL = foundApp.appendingPathComponent("Contents/MacOS/\(execName)")
        guard FileManager.default.isExecutableFile(atPath: execURL.path),
              FileManager.default.fileExists(atPath: plistURL.path) else {
            throw NSError(domain: "Updater", code: 14, userInfo: [NSLocalizedDescriptionKey: "Gói TNDP x FCXPVN x Multiplysound.app tải về bị thiếu tệp thực thi hợp lệ."])
        }


        return foundApp
    }

    nonisolated private static func findAppBundle(in dir: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                             options: [.skipsHiddenFiles]) else { return nil }
        for case let u as URL in enumerator {
            if u.pathExtension == "app" {
                return u
            }
        }
        return nil
    }

    nonisolated static func launchAtomicSwapAndRestart(newAppURL: URL, targetAppURL: URL, stageDir: URL) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptURL = stageDir.appendingPathComponent("install_update.sh")
        let backupPath = targetAppURL.path + ".old_backup"

        let script = """
        #!/bin/zsh
        OLD_PID=\(pid)
        NEW_APP=\(shellQuote(newAppURL.path))
        TARGET_APP=\(shellQuote(targetAppURL.path))
        BACKUP_APP=\(shellQuote(backupPath))
        STAGE_DIR=\(shellQuote(stageDir.path))

        # Wait up to 12 seconds for old Score Studio process to exit cleanly
        for i in {1..60}; do
          if ! kill -0 "$OLD_PID" 2>/dev/null; then
            break
          fi
          sleep 0.2
        done

        rm -rf "$BACKUP_APP"
        if [ -d "$TARGET_APP" ]; then
          mv "$TARGET_APP" "$BACKUP_APP" || exit 1
        fi

        if /usr/bin/ditto "$NEW_APP" "$TARGET_APP"; then
          rm -rf "$BACKUP_APP"
          /usr/bin/open "$TARGET_APP"
          rm -rf "$STAGE_DIR"
        else
          # Rollback safely if copy failed
          rm -rf "$TARGET_APP"
          if [ -d "$BACKUP_APP" ]; then
            mv "$BACKUP_APP" "$TARGET_APP"
            /usr/bin/open "$TARGET_APP"
          fi
        fi
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/zsh")
        launcher.arguments = [scriptURL.path]
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try launcher.run()
    }

    nonisolated private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
