import SwiftUI

struct ComposerView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    @ObservedObject private var updater = AppUpdater.shared
    @AppStorage("composerPrompt") private var prompt = "Tôi muốn 1 bài nhạc dài khoảng 30 giây để làm intro cho video hành động, âm thanh kịch tính, có khoảng trầm lắng ở giữa rồi bùng nổ ở cuối."
    @State private var autoDuration = true
    @State private var duration: Double = 30
    @State private var keyChoice: MusicalKey? = nil
    @State private var bpmChoice: Int? = nil
    @State private var showAISettings = false
    @State private var inlineKeyDraft = ""

    private let presets: [(String, String, String)] = [
        ("bolt.fill", "Intro hành động", "Intro 30 giây cho video hành động, kịch tính, có khoảng trầm lắng rồi bùng nổ ở cuối, kết bằng một cú hit để hiện logo."),
        ("film.fill", "Trailer hoành tráng", "Trailer điện ảnh 45 giây, hoành tráng, mở đầu u tối, dồn dập dần với trống lớn, cao trào bùng nổ."),
        ("theatermasks.fill", "Hồi hộp / bí ẩn", "Nhạc nền 40 giây hồi hộp, bí ẩn, có tiếng đồng hồ tích tắc, căng thẳng tăng dần."),
        ("moon.stars.fill", "Kinh dị", "Đoạn 25 giây kinh dị rùng rợn, âm trầm u ám, nhịp tim, kết bằng jump-scare."),
        ("heart.fill", "Cưới lãng mạn", "Nhạc 60 giây lãng mạn cho video cưới, tươi sáng, piano nhẹ nhàng, ấm áp."),
        ("cloud.rain.fill", "Buồn sâu lắng", "Đoạn 40 giây buồn, sâu lắng, piano và cello, chậm rãi."),
        ("sunrise.fill", "Truyền cảm hứng", "Nhạc 45 giây truyền cảm hứng, hy vọng, tươi sáng, tăng dần đến cao trào."),
        ("figure.run", "Thể thao tốc độ", "Intro 20 giây thể thao, tốc độ, dồn dập, 120 BPM, nhiều trống."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                promptCard
                if let a = store.lastArrangement {
                    ResultCard(arrangement: a)
                } else {
                    howItWorks
                }
            }
            .padding(20)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showAISettings) {
            AISettingsSheet().environmentObject(store)
        }
        .onChange(of: prompt) { _, p in
            if autoDuration { duration = PromptParser.parse(p).duration }
        }
        .onAppear { if autoDuration { duration = PromptParser.parse(prompt).duration } }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.accent, Color.pink],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "wand.and.stars").font(.system(size: 22, weight: .bold)).foregroundStyle(.black.opacity(0.8))
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text("AI Soạn nhạc").font(.title.bold())
                Text("Mô tả bài nhạc bạn muốn – AI sẽ chọn & phối kết hợp cả kho Multiply Sound lẫn các kho nhạc/SFX bạn thêm vào.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showAISettings = true } label: {
                HStack(spacing: 6) {
                    Circle().fill(store.hasActiveCloudAI ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(store.effectiveEngineLabel)
                    Image(systemName: "gearshape")
                }
            }
            .help("Cài đặt AI (ChatGPT / DeepSeek / Gemini API key)")
        }
    }

    // MARK: Prompt

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "Mô tả bài nhạc", systemImage: "text.bubble.fill")
                Spacer()
                if !store.recentPrompts.isEmpty {
                    Menu {
                        ForEach(store.recentPrompts, id: \.self) { p in
                            Button(String(p.prefix(90))) { prompt = p }
                        }
                    } label: { Label("Gần đây", systemImage: "clock.arrow.circlepath") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $prompt)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 84, maxHeight: 130)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.3)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.35)))
                if prompt.isEmpty {
                    Text("Ví dụ: Intro 30 giây cho video hành động, kịch tính, có khoảng trầm lắng…")
                        .foregroundStyle(.tertiary).padding(14).allowsHitTesting(false)
                }
            }

            // Presets (built-in + hot Remote Config presets)
            FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(presets, id: \.1) { p in
                        Button { prompt = p.2 } label: {
                            Label(p.1, systemImage: p.0).font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    ForEach(updater.remoteConfig.extra_composer_presets ?? []) { rp in
                        Button { prompt = rp.prompt } label: {
                            Label(rp.title, systemImage: rp.icon.isEmpty ? "sparkles" : rp.icon)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .tint(Color.cyan)
                        .controlSize(.small)
                    }
            }

            // Understanding preview
            let intent = PromptParser.parse(prompt)
            FlowLayout(spacing: 6, lineSpacing: 5) {
                Image(systemName: "brain").foregroundStyle(.secondary).font(.caption)
                    .frame(height: 18)
                Text("Hiểu là:").font(.caption).foregroundStyle(.secondary)
                    .frame(height: 18)
                ForEach(intent.matched.prefix(6), id: \.self) { m in Pill(text: m, color: Theme.accent) }
                Pill(text: intent.mode == .minor ? "Minor" : "Major", color: intent.mode == .minor ? Tonality.minor.color : Tonality.major.color)
                if let k = intent.explicitKey { Pill(text: "Tông \(k.shortName)", color: .orange) }
                if let b = intent.bpm { Pill(text: "\(b) BPM", color: .mint) }
            }

            Divider().opacity(0.4)

            // Controls (wrap onto more lines when the window is narrow)
            FlowLayout(spacing: 18, lineSpacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Độ dài").font(.caption.bold())
                        Text("\(Int(duration)) giây").font(.caption.monospacedDigit()).foregroundStyle(Theme.accent)
                        Toggle("theo mô tả", isOn: $autoDuration).toggleStyle(.checkbox).controlSize(.small)
                            .onChange(of: autoDuration) { _, on in if on { duration = PromptParser.parse(prompt).duration } }
                    }
                    Slider(value: $duration, in: 8...120, step: 1) { _ in autoDuration = false }
                        .frame(width: 240)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tông").font(.caption.bold())
                    Menu {
                        Button("Tự động (AI chọn)") { keyChoice = nil }
                        Button("Dùng tông dự án (\(store.projectKey.shortName))") { keyChoice = store.projectKey }
                        Divider()
                        Menu("Minor") { ForEach(0..<12, id: \.self) { r in Button(PitchClass.name(r) + "m") { keyChoice = MusicalKey(root: r, mode: .minor) } } }
                        Menu("Major") { ForEach(0..<12, id: \.self) { r in Button(PitchClass.name(r)) { keyChoice = MusicalKey(root: r, mode: .major) } } }
                    } label: { Text(keyChoice?.name ?? "Tự động") }
                    .fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("BPM").font(.caption.bold())
                    Picker("", selection: $bpmChoice) {
                        Text("Tự động").tag(Int?.none)
                        ForEach(store.bpmOptions, id: \.self) { b in Text("\(b)").tag(Int?.some(b)) }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("Bộ não AI").font(.caption.bold())
                        Button("Nhập / Đổi API key…") { showAISettings = true }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                    Picker("", selection: $store.aiEngine) {
                        ForEach(AIEngine.allCases) { e in Text(e.label).tag(e) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 410)
                    .onChange(of: store.aiEngine) { _, _ in inlineKeyDraft = "" }
                }
            }

            sourceLibraryBar

            if store.aiEngine == .chatgpt && !store.hasOpenAIKey {
                let oaGreen = Color.green
                VStack(alignment: .leading, spacing: 6) {
                    Text("Chưa có ChatGPT (OpenAI) API key – dán trực tiếp vào ô dưới (hoặc copy key rồi bấm Dán & Lưu):")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(oaGreen)
                    APIKeyInputRow(
                        providerTitle: "ChatGPT (OpenAI) API Key",
                        placeholder: "sk-proj-…",
                        hasKey: false,
                        maskedSaved: "",
                        text: $inlineKeyDraft,
                        onSave: { store.setOpenAIKey(inlineKeyDraft); inlineKeyDraft = "" },
                        onClear: {}
                    )
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(oaGreen.opacity(0.08)))
            } else if store.aiEngine == .deepseek && !store.hasDeepSeekKey {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Chưa có DeepSeek API key – dán trực tiếp vào ô dưới (hoặc copy key rồi bấm Dán & Lưu):")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.blue)
                    APIKeyInputRow(
                        providerTitle: "DeepSeek API Key",
                        placeholder: "sk-…",
                        hasKey: false,
                        maskedSaved: "",
                        text: $inlineKeyDraft,
                        onSave: { store.setDeepSeekKey(inlineKeyDraft); inlineKeyDraft = "" },
                        onClear: {}
                    )
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.08)))
            } else if store.aiEngine == .claude && (!store.hasClaudeCLI || !store.claudeReady) {
                ClaudeSetupHint()
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
            } else if store.aiEngine == .gemini && !store.hasGeminiKey {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Chưa có Gemini API key – dán trực tiếp vào ô dưới (hoặc copy key rồi bấm Dán & Lưu):")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                    APIKeyInputRow(
                        providerTitle: "Google Gemini API Key",
                        placeholder: "AIza…",
                        hasKey: false,
                        maskedSaved: "",
                        text: $inlineKeyDraft,
                        onSave: { store.setGeminiKey(inlineKeyDraft); inlineKeyDraft = "" },
                        onClear: {}
                    )
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.08)))
            }

            ViewThatFits(in: .horizontal) {
                HStack {
                    composeStatus
                    Spacer()
                    composeButtons
                }
                VStack(alignment: .leading, spacing: 10) {
                    composeStatus
                    HStack {
                        Spacer(minLength: 0)
                        composeButtons
                    }
                }
            }
        }
        .padding(16)
        .panel()
    }

    @ViewBuilder
    private var composeStatus: some View {
        if let e = store.composeError {
            Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        if store.isComposing {
            ComposeProgressLabel()
        }
    }

    private var composeButtons: some View {
        HStack {
                if store.isComposing {
                    Button("Huỷ") { store.cancelCompose() }
                }
                Button {
                    store.compose(prompt: prompt, duration: duration, forcedKey: keyChoice, forcedBPM: bpmChoice)
                } label: {
                    HStack(spacing: 8) {
                        if store.isComposing { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles") }
                        Text(store.isComposing ? "Đang soạn…" : "Soạn nhạc").fontWeight(.semibold)
                    }
                    .frame(minWidth: 150)
                    .padding(.vertical, 3)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(store.isComposing || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Soạn nhạc (⌘↩)")
        }
    }

    private var sourceLibraryBar: some View {
        let visiblePacks = store.allPacks.filter { !store.hiddenPacks.contains($0.name) }
        let cands = store.composeCandidateItems
        let addedCount = cands.filter { $0.id.hasPrefix("my:") }.count
        let multCount = cands.count - addedCount
        let addedCyan = Color.cyan

        return VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 10, lineSpacing: 8) {
                Label("Kho nhạc khi soạn", systemImage: "folder.fill.badge.gearshape")
                    .font(.caption.bold())
                    .frame(height: 22)
                Picker("", selection: $store.composeSourceMode) {
                    ForEach(ComposeSourceMode.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 390)
                .onChange(of: store.composeSourceMode) { _, _ in store.composeError = nil }

                if addedCount > 0 && multCount > 0 {
                    Pill(text: "\(multCount) Multiply + \(addedCount) kho thêm vào", color: addedCyan, systemImage: "sparkles")
                } else if addedCount > 0 {
                    Pill(text: "\(addedCount) âm từ kho thêm vào", color: addedCyan, systemImage: "folder.fill")
                } else {
                    Pill(text: "\(cands.count) âm", color: .secondary)
                }

                Button {
                    store.addPersonalFolder()
                } label: {
                    Label("Thêm kho nhạc / SFX…", systemImage: "folder.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Thêm thư mục nhạc nền, loop hoặc SFX riêng trên máy để AI phối chung")
            }

            if store.composeSourceMode == .customPacks {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(visiblePacks) { p in
                            let enabled = !store.composeDisabledPacks.contains(p.name)
                            let tint: Color = p.personal ? addedCyan : Theme.accent
                            Button {
                                store.toggleComposePack(p.name)
                                store.composeError = nil
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(enabled ? tint : .secondary)
                                    if p.personal {
                                        Image(systemName: "folder.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(enabled ? addedCyan : .secondary)
                                    }
                                    Text(LibraryStore.packDisplayName(p.name))
                                        .font(.system(size: 11.5, weight: enabled ? .semibold : .regular))
                                    Text("\(p.count)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule().fill(enabled ? tint.opacity(0.16) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    Capsule().strokeBorder(enabled ? tint.opacity(0.55) : Color.primary.opacity(0.1))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                }
            } else if store.personalRoots.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").font(.caption2).foregroundStyle(.secondary)
                    Text("Chưa có kho nhạc riêng – bấm “Thêm kho nhạc / SFX…” (hoặc kéo thả thư mục vào khung này) để AI soạn kết hợp thêm ngoài kho Multiply Sound.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if store.composeSourceMode == .allBlend {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                        Text("Kho thêm vào đang gộp:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(visiblePacks.filter(\.personal)) { p in
                            Pill(text: "\(p.name) (\(p.count))", color: addedCyan, systemImage: "folder.fill")
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.08)))
        .dropDestination(for: URL.self) { urls, _ in
            let dirs = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            guard !dirs.isEmpty else { return false }
            store.addPersonalFolders(dirs)
            return true
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Cách hoạt động", systemImage: "info.circle.fill")
            step("1", "Bạn mô tả: thời lượng, cảm xúc, cấu trúc (có đoạn lắng, cao trào, kết bằng hit…).")
            step("2", "AI chọn tông, BPM, chia đoạn và chọn âm thật trong thư viện cho từng đoạn.")
            step("3", "App tự khớp tông, bắt nhịp, căn riser trúng cú hit, cắt & fade cho vừa thời lượng.")
            step("4", "Kết quả mở thành Stack: nghe ngay, chỉnh từng lớp, rồi Xuất WAV để dùng trong timeline.")
            Text(store.hasActiveCloudAI
                 ? "Đang dùng \(store.effectiveEngineLabel) – hiểu mô tả tự do tiếng Việt rất tốt."
                 : "Chưa có API key khả dụng → dùng bộ quy tắc offline. Bấm nút bánh răng để thêm ChatGPT, DeepSeek hoặc Gemini API key.")
                .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
        }
        .padding(16)
        .panel()
    }

    private func step(_ n: String, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(n).font(.caption.bold()).frame(width: 20, height: 20).background(Circle().fill(Theme.accent.opacity(0.25)))
            Text(t).font(.callout)
        }
    }
}

// MARK: - Result

struct ResultCard: View {
    let arrangement: Arrangement
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager

    var body: some View {
        let a = arrangement
        let addedCyan = Color.cyan
        let addedLayerCount = store.stack.compactMap { store.item($0.itemID) }.filter { $0.id.hasPrefix("my:") }.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.title).font(.title2.bold())
                    HStack(spacing: 6) {
                        Pill(text: a.key.name, color: Theme.accent, filled: true)
                        Pill(text: "\(a.bpm) BPM", color: .mint, systemImage: "metronome")
                        Pill(text: "\(Int(a.duration.rounded())) giây", color: .secondary, systemImage: "clock")
                        Pill(text: "\(a.lanes.count) lớp", color: .secondary, systemImage: "square.stack.3d.up")
                        if addedLayerCount > 0 {
                            Pill(text: "\(addedLayerCount) lớp kho thêm vào", color: addedCyan, systemImage: "folder.fill")
                        }
                        let engineColor: Color = a.engine.hasPrefix("ChatGPT")
                            ? Color.green
                            : a.engine.hasPrefix("DeepSeek")
                                ? Color.blue
                                : (a.engine.hasPrefix("Gemini") ? .green : .orange)
                        Pill(text: a.engine, color: engineColor, systemImage: "cpu")
                        if let u = a.tokenUsage {
                            Pill(text: "\(u.total.formatted()) tok", color: .secondary)
                        }
                    }
                }
                Spacer()
            }
            Text(a.summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let n = a.notice {
                Label(n, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }

            SectionsBar(arrangement: a)
                .frame(height: 62)

            HStack(spacing: 10) {
                Button {
                    if audio.isStackPlaying { audio.stopStack() } else { store.playStack(from: 0) }
                } label: {
                    Label(audio.isStackPlaying ? "Dừng" : "Nghe thử", systemImage: audio.isStackPlaying ? "stop.fill" : "play.fill")
                        .frame(minWidth: 90)
                }
                .buttonStyle(.borderedProminent)
                Button { store.selection = .stack } label: { Label("Mở trong Stack để chỉnh", systemImage: "slider.horizontal.3") }
                Button { store.exportStack() } label: { Label("Xuất WAV", systemImage: "square.and.arrow.up") }
                Button { store.exportFCPXML() } label: { Label("FCPXML", systemImage: "film") }
                    .help("Xuất bản phối nhiều lớp sang Final Cut Pro / DaVinci Resolve")
                Spacer()
                Button {
                    store.compose(prompt: a.prompt, duration: a.duration, forcedKey: nil, forcedBPM: nil)
                } label: { Label("Bản khác", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(store.isComposing)
                .help("Soạn lại một biến thể khác từ cùng mô tả")
                if store.previousStack != nil {
                    Button { store.undoArrangement() } label: { Label("Hoàn tác", systemImage: "arrow.uturn.backward") }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "AI giải thích từng lớp", systemImage: "list.bullet.rectangle")
                ForEach(store.stack) { lane in
                    if let (it, r) = store.resolved(lane: lane) {
                        let color = CategoryStyle.color(for: it.category)
                        let len = lane.effectiveLength(fileDuration: it.duration)
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: CategoryStyle.icon(for: it.category))
                                .foregroundStyle(color).frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(it.name).font(.system(size: 12.5, weight: .semibold))
                                    if it.id.hasPrefix("my:") {
                                        Pill(text: it.pack, color: addedCyan, systemImage: "folder.fill")
                                    } else {
                                        Text(LibraryStore.packDisplayName(it.pack))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                    if let root = r.root { Pill(text: PitchClass.name(root), color: Theme.accent) }
                                    Text("\(formatTimePrecise(lane.offset)) → \(formatTimePrecise(lane.offset + len))")
                                        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                                }
                                if let n = lane.note {
                                    Text(n).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer()
                            Button { audio.playPreview(url: r.url) } label: { Image(systemName: "play.circle") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                                .help("Nghe riêng lớp này")
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.2)))
        }
        .padding(16)
        .panel()
    }
}

struct SectionsBar: View {
    let arrangement: Arrangement
    @EnvironmentObject var audio: AudioManager
    @EnvironmentObject var clock: PlaybackClock

    var body: some View {
        GeometryReader { geo in
            let D = max(1, arrangement.duration)
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                ForEach(arrangement.sections) { s in
                    let x = CGFloat(s.start / D) * w
                    let sw = max(2, CGFloat((s.end - s.start) / D) * w - 2)
                    let h = geo.size.height - 16
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.name).font(.system(size: 11, weight: .bold)).lineLimit(1)
                        Text(s.description).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(6)
                    .frame(width: sw, height: h, alignment: .topLeading)
                    .background(
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 6).fill(Theme.accent.opacity(0.08 + 0.3 * s.energy))
                            RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(height: 3 + 6 * s.energy)
                                .opacity(0.8)
                        }
                    )
                    .help("\(s.name) · \(formatTime(s.start))–\(formatTime(s.end)) · năng lượng \(Int(s.energy * 100))%")
                    .offset(x: x)
                }
                // time labels
                HStack {
                    Text("0:00"); Spacer(); Text(formatTime(D))
                }
                .font(.system(size: 9, design: .monospaced)).foregroundStyle(.tertiary)
                .offset(y: geo.size.height - 12)
                if audio.isStackPlaying {
                    Rectangle().fill(Color.white).frame(width: 1.5, height: geo.size.height - 14)
                        .offset(x: CGFloat(min(clock.stackTime, D) / D) * w)
                }
            }
        }
    }
}

// MARK: - AI settings

struct AISettingsSheet: View {
    @EnvironmentObject var store: LibraryStore
    @Environment(\.dismiss) var dismiss
    @State private var keyInput = ""
    @State private var deepSeekKeyInput = ""
    @State private var openAIKeyInput = ""

    private func commitPendingKeys() {
        if !Keychain.sanitize(openAIKeyInput).isEmpty {
            store.setOpenAIKey(openAIKeyInput)
            openAIKeyInput = ""
        }
        if !Keychain.sanitize(deepSeekKeyInput).isEmpty {
            store.setDeepSeekKey(deepSeekKeyInput)
            deepSeekKeyInput = ""
        }
        if !Keychain.sanitize(keyInput).isEmpty {
            store.setGeminiKey(keyInput)
            keyInput = ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Cài đặt AI").font(.title2.bold())
                    Text("Hỗ trợ ChatGPT (OpenAI), DeepSeek 4.1 Flash và Google Gemini – bấm Dán & Lưu để lưu key ngay").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Lưu & Đóng") {
                    commitPendingKeys()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            ScrollView {
                AISettingsForm(
                    keyInput: $keyInput,
                    deepSeekKeyInput: $deepSeekKeyInput,
                    openAIKeyInput: $openAIKeyInput
                )
                .padding(.trailing, 6)
            }
        }
        .padding(20)
        .frame(width: 680, height: 760)
    }
}

struct APIKeyInputRow: View {
    var providerTitle: String = "API Key"
    let placeholder: String
    let hasKey: Bool
    let maskedSaved: String
    @Binding var text: String
    let onSave: () -> Void
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasKey && !maskedSaved.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill").foregroundStyle(Color.green).font(.caption)
                    Text("Đã lưu: \(maskedSaved)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.green)
                }
            }
            HStack(spacing: 6) {
                AppKitKeyField(
                    placeholder: hasKey ? "Dán key mới vào đây nếu muốn đổi…" : placeholder,
                    text: $text,
                    onSubmit: {
                        if !Keychain.sanitize(text).isEmpty { onSave() }
                    }
                )
                .frame(height: 24)

                Button {
                    if let clip = NSPasteboard.general.string(forType: .string) {
                        let cleaned = Keychain.sanitize(clip)
                        if !cleaned.isEmpty {
                            text = cleaned
                            onSave()
                        }
                    }
                } label: {
                    Label("Dán & Lưu", systemImage: "doc.on.clipboard.fill")
                }
                .buttonStyle(.borderedProminent)
                .help("Lấy thẳng API key đang copy trong Clipboard và lưu ngay lập tức")

                if !Keychain.sanitize(text).isEmpty {
                    Button("Lưu") {
                        onSave()
                    }
                    .buttonStyle(.bordered)
                }

                Button("Hộp thoại…") {
                    if let entered = promptAPIKeyModal(
                        title: "Nhập \(providerTitle)",
                        message: "Dán hoặc gõ API key vào ô bên dưới rồi bấm Lưu key.",
                        placeholder: placeholder
                    ) {
                        text = entered
                        onSave()
                    }
                }
                .buttonStyle(.bordered)
                .help("Mở hộp thoại nhập key độc lập của macOS")

                if hasKey {
                    Button("Xoá", role: .destructive) {
                        onClear()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }
}

struct AISettingsForm: View {
    @EnvironmentObject var store: LibraryStore
    @Binding var keyInput: String
    @Binding var deepSeekKeyInput: String
    @Binding var openAIKeyInput: String
    @State private var showAllModels = false
    @State private var showDeepSeekAdvanced = false
    @State private var showOpenAIAdvanced = false

    init(
        keyInput: Binding<String>,
        deepSeekKeyInput: Binding<String> = .constant(""),
        openAIKeyInput: Binding<String> = .constant("")
    ) {
        self._keyInput = keyInput
        self._deepSeekKeyInput = deepSeekKeyInput
        self._openAIKeyInput = openAIKeyInput
    }

    var body: some View {
        let dsModels = store.deepSeekModels.isEmpty ? DeepSeekClient.defaultModels : store.deepSeekModels
        let oaModels = store.openAIModels.isEmpty ? OpenAIClient.defaultModels : store.openAIModels
        let oaGreen = Color.green
        let isV4OrFlash = store.deepSeekModel.lowercased().contains("flash") || store.deepSeekModel.lowercased().contains("v4")
        let configuredCount = (store.hasOpenAIKey ? 1 : 0) + (store.hasDeepSeekKey ? 1 : 0) + (store.hasGeminiKey ? 1 : 0) + (store.hasClaudeCLI ? 1 : 0)
        VStack(alignment: .leading, spacing: 12) {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Bộ não AI", selection: $store.aiEngine) {
                        ForEach(AIEngine.allCases) { e in Text(e.label).tag(e) }
                    }
                    .pickerStyle(.segmented)

                    if store.aiEngine == .auto && configuredCount >= 2 {
                        HStack {
                            Text("Ưu tiên đầu tiên khi để Tự động:").font(.caption).foregroundStyle(.secondary)
                            Picker("", selection: $store.autoPrefer) {
                                Text("ChatGPT").tag("openai")
                                Text("Claude").tag("claude")
                                Text("DeepSeek").tag("deepseek")
                                Text("Gemini").tag("gemini")
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 330)
                        }
                    }

                    Text("Tự động: ưu tiên AI đã chọn; nếu hết hạn mức/tín dụng hoặc quá giờ sẽ tự động chuyển sang AI còn lại rồi mới về Offline.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(6)
            }

            // ChatGPT (OpenAI) card
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("ChatGPT / OpenAI API (GPT-5 · GPT-4.1 · GPT-4o)", systemImage: "bubble.left.and.sparkles.fill")
                            .font(.headline)
                            .foregroundStyle(oaGreen)
                        Spacer()
                        Link("Lấy key tại platform.openai.com →",
                             destination: URL(string: "https://platform.openai.com/api-keys")!)
                            .font(.caption)
                    }

                    APIKeyInputRow(
                        providerTitle: "ChatGPT (OpenAI) API Key",
                        placeholder: "Dán key sk-proj-… từ platform.openai.com (hoặc bấm Dán & Lưu)",
                        hasKey: store.hasOpenAIKey,
                        maskedSaved: store.maskedOpenAIKey,
                        text: $openAIKeyInput,
                        onSave: { store.setOpenAIKey(openAIKeyInput); openAIKeyInput = "" },
                        onClear: { store.setOpenAIKey("") }
                    )

                    HStack {
                        if let s = store.openAIStatus {
                            Text(s).font(.caption)
                                .foregroundStyle(s.hasPrefix("✓") ? Color.green : (s.hasPrefix("⚠") || s.hasPrefix("✗")) ? Color.orange : .secondary)
                                .textSelection(.enabled)
                        } else {
                            Text("Hỗ trợ cả AI Soạn nhạc lẫn ChatGPT Vision (xem ảnh khung hình để ghép SFX vào Video).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.hasOpenAIKey {
                            Button("Kiểm tra key") { Task { await store.verifyOpenAI() } }
                                .controlSize(.small)
                        }
                    }

                    Picker("Model ChatGPT", selection: $store.openAIModel) {
                        ForEach(Array(NSOrderedSet(array: oaModels + OpenAIClient.defaultModels + [store.openAIModel])).compactMap { $0 as? String }.filter { !$0.isEmpty }, id: \.self) { m in
                            Text(OpenAIClient.modelLabel(m)).tag(m)
                        }
                    }
                    .frame(maxWidth: 510)

                    DisclosureGroup("Tuỳ chọn nâng cao (Base URL / Proxy / Model tuỳ chỉnh)", isExpanded: $showOpenAIAdvanced) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Base URL:").font(.caption).frame(width: 80, alignment: .leading)
                                AppKitKeyField(placeholder: "Để trống = https://api.openai.com/v1", text: $store.openAIBaseURL)
                                    .frame(height: 24)
                                if !store.openAIBaseURL.isEmpty {
                                    Button("Mặc định") { store.openAIBaseURL = "" }.controlSize(.small)
                                }
                            }
                            HStack {
                                Text("Tên model:").font(.caption).frame(width: 80, alignment: .leading)
                                AppKitKeyField(placeholder: "gpt-5-mini", text: $store.openAIModel)
                                    .frame(height: 24)
                            }
                            Text("Có thể dùng API chuẩn OpenAI chính hãng hoặc các cổng proxy tương thích OpenAI API.")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(.top, 4)
                    }
                    .font(.caption)

                    if store.hasOpenAIKey {
                        Divider()
                        OpenAIQuotaPanel()
                    }
                }
                .padding(6)
            }

            ClaudeSettingsCard()

            // DeepSeek card
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("DeepSeek API (4.1 Flash · V4 · V3)", systemImage: "brain.head.profile")
                            .font(.headline)
                            .foregroundStyle(Color.blue)
                        Spacer()
                        Link("Lấy key tại platform.deepseek.com →",
                             destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                            .font(.caption)
                    }

                    APIKeyInputRow(
                        providerTitle: "DeepSeek API Key",
                        placeholder: "Dán key sk-… từ platform.deepseek.com (hoặc bấm Dán & Lưu)",
                        hasKey: store.hasDeepSeekKey,
                        maskedSaved: store.maskedDeepSeekKey,
                        text: $deepSeekKeyInput,
                        onSave: { store.setDeepSeekKey(deepSeekKeyInput); deepSeekKeyInput = "" },
                        onClear: { store.setDeepSeekKey("") }
                    )

                    HStack {
                        if let s = store.deepSeekStatus {
                            Text(s).font(.caption)
                                .foregroundStyle(s.hasPrefix("✓") ? Color.green : (s.hasPrefix("⚠") || s.hasPrefix("✗")) ? Color.orange : .secondary)
                                .textSelection(.enabled)
                        } else {
                            Text("Model mặc định: deepseek-flash (DeepSeek V4.1 Flash · ngữ cảnh 1M token · tốc độ cực nhanh).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.hasDeepSeekKey {
                            Button("Kiểm tra key & số dư") { Task { await store.verifyDeepSeek() } }
                                .controlSize(.small)
                        }
                    }

                    Picker("Model DeepSeek", selection: $store.deepSeekModel) {
                        ForEach(Array(NSOrderedSet(array: dsModels + DeepSeekClient.defaultModels + [store.deepSeekModel])).compactMap { $0 as? String }.filter { !$0.isEmpty }, id: \.self) { m in
                            Text(DeepSeekClient.modelLabel(m)).tag(m)
                        }
                    }
                    .frame(maxWidth: 490)

                    if isV4OrFlash {
                        Toggle("Bật chế độ Suy luận sâu (Thinking) cho DeepSeek 4.1 Flash / V4", isOn: $store.deepSeekThinking)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                            .help("Khi tắt (mặc định): 4.1 Flash phản hồi siêu nhanh (~3–6 giây). Khi bật: AI suy nghĩ sâu từng bước trước khi xuất bản phối (~20–45 giây).")
                    }

                    DisclosureGroup("Tuỳ chọn nâng cao (Base URL / Proxy / Model tuỳ chỉnh)", isExpanded: $showDeepSeekAdvanced) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Base URL:").font(.caption).frame(width: 80, alignment: .leading)
                                AppKitKeyField(placeholder: "Để trống = https://api.deepseek.com", text: $store.deepSeekBaseURL)
                                    .frame(height: 24)
                                if !store.deepSeekBaseURL.isEmpty {
                                    Button("Mặc định") { store.deepSeekBaseURL = "" }.controlSize(.small)
                                }
                            }
                            HStack {
                                Text("Tên model:").font(.caption).frame(width: 80, alignment: .leading)
                                AppKitKeyField(placeholder: "deepseek-flash", text: $store.deepSeekModel)
                                    .frame(height: 24)
                            }
                            Text("Trên platform.deepseek.com, mã gọi API chính thức của DeepSeek V4.1 Flash là deepseek-flash.")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(.top, 4)
                    }
                    .font(.caption)

                    if store.hasDeepSeekKey {
                        Divider()
                        DeepSeekQuotaPanel()
                    }
                }
                .padding(6)
            }

            // Gemini card
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Google Gemini API", systemImage: "sparkles")
                            .font(.headline)
                            .foregroundStyle(Theme.accent)
                        Spacer()
                        Link("Lấy key miễn phí tại AI Studio →",
                             destination: URL(string: "https://aistudio.google.com/apikey")!)
                            .font(.caption)
                    }

                    APIKeyInputRow(
                        providerTitle: "Google Gemini API Key",
                        placeholder: "Dán key AIza… (hoặc bấm Dán & Lưu)",
                        hasKey: store.hasGeminiKey,
                        maskedSaved: store.maskedGeminiKey,
                        text: $keyInput,
                        onSave: { store.setGeminiKey(keyInput); keyInput = "" },
                        onClear: { store.setGeminiKey("") }
                    )

                    HStack {
                        if let s = store.geminiStatus {
                            Text(s).font(.caption)
                                .foregroundStyle(s.hasPrefix("✓") ? Color.green : (s.hasPrefix("⚠") || s.hasPrefix("✗")) ? Color.orange : .secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        if store.hasGeminiKey {
                            Button("Kiểm tra key") { Task { await store.verifyGemini() } }.controlSize(.small)
                        }
                    }
                    if !store.geminiModels.isEmpty {
                        let suitable = GeminiClient.arrangerModels(store.geminiModels).filter { !QuotaMonitor.shared.deadModels.contains($0) }
                        HStack {
                            Picker("Model Gemini", selection: $store.geminiModel) {
                                Section("Phù hợp để soạn nhạc") {
                                    ForEach(suitable, id: \.self) { Text($0).tag($0) }
                                }
                                if showAllModels {
                                    Section("Khác (không khuyến nghị)") {
                                        ForEach(store.geminiModels.filter { !suitable.contains($0) }, id: \.self) { Text($0).tag($0) }
                                    }
                                }
                            }
                            .frame(maxWidth: 380)
                            Toggle("Hiện tất cả", isOn: $showAllModels).toggleStyle(.checkbox).controlSize(.small)
                        }
                    } else if !store.geminiModel.isEmpty {
                        Text("Model: \(store.geminiModel)").font(.caption).foregroundStyle(.secondary)
                    }

                    if store.hasGeminiKey {
                        Divider()
                        QuotaPanel()
                    }
                }
                .padding(6)
            }

            Text("Các API key được lưu an toàn trên máy bạn. App chỉ gửi lời mô tả + danh sách tên âm thanh (không gửi file âm thanh) lên AI.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}


struct ComposeProgressLabel: View {
    @EnvironmentObject var store: LibraryStore
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let secs = Int(ctx.date.timeIntervalSince(store.composeStartedAt ?? ctx.date))
            HStack(spacing: 6) {
                Text(store.composeStatus ?? "Đang soạn…")
                Text("\(secs)s").monospacedDigit().foregroundStyle(Theme.accent)
                if secs > 25 {
                    Text("· model lớn có thể mất 1–3 phút").foregroundStyle(.tertiary)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}


// MARK: - Claude (via the Claude Code CLI installed on this Mac)

/// Short "how to get Claude working" box shown when Claude is picked but not usable yet.
struct ClaudeSetupHint: View {
    @EnvironmentObject var store: LibraryStore
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(store.hasClaudeCLI
                 ? "Claude Code chưa sẵn sàng – có thể chưa đăng nhập hoặc đã chạm giới hạn gói:"
                 : "Chưa tìm thấy Claude Code trên máy – Claude dùng gói Claude Pro/Max qua Claude Code, không cần API key:")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.orange)
            if let s = store.claudeStatus {
                Text(s).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("1. Cài: mở Terminal, chạy  curl -fsSL https://claude.ai/install.sh | bash\n2. Đăng nhập: gõ  claude  rồi  /login  bằng tài khoản Claude Pro/Max\n3. Quay lại đây bấm Kiểm tra lại")
                .font(.caption).textSelection(.enabled)
            HStack {
                Button(checking ? "Đang kiểm tra…" : "Kiểm tra lại") {
                    checking = true
                    Task { await store.verifyClaude(); checking = false }
                }
                .disabled(checking)
                .controlSize(.small)
                Link("Hướng dẫn cài Claude Code →", destination: URL(string: "https://code.claude.com/docs/en/setup")!)
                    .font(.caption)
            }
        }
    }
}

struct ClaudeSettingsCard: View {
    @EnvironmentObject var store: LibraryStore
    @State private var showAdvanced = false
    @State private var checking = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Claude (dùng Claude Code đã cài trên máy)", systemImage: "terminal.fill")
                        .font(.headline)
                        .foregroundStyle(Color.orange)
                    Spacer()
                    Link("Cài Claude Code →", destination: URL(string: "https://code.claude.com/docs/en/setup")!)
                        .font(.caption)
                }

                Text("Không cần API key: app gọi lệnh claude trên máy bạn, dùng tài khoản Claude Pro/Max bạn đã /login trong Claude Code. Mỗi lần ghép SFX sẽ tính vào hạn mức của gói đó. Hỗ trợ cả Soạn nhạc lẫn Claude Vision (xem khung hình video).")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    if let s = store.claudeStatus {
                        Text(s).font(.caption)
                            .foregroundStyle(s.hasPrefix("✓") ? Color.green : (s.hasPrefix("⚠") || s.hasPrefix("✗")) ? Color.orange : .secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button(checking ? "Đang kiểm tra…" : "Kiểm tra Claude Code") {
                        checking = true
                        Task { await store.verifyClaude(); checking = false }
                    }
                    .disabled(checking)
                    .controlSize(.small)
                }

                Picker("Model Claude", selection: $store.claudeModel) {
                    ForEach(Array(NSOrderedSet(array: ClaudeCodeClient.defaultModels + [store.claudeModel])).compactMap { $0 as? String }.filter { !$0.isEmpty }, id: \.self) { m in
                        Text(ClaudeCodeClient.modelLabel(m)).tag(m)
                    }
                }
                .frame(maxWidth: 510)

                DisclosureGroup("Tuỳ chọn nâng cao (đường dẫn lệnh claude / model tuỳ chỉnh)", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Lệnh claude:").font(.caption).frame(width: 80, alignment: .leading)
                            AppKitKeyField(placeholder: "Để trống = tự tìm (~/.local/bin, Homebrew, npm…)", text: $store.claudeCLIPath,
                                           onSubmit: { Task { await store.detectClaude() } })
                                .frame(height: 24)
                            if !store.claudeCLIPath.isEmpty {
                                Button("Tự tìm") { store.claudeCLIPath = ""; Task { await store.detectClaude() } }.controlSize(.small)
                            }
                        }
                        HStack {
                            Text("Tên model:").font(.caption).frame(width: 80, alignment: .leading)
                            AppKitKeyField(placeholder: "sonnet", text: $store.claudeModel)
                                .frame(height: 24)
                        }
                        Text("Gõ  which claude  trong Terminal để xem đường dẫn. Model có thể là sonnet, opus, haiku hoặc tên đầy đủ (vd claude-sonnet-4-5).")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.top, 4)
                }
                .font(.caption)
            }
            .padding(6)
        }
    }
}
