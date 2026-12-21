import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var audio: AudioManager
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            VStack(spacing: 0) {
                if let ann = updater.remoteConfig.announcement?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !ann.isEmpty, ann != updater.announcementDismissed {
                    HStack(spacing: 8) {
                        Image(systemName: "megaphone.fill").foregroundStyle(Color.cyan)
                        Text(ann).font(.caption.weight(.medium)).lineLimit(2)
                        Spacer()
                        Button {
                            updater.announcementDismissed = ann
                        } label: { Image(systemName: "xmark").font(.caption2) }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.cyan.opacity(0.12))
                    Divider().opacity(0.3)
                }
                if store.selection == .aiEdit {
                    AIEditView()
                } else if store.selection == .videoSFX {
                    VideoStudioView()
                } else if !store.libraryExists && store.personalRoots.isEmpty {
                    SetupView()
                } else if store.selection == .stack {
                    StackView()
                } else if store.selection == .composer {
                    ComposerView()
                } else {
                    KeyBar()
                    Divider().opacity(0.4)
                    FilterBar()
                    SoundListView()
                }
                if store.selection != .videoSFX && store.selection != .aiEdit {
                    Divider().opacity(0.4)
                    ReferenceDock()
                }
            }
            .inspector(isPresented: $store.showInspector) {
                InspectorView()
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 460)
            }
        }
        .searchable(text: $store.searchText, placement: .sidebar, prompt: "Tìm âm thanh (cello, riser, piano…)")
        .navigationTitle("TNDP x FCXPVN x Multiplysound")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let rel = updater.availableRelease {
                    Button {
                        updater.showUpdateSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down.circle.fill")
                            Text("Cập nhật v\(rel.version)")
                                .font(.caption.weight(.bold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.green))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .help("Đã có bản cập nhật mới v\(rel.version) – bấm để cập nhật ngay trong app")
                }
                ProjectKeyToolbarButton()
                Button {
                    audio.stopAll()
                } label: { Label("Dừng tất cả", systemImage: "stop.fill") }
                .help("Dừng tất cả (⌘.)")
                Button {
                    store.showInspector.toggle()
                } label: { Label("Chi tiết", systemImage: "sidebar.right") }
                .help("Ẩn/hiện bảng chi tiết (⌥⌘I)")
            }
        }
        .overlay(alignment: .top) {
            if let t = store.toast {
                Text(t)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThickMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.4)))
                    .shadow(radius: 10)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: store.toast)
        .sheet(isPresented: $store.showDoctor) { DoctorView().environmentObject(store) }
        .sheet(isPresented: $updater.showUpdateSheet) { UpdateSheetView() }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleWindowDrop(providers)
        }
    }

    private var subtitle: String {
        if store.isScanning { return "Đang quét thư viện…" }
        let totalFiles = store.items.reduce(0) { $0 + max(1, $1.variants.count) }
        return "\(totalFiles) file SFX 12 tone (\(store.items.count) bộ âm) · tông dự án \(store.projectKey.name)"
    }

    /// Dropping a video opens Video AI SFX Studio; dropping an audio track loads it as the reference track.
    private func handleWindowDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first else { return false }
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in
                if store.item(forURL: url) == nil {
                    if LibraryStore.isVideoFile(url) {
                        store.loadVideo(url, switchToStudio: true)
                    } else {
                        store.loadReference(url)
                    }
                }
            }
        }
        return true
    }
}

struct MissingLibraryView: View {
    @EnvironmentObject var store: LibraryStore
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.system(size: 54))
                .foregroundStyle(Theme.accent)
            Text("Không tìm thấy thư viện âm thanh").font(.title2.bold())
            Text("Đường dẫn hiện tại:\n\(store.rootPath)\n\nHãy cắm ổ chứa Sound Pack (ví dụ ổ Lexar) rồi bấm Quét lại, hoặc chọn thư mục khác.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack {
                Button("Quét lại") { store.rescan() }
                Button("Chọn thư mục…") { store.chooseLibraryFolder() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var store: LibraryStore
    @State private var showSetupSheet = false

    var body: some View {
        List(selection: Binding(get: { store.selection }, set: { if let v = $0 { store.selection = v } })) {
            Section("Sáng tác") {
                row(.aiEdit, "AI Edit", "wand.and.rays", Color.orange, 0, showCount: false)
                row(.videoSFX, "Video AI SFX", "film.stack.fill", Color.cyan, store.videoURL == nil ? 0 : 1, showCount: false)
                row(.composer, "AI Soạn nhạc", "wand.and.stars", Color.pink, store.lastArrangement == nil ? 0 : 1, showCount: false)
                row(.stack, "Stack (xếp lớp)", "square.stack.3d.up.fill", Theme.accent, store.stack.count)
            }
            Section("Thư viện") {
                row(.all, "Tất cả", "square.grid.2x2.fill", .white, store.items.count)
                row(.favorites, "Yêu thích", "star.fill", .yellow, store.favorites.count)
                row(.recents, "Nghe gần đây", "clock.arrow.circlepath", .teal, store.recents.count)
            }
            ForEach(packs, id: \.self) { pack in
                Section {
                    ForEach(store.categories.filter { $0.pack == pack }) { c in
                        row(.category(c.id), c.name, c.icon, c.color, c.count)
                    }
                } header: {
                    HStack(spacing: 6) {
                        if store.personalPackNames.contains(pack) {
                            Image(systemName: "folder.fill").font(.system(size: 10))
                        }
                        Text(packTitle(pack))
                        Spacer()
                        Button { store.hidePack(pack) } label: {
                            Image(systemName: "eye.slash").font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .help("Ẩn bộ “\(pack)” khỏi thư viện (vẫn giữ nguyên file)")
                    }
                    .contextMenu {
                        Button("Ẩn bộ này") { store.hidePack(pack) }
                        if store.personalPackNames.contains(pack) {
                            Button("Gỡ khỏi Kho của tôi", role: .destructive) { store.removePersonalFolder(pack) }
                        }
                    }
                }
            }
            if !store.hiddenPacks.isEmpty {
                Section("Đã ẩn") {
                    ForEach(store.allPacks.filter { store.hiddenPacks.contains($0.name) }) { p in
                        HStack {
                            Label(packTitle(p.name), systemImage: "eye.slash").foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Button("Hiện") { store.showPack(p.name) }
                                .buttonStyle(.borderless)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
            Section("Kho của tôi") {
                ForEach(store.personalRoots, id: \.self) { path in
                    let name = URL(fileURLWithPath: path).lastPathComponent
                    HStack {
                        Label(name, systemImage: "folder").lineLimit(1)
                        Spacer()
                        Text("\(store.allPacks.first { $0.name == name }?.count ?? 0)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Button { store.removePersonalFolder(name) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.tertiary)
                            .help("Gỡ thư mục này khỏi Kho (không xoá file)")
                    }
                }
                Button { store.addPersonalFolder() } label: {
                    Label("Thêm kho nhạc / SFX…", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.plain)
                .dropDestination(for: URL.self) { urls, _ in
                    let dirs = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                    guard !dirs.isEmpty else { return false }
                    store.addPersonalFolders(dirs)
                    return true
                }
            }
            Section("Công cụ") {
                Button { store.openReferencePanel() } label: {
                    Label("Dò tông bài hát…", systemImage: "waveform.badge.magnifyingglass")
                }.buttonStyle(.plain)
                Button { store.showDoctor = true } label: {
                    Label("Sức khoẻ thư viện", systemImage: "stethoscope")
                }.buttonStyle(.plain)
                Button { store.exportFavorites() } label: {
                    Label("Xuất Yêu thích theo tông", systemImage: "square.and.arrow.up.on.square")
                }.buttonStyle(.plain)
                Button { showSetupSheet = true } label: {
                    Label("Cài đặt & giải nén pack…", systemImage: "archivebox")
                }.buttonStyle(.plain)
                Button {
                    AppUpdater.shared.showUpdateSheet = true
                    if AppUpdater.shared.hasConfiguredFeed {
                        Task { await AppUpdater.shared.checkForUpdates(silent: false) }
                    }
                } label: {
                    HStack {
                        Label("Kiểm tra cập nhật…", systemImage: "arrow.triangle.2.circlepath.circle")
                        Spacer()
                        if let rel = AppUpdater.shared.availableRelease {
                            Text("v\(rel.version)")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.green))
                                .foregroundStyle(.white)
                        } else {
                            Text("v\(AppUpdater.shared.currentVersion)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }.buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .sheet(isPresented: $showSetupSheet) {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button("Đóng") { showSetupSheet = false }.padding(.top, 12).padding(.trailing, 16)
                }
                SetupView().environmentObject(store)
            }
            .frame(width: 680, height: 640)
        }
        .overlay {
            if store.isScanning {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Đang quét…").font(.caption).foregroundStyle(.secondary)
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var packs: [String] {
        var seen: [String] = []
        for c in store.categories where !seen.contains(c.pack) { seen.append(c.pack) }
        return seen
    }

    private func packTitle(_ p: String) -> String {
        LibraryStore.packDisplayName(p)
    }

    private func row(_ sel: SidebarSelection, _ title: String, _ icon: String, _ color: Color, _ count: Int, showCount: Bool = true) -> some View {
        HStack {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(color)
            }
            Spacer()
            if showCount {
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("AI").font(.system(size: 9, weight: .heavy)).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(color.opacity(0.25))).foregroundStyle(color)
            }
        }
        .tag(sel)
        .dropDestination(for: URL.self) { urls, _ in
            if sel == .videoSFX {
                if let vid = urls.first(where: { LibraryStore.isVideoFile($0) }) {
                    store.loadVideo(vid, switchToStudio: true)
                    return true
                }
                return false
            }
            guard sel == .stack || sel == .favorites else { return false }
            var ok = false
            for u in urls {
                if let (it, r) = store.item(forURL: u) {
                    if sel == .stack {
                        let ov: Int? = (r != nil && r != store.resolved(it).root) ? r : nil
                        store.addToStack(it, keyOverride: ov)
                    } else {
                        store.favorites.insert(it.id)
                    }
                    ok = true
                }
            }
            return ok
        }
    }
}

// MARK: - Key bar

struct ProjectKeyToolbarButton: View {
    @EnvironmentObject var store: LibraryStore
    @State private var show = false
    var body: some View {
        Button { show.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "music.note")
                Text(store.projectKey.name).fontWeight(.semibold)
                Text(store.projectKey.camelot).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
        .help("Tông dự án – mọi âm thanh sẽ tự đổi sang tông này")
        .popover(isPresented: $show, arrowEdge: .bottom) {
            KeyPickerPopover().environmentObject(store).padding(18)
        }
    }
}

struct KeyPickerPopover: View {
    @EnvironmentObject var store: LibraryStore
    var body: some View {
        VStack(spacing: 14) {
            Text("Vòng quãng 5 – chọn tông dự án").font(.headline)
            CircleOfFifthsView(key: $store.projectKey, size: 300)
            VStack(alignment: .leading, spacing: 6) {
                hint("Vàng đậm", "tông đang chọn")
                hint("Vàng nhạt", "tông “hàng xóm” – chuyển sang nghe vẫn êm tai")
                Text("Ngoài: Major (trưởng) · Trong: Minor (thứ) · Mã Camelot cho DJ")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 320)
    }
    private func hint(_ a: String, _ b: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(a == "Vàng đậm" ? Theme.accent : Theme.accent.opacity(0.35)).frame(width: 9, height: 9)
            Text("\(a): \(b)").font(.caption)
        }
    }
}

struct KeyBar: View {
    @EnvironmentObject var store: LibraryStore
    @State private var showWheel = false

    var body: some View {
        HStack(spacing: 14) {
            Button { showWheel.toggle() } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("TÔNG DỰ ÁN").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).tracking(0.8)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(store.projectKey.shortName)
                            .font(.system(size: 26, weight: .heavy, design: .rounded))
                            .foregroundStyle(Theme.accent)
                        Text(store.projectKey.camelot)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 92, alignment: .leading)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .popover(isPresented: $showWheel, arrowEdge: .bottom) {
                KeyPickerPopover().environmentObject(store).padding(18)
            }
            .help("Bấm để mở vòng quãng 5")

            // 12 note pills
            HStack(spacing: 3) {
                ForEach(0..<12, id: \.self) { pc in
                    let sel = store.projectKey.root == pc
                    Button {
                        withAnimation(.snappy(duration: 0.15)) { store.projectKey.root = pc }
                    } label: {
                        Text(PitchClass.name(pc))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .frame(width: 32, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(sel ? Theme.accent : (PitchClass.isBlack[pc] ? Color.black.opacity(0.35) : Color.white.opacity(0.08)))
                            )
                            .foregroundStyle(sel ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                    .help(PitchClass.longName(pc))
                }
            }

            Picker("", selection: $store.projectKey.mode) {
                ForEach(KeyMode.allCases) { m in Text(m.label).tag(m) }
            }
            .pickerStyle(.segmented)
            .frame(width: 130)
            .labelsHidden()

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                Toggle(isOn: $store.relativeMatch) {
                    Text("Khớp tương đối").font(.caption)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .help("Khi bật: âm Major dùng tông trưởng tương đối khi dự án ở Minor (và ngược lại) – cùng bộ nốt, không bao giờ chỏi")
                HStack(spacing: 4) {
                    Text("Liên quan:").font(.caption2).foregroundStyle(.secondary).fixedSize()
                    relatedButton(store.projectKey.relative, "Tương đối")
                    relatedButton(store.projectKey.dominant, "Át (V)")
                    relatedButton(store.projectKey.subdominant, "Hạ át (IV)")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func relatedButton(_ k: MusicalKey, _ label: String) -> some View {
        Button { store.projectKey = k } label: {
            Text(k.shortName).font(.caption2.bold())
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .help("\(label): \(k.name)")
    }
}

struct FilterBar: View {
    @EnvironmentObject var store: LibraryStore
    var body: some View {
        HStack(spacing: 12) {
            Text(store.selectionTitle).font(.title3.bold())
            Text("\(store.filteredItems.count) âm").font(.callout).foregroundStyle(.secondary)
            Spacer()
            Picker("Tính chất", selection: $store.tonalityFilter) {
                ForEach(TonalityFilter.allCases) { f in Text(f.label).tag(f) }
            }
            .pickerStyle(.segmented)
            .frame(width: 290)
            .labelsHidden()
            Menu {
                Button("Mọi BPM") { store.bpmFilter = nil }
                Divider()
                ForEach(store.bpmOptions, id: \.self) { b in
                    Button("\(b) BPM") { store.bpmFilter = b }
                }
            } label: {
                Label(store.bpmFilter.map { "\($0) BPM" } ?? "BPM", systemImage: "metronome")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Menu {
                Picker("Sắp xếp", selection: $store.sortOrder) {
                    ForEach(SortOrder.allCases) { s in Text(s.label).tag(s) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sắp xếp", systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
