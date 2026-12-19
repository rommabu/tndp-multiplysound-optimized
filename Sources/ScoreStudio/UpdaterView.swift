import SwiftUI
import AppKit

struct UpdateSheetView: View {
    @ObservedObject var updater = AppUpdater.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showFeedConfig = false

    private let accentGreen = Color(red: 0.22, green: 0.85, blue: 0.58)
    private let accentCyan = Color(red: 0.35, green: 0.82, blue: 0.98)

    private var isBusyInstalling: Bool {
        switch updater.phase {
        case .downloading, .verifying, .extracting, .installing: return true
        default: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [accentCyan, accentGreen],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.black.opacity(0.82))
                }
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Cập nhật TNDP x FCXPVN x Multiplysound").font(.title2.bold())
                    Text("Phiên bản đang chạy: v\(updater.currentVersion) (Build \(updater.currentBuild)) · Cấu hình mây v\(updater.remoteConfig.config_version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !isBusyInstalling {
                    Button("Đóng") { dismiss() }
                }
            }

            Divider().opacity(0.4)

            // Main status / release card
            statusCard

            // Remote Config quick sync card
            GroupBox {
                HStack(spacing: 10) {
                    Image(systemName: "icloud.and.arrow.down.fill")
                        .foregroundStyle(accentCyan)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cập nhật nóng Model AI & Preset (Remote Config)")
                            .font(.subheadline.weight(.semibold))
                        if let st = updater.configSyncStatus {
                            Text(st).font(.caption)
                                .foregroundStyle(st.hasPrefix("✓") ? accentGreen : .orange)
                        } else {
                            Text("Đồng bộ danh sách model AI mới, preset gợi ý và từ khoá phân loại SFX ngay lập tức không cần khởi động lại.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Đồng bộ ngay") {
                        Task { await updater.refreshRemoteConfig(silent: false) }
                    }
                    .controlSize(.small)
                    .disabled(isBusyInstalling)
                }
                .padding(6)
            }

            // Feed configuration & Offline ZIP installer
            DisclosureGroup("Nguồn cập nhật & Cài từ file .zip trên máy", isExpanded: Binding(
                get: { showFeedConfig || !updater.hasConfiguredFeed },
                set: { showFeedConfig = $0 }
            )) {
                UpdateFeedConfigFields()
                    .padding(.top, 8)
            }
            .font(.callout.weight(.medium))

            Spacer(minLength: 0)

            HStack {
                Button {
                    updater.chooseAndInstallLocalZip()
                } label: {
                    Label("Cập nhật từ file .zip trên máy…", systemImage: "archivebox.fill")
                }
                .disabled(isBusyInstalling)
                .help("Chọn file .zip bản mới tải sẵn trên máy để tự động nâng cấp & giữ nguyên dữ liệu")

                Spacer()

                if updater.hasConfiguredFeed && !isBusyInstalling {
                    Button {
                        Task { await updater.checkForUpdates(silent: false) }
                    } label: {
                        Label("Kiểm tra lại", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 620)
        .frame(minHeight: 440)
    }

    @ViewBuilder
    private var statusCard: some View {
        switch updater.phase {
        case .checking:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Đang kiểm tra bản cập nhật mới nhất…").font(.callout)
                Spacer()
            }
            .padding(14)
            .panel()

        case .upToDate(let date):
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(accentGreen)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bạn đang dùng phiên bản mới nhất (v\(updater.currentVersion))")
                        .font(.headline)
                    Text("Kiểm tra lúc \(date.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(14)
            .panel()

        case .updateAvailable(let rel):
            releaseDetailsView(rel)

        case .downloading(let prog):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Đang tải gói cập nhật…")
                        .font(.headline)
                    Spacer()
                    Text("\(Int((prog * 100).rounded()))%")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(accentCyan)
                }
                ProgressView(value: max(0.02, min(1.0, prog)))
                    .tint(accentCyan)
                Text("Toàn bộ API key, thư viện âm thanh và dự án Stack của bạn được giữ nguyên 100%.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .panel()

        case .verifying:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Đang kiểm tra mã toàn vẹn bảo mật SHA-256…").font(.headline)
                Spacer()
            }
            .padding(14)
            .panel()

        case .extracting:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Đang giải nén và xác thực gói TNDP x FCXPVN x Multiplysound.app mới…").font(.headline)
                Spacer()
            }
            .padding(14)
            .panel()

        case .installing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Đang thay thế ứng dụng & tự động khởi động lại…").font(.headline)
                Spacer()
            }
            .padding(14)
            .panel()

        case .failed(let msg):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(msg)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let rel = updater.availableRelease {
                    Divider().opacity(0.3)
                    releaseDetailsView(rel)
                }
            }
            .padding(14)
            .panel()

        case .idle:
            if let rel = updater.availableRelease {
                releaseDetailsView(rel)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Theme.accent)
                    Text(updater.hasConfiguredFeed
                         ? "Bấm “Kiểm tra lại” để tìm bản cập nhật mới từ máy chủ."
                         : "Điền GitHub Repo (ví dụ: rommabu/tndp-multiplysound-optimized) hoặc đường dẫn version.json ở bên dưới để kích hoạt cập nhật tự động 1 chạm.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14)
                .panel()
            }
        }
    }

    private func releaseDetailsView(_ rel: ReleaseManifest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Đã có bản mới v\(rel.version)")
                            .font(.title3.bold())
                            .foregroundStyle(accentGreen)
                        if let pub = rel.published_at, !pub.isEmpty {
                            Pill(text: pub, color: .secondary)
                        }
                        if let sz = rel.size_bytes, sz > 0 {
                            Pill(text: String(format: "%.1f MB", Double(sz) / 1_048_576.0), color: accentCyan)
                        }
                        if (rel.sha256 ?? "").count == 64 {
                            Pill(text: "SHA-256", color: accentGreen, systemImage: "lock.shield.fill")
                        }
                    }
                    Text("Đang dùng v\(updater.currentVersion) → nâng cấp trực tiếp, không cần tải lại thủ công")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let notes = rel.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ScrollView {
                    Text(notes)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(minHeight: 70, maxHeight: 150)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.28)))
            }

            HStack {
                Button("Bỏ qua bản này") {
                    updater.skippedVersion = rel.version
                    updater.availableRelease = nil
                    updater.phase = .idle
                }
                .controlSize(.small)

                Spacer()

                Button {
                    Task { await updater.installAvailableUpdate() }
                } label: {
                    Label("Cập nhật & Khởi động lại ngay", systemImage: "arrow.down.circle.fill")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentGreen)
                .foregroundStyle(.black)
                .controlSize(.large)
            }
        }
        .padding(14)
        .panel()
    }
}

// MARK: - Reusable Feed Configuration Fields (used in UpdateSheetView & SettingsView)

struct UpdateFeedConfigFields: View {
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Tự động kiểm tra bản mới & đồng bộ cấu hình AI mỗi khi mở app", isOn: $updater.autoCheckOnLaunch)
                .toggleStyle(.checkbox)
                .font(.caption)

            HStack {
                Text("GitHub Repo:").font(.caption).frame(width: 120, alignment: .leading)
                AppKitKeyField(placeholder: "owner/repo (ví dụ: rommabu/tndp-multiplysound-optimized)", text: $updater.githubRepo)
                    .frame(height: 24)
            }

            HStack {
                Text("Hoặc URL version.json:").font(.caption).frame(width: 120, alignment: .leading)
                AppKitKeyField(placeholder: "Tuỳ chọn: https://.../version.json (để trống nếu dùng GitHub)", text: $updater.customManifestURL)
                    .frame(height: 24)
            }

            HStack {
                Text("URL Remote Config:").font(.caption).frame(width: 120, alignment: .leading)
                AppKitKeyField(placeholder: "Tuỳ chọn: tự lấy từ GitHub repo nếu để trống", text: $updater.customRemoteConfigURL)
                    .frame(height: 24)
            }

            Text("Mẹo cho người phát triển: điền sẵn `github_repo` trong file `update_config.json` trước khi chạy `./scripts/publish_release.sh` thì toàn bộ người dùng sẽ tự động nhận bản cập nhật mới mà không cần chỉnh gì.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct UpdateSettingsTab: View {
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("TNDP x FCXPVN x Multiplysound v\(updater.currentVersion) (Build \(updater.currentBuild))")
                                .font(.headline)
                            Text("Remote Config hiện tại: v\(updater.remoteConfig.config_version)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Đồng bộ cấu hình AI") {
                            Task { await updater.refreshRemoteConfig(silent: false) }
                        }
                        Button("Kiểm tra bản cập nhật…") {
                            updater.showUpdateSheet = true
                            Task { await updater.checkForUpdates(silent: false) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(6)
                }

                GroupBox("Nguồn máy chủ Cập nhật & Cấu hình nóng (OTA)") {
                    UpdateFeedConfigFields()
                        .padding(6)
                }

                GroupBox("Cập nhật thủ công từ gói .zip") {
                    HStack {
                        Text("Nếu bạn nhận được file .zip bản mới qua AirDrop / Zalo / Drive, bấm nút bên phải để app tự cài đè và khởi động lại (giữ nguyên toàn bộ API key và thư viện).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Chọn file .zip để nâng cấp…") {
                            updater.chooseAndInstallLocalZip()
                        }
                    }
                    .padding(6)
                }
            }
            .padding(18)
        }
    }
}
