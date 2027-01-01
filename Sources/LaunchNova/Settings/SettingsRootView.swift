import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LaunchNovaCore

/// 系统设置风格主界面：NavigationSplitView 侧边栏 + 分组表单
struct SettingsRootView: View {
    @State private var selectedTab: SettingsTab
    @Bindable var viewModel: LauncherViewModel
    let triggers: TriggerCoordinator
    let onSystemUIChanged: @MainActor () -> Void
    let onOpenReorganize: @MainActor () -> Void

    @State private var loginItemEnabled: Bool = LoginItemService.isEnabled
    @State private var isProbingKeys: Bool = false
    @State private var lastProbeLog: String = "开启探测后按下任意键，可查看系统键码"

    init(
        initialTab: SettingsTab,
        viewModel: LauncherViewModel,
        triggers: TriggerCoordinator,
        onSystemUIChanged: @escaping @MainActor () -> Void,
        onOpenReorganize: @escaping @MainActor () -> Void
    ) {
        self._selectedTab = State(initialValue: initialTab)
        self.viewModel = viewModel
        self.triggers = triggers
        self.onSystemUIChanged = onSystemUIChanged
        self.onOpenReorganize = onOpenReorganize
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: $selectedTab) { tab in
                HStack(spacing: 10) {
                    Image(systemName: tab.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(tab.badgeColor)
                        )
                    Text(tab.title)
                        .font(.system(size: 13))
                }
                .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 185, ideal: 200, max: 230)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedTab {
        case .general:
            generalPane
        case .appearance:
            appearancePane
        case .triggers:
            triggersPane
        case .sort:
            sortPane
        case .apps:
            SettingsAppsPane(viewModel: viewModel)
        case .data:
            SettingsDataPane(viewModel: viewModel)
        case .permissions:
            SettingsPermissionsPane(triggers: triggers)
        case .about:
            SettingsAboutPane()
        }
    }

    // MARK: - 1. 通用
    private var generalPane: some View {
        Form {
            Section("启动与图标") {
                Toggle("开机自动启动 LaunchNova", isOn: $loginItemEnabled)
                    .onChange(of: loginItemEnabled) { _, newValue in
                        if !LoginItemService.setEnabled(newValue) {
                            loginItemEnabled = LoginItemService.isEnabled
                        }
                    }

                Toggle("在菜单栏显示图标", isOn: Binding(
                    get: { viewModel.preferences.showMenuBarIcon },
                    set: { viewModel.preferences.showMenuBarIcon = $0; onSystemUIChanged() }
                ))

                Toggle("在程序坞（Dock）显示图标", isOn: Binding(
                    get: { viewModel.preferences.showDockIcon },
                    set: { viewModel.preferences.showDockIcon = $0; onSystemUIChanged() }
                ))
            }

            Section("多屏与行为") {
                Picker("启动台显示在", selection: Binding(
                    get: { viewModel.preferences.targetScreen },
                    set: { viewModel.preferences.targetScreen = $0 }
                )) {
                    Text("鼠标所在屏幕").tag(TargetScreen.cursor)
                    Text("主屏幕").tag(TargetScreen.main)
                    Text("程序坞所在屏幕").tag(TargetScreen.dock)
                }

                Picker("闲置后自动回到第 1 页", selection: Binding(
                    get: { viewModel.preferences.idleReturnDelay },
                    set: { viewModel.preferences.idleReturnDelay = $0 }
                )) {
                    Text("关闭").tag(IdleReturnDelay.off)
                    Text("5 秒后").tag(IdleReturnDelay.fiveSeconds)
                    Text("15 秒后").tag(IdleReturnDelay.fifteenSeconds)
                    Text("30 秒后").tag(IdleReturnDelay.thirtySeconds)
                    Text("1 分钟后").tag(IdleReturnDelay.oneMinute)
                    Text("5 分钟后").tag(IdleReturnDelay.fiveMinutes)
                }

                Toggle("点击空白区域关闭启动台", isOn: Binding(
                    get: { viewModel.preferences.clickEmptyToClose },
                    set: { viewModel.preferences.clickEmptyToClose = $0 }
                ))

                Toggle("唤醒启动台时隐藏程序坞（Dock）", isOn: Binding(
                    get: { viewModel.preferences.hideDockWhenActive },
                    set: { viewModel.preferences.hideDockWhenActive = $0 }
                ))
                Text("默认不隐藏程序坞，且会自动避让底部程序坞并无缝隐藏顶部系统状态栏。")
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(.secondary)

                Toggle("在搜索结果中显示隐藏的应用", isOn: Binding(
                    get: { viewModel.preferences.showHiddenInSearch },
                    set: { viewModel.preferences.showHiddenInSearch = $0 }
                ))
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 2. 外观（含右侧实时缩略预览）
    private var appearancePane: some View {
        HStack(spacing: 0) {
            Form {
                Section("显示模式") {
                    HStack(spacing: 10) {
                        displayModeCard(.fullScreenPaged, title: L("display_mode.fullscreen_paged"), icon: "rectangle.grid.3x2")
                        displayModeCard(.fullScreenScroll, title: L("display_mode.fullscreen_scroll"), icon: "scroll")
                        displayModeCard(.window, title: L("display_mode.window"), icon: "macwindow")
                    }
                    .padding(.vertical, 4)
                }

                Section("网格与图标") {
                    Stepper("行数：\(viewModel.preferences.rows)", value: Binding(
                        get: { viewModel.preferences.rows },
                        set: { viewModel.updateGrid(rows: $0) }
                    ), in: 3...10)

                    Stepper("列数：\(viewModel.preferences.columns)", value: Binding(
                        get: { viewModel.preferences.columns },
                        set: { viewModel.updateGrid(columns: $0) }
                    ), in: 3...10)

                    HStack {
                        Text("图标大小")
                        Slider(value: Binding(
                            get: { viewModel.preferences.iconSize },
                            set: { viewModel.preferences.iconSize = $0 }
                        ), in: 48...160, step: 4)
                        Text("\(Int(viewModel.preferences.iconSize)) pt")
                            .monospacedDigit()
                            .frame(width: 46, alignment: .trailing)
                    }

                    Toggle("显示应用名称标签", isOn: Binding(
                        get: { viewModel.preferences.showLabels },
                        set: { viewModel.preferences.showLabels = $0 }
                    ))

                    if viewModel.preferences.showLabels {
                        HStack {
                            Text("标签字号")
                            Slider(value: Binding(
                                get: { viewModel.preferences.labelFontSize },
                                set: { viewModel.preferences.labelFontSize = $0 }
                            ), in: 10...18, step: 1)
                            Text("\(Int(viewModel.preferences.labelFontSize)) pt")
                                .monospacedDigit()
                                .frame(width: 46, alignment: .trailing)
                        }
                    }

                    Toggle("在顶部显示“常用应用”快捷条", isOn: Binding(
                        get: { viewModel.preferences.showFrequentRow },
                        set: { viewModel.preferences.showFrequentRow = $0 }
                    ))

                    Toggle("避让顶部刘海与灵动岛区域", isOn: Binding(
                        get: { viewModel.preferences.avoidNotchArea },
                        set: { viewModel.preferences.avoidNotchArea = $0 }
                    ))
                }

                Section("背景与动效") {
                    Picker("背景样式", selection: Binding(
                        get: { viewModel.preferences.backgroundStyle },
                        set: { viewModel.preferences.backgroundStyle = $0 }
                    )) {
                        Text(L("background.blurred_wallpaper")).tag(LaunchNovaCore.BackgroundStyle.blurredWallpaper)
                        Text(L("background.liquid_glass")).tag(LaunchNovaCore.BackgroundStyle.liquidGlass)
                        Text(L("background.vibrancy")).tag(LaunchNovaCore.BackgroundStyle.vibrancy)
                        Text(L("background.solid")).tag(LaunchNovaCore.BackgroundStyle.solid)
                        Text(L("background.custom_image")).tag(LaunchNovaCore.BackgroundStyle.customImage)
                    }

                    if viewModel.preferences.backgroundStyle == .customImage {
                        HStack {
                            Text(viewModel.preferences.customBackgroundPath.isEmpty ? "未选择图片" : URL(fileURLWithPath: viewModel.preferences.customBackgroundPath).lastPathComponent)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Button("选择图片…") { pickCustomBackground() }
                        }
                    }

                    if viewModel.preferences.backgroundStyle == .blurredWallpaper || viewModel.preferences.backgroundStyle == .customImage {
                        HStack {
                            Text("模糊强度")
                            Slider(value: Binding(
                                get: { viewModel.preferences.blurRadius },
                                set: { viewModel.preferences.blurRadius = $0 }
                            ), in: 0...90, step: 2)
                            Text("\(Int(viewModel.preferences.blurRadius))")
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                    }

                    HStack {
                        Text("背景暗化")
                        Slider(value: Binding(
                            get: { viewModel.preferences.dimAmount },
                            set: { viewModel.preferences.dimAmount = $0 }
                        ), in: 0...0.75, step: 0.05)
                        Text("\(Int(viewModel.preferences.dimAmount * 100))%")
                            .monospacedDigit()
                            .frame(width: 42, alignment: .trailing)
                    }

                    Picker(L("folder_hover.title"), selection: Binding(
                        get: { viewModel.preferences.folderHoverStyle },
                        set: { viewModel.preferences.folderHoverStyle = $0 }
                    )) {
                        Text(L("folder_hover.minimal")).tag(FolderHoverStyle.minimal)
                        Text(L("folder_hover.layered")).tag(FolderHoverStyle.layered)
                        Text(L("folder_hover.soft_glow")).tag(FolderHoverStyle.softGlow)
                    }

                    HStack {
                        Text("动画速度")
                        Slider(value: Binding(
                            get: { viewModel.preferences.animationSpeed },
                            set: { viewModel.preferences.animationSpeed = $0 }
                        ), in: 0.6...1.8, step: 0.1)
                        Text(String(format: "%.1fx", viewModel.preferences.animationSpeed))
                            .monospacedDigit()
                            .frame(width: 42, alignment: .trailing)
                    }
                }
            }
            .formStyle(.grouped)
            .modifier(VerticalScrollHint())

            Divider()

            // 右侧实时缩略预览
            VStack(spacing: 12) {
                Text("实时预览")
                    .font(.headline)

                appearanceThumbnailPreview
                    .frame(width: 210, height: 142)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)

                Text("\(viewModel.preferences.rows) 行 × \(viewModel.preferences.columns) 列 · 每页 \(viewModel.preferences.pageCapacity) 项")
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(.primary.opacity(0.82))

                if viewModel.preferences.showLabels {
                    Text("LaunchNova 启动台")
                        .novaTileLabel(size: CGFloat(viewModel.preferences.labelFontSize))
                        .frame(width: 210, height: 52)
                        .background(DesignSystem.Palette.windowGradient, in: RoundedRectangle(cornerRadius: 12))
                }

                FolderHoverPreview(viewModel: viewModel)

                Spacer()
            }
            .padding(16)
            .frame(width: 242)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private func displayModeCard(_ mode: DisplayMode, title: String, icon: String) -> some View {
        let selected = viewModel.preferences.displayMode == mode
        return Button {
            viewModel.preferences.displayMode = mode
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(title)
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(.primary.opacity(selected ? 1 : 0.82))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.card, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.card, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: selected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func previewIcon(_ item: LayoutItem, size: CGFloat) -> some View {
        switch item {
        case .folder(let folder):
            Image(systemName: "folder.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white)
                .padding(size * 0.15)
                .background((Color(hex: folder.colorHex) ?? .blue).opacity(0.85),
                            in: RoundedRectangle(cornerRadius: size * 0.24))
        case .app(let id):
            if let app = viewModel.library.appsByID[id] {
                AppIconView(
                    app: app, customIconFile: viewModel.library.layout.customizations[id]?.customIconFile,
                    pixelSize: 256, isSnapshotMode: false, provider: viewModel.library.iconProvider
                ) { image in
                    if let image {
                        Image(nsImage: image).resizable().interpolation(.high)
                    } else {
                        RoundedRectangle(cornerRadius: size * 0.24).fill(Color.white.opacity(0.55))
                    }
                }
            } else {
                RoundedRectangle(cornerRadius: size * 0.24).fill(Color.white.opacity(0.55))
            }
        }
    }

    private var appearanceThumbnailPreview: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.17, green: 0.22, blue: 0.34), Color(red: 0.09, green: 0.12, blue: 0.20)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Color.black.opacity(viewModel.preferences.dimAmount)

            VStack(spacing: 8) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: 72, height: 9)

                let cols = viewModel.preferences.columns
                let rows = viewModel.preferences.rows
                let width = 172 / CGFloat(cols)
                let height = 88 / CGFloat(rows)
                let side = min(CGFloat(viewModel.preferences.iconSize) * 0.16, width * 0.78, height * 0.88)
                let items = viewModel.appearancePreviewItems
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<cols, id: \.self) { col in
                                let index = row * cols + col
                                Group {
                                    if items.indices.contains(index) {
                                        previewIcon(items[index], size: side)
                                    } else {
                                        Color.clear
                                    }
                                }
                                .frame(width: side, height: side)
                                .frame(width: width, height: height)
                            }
                        }
                    }
                }
                .accessibilityHidden(true)

                if viewModel.preferences.displayMode == .fullScreenPaged && viewModel.pageCount > 1 {
                    let start = min(max(0, viewModel.currentPage - 4), max(0, viewModel.pageCount - 9))
                    HStack(spacing: 3) {
                        ForEach(start..<min(start + 9, viewModel.pageCount), id: \.self) { index in
                            Circle().fill(Color.white.opacity(index == viewModel.currentPage ? 0.95 : 0.40))
                                .frame(width: 3, height: 3)
                        }
                    }
                }
            }
            .padding(10)
            .background {
                if viewModel.preferences.displayMode == .window {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .padding(6)
                }
            }
        }
    }

    // MARK: - 3. 唤起
    private var triggersPane: some View {
        Form {
            Section("全局快捷键") {
                HStack {
                    Text("呼出 / 关闭启动台")
                    Spacer()
                    HotKeyRecorderView(
                        keyCode: Binding(
                            get: { viewModel.preferences.hotKeyCode },
                            set: { viewModel.preferences.hotKeyCode = $0 }
                        ),
                        modifiers: Binding(
                            get: { viewModel.preferences.hotKeyModifiers },
                            set: { viewModel.preferences.hotKeyModifiers = $0 }
                        ),
                        onChanged: { triggers.applyAll() }
                    )
                }
            }

            Section("系统功能键与手势（需辅助功能权限）") {
                Toggle("拦截系统 F4 / 启动台按键", isOn: Binding(
                    get: { viewModel.preferences.enableF4Key },
                    set: { newVal in
                        viewModel.preferences.enableF4Key = newVal
                        triggers.applyAll()
                        if newVal && !PermissionCenter.isAccessibilityGranted(prompt: false) {
                            viewModel.onRequestOpenPermissions?(.accessibility)
                        }
                    }
                ))

                Picker("触控板多指捏合 / 张开手势", selection: Binding(
                    get: { viewModel.preferences.trackpadPinchMode },
                    set: { newVal in
                        viewModel.preferences.trackpadPinchMode = newVal
                        triggers.applyAll()
                        if newVal != .off && !PermissionCenter.isAccessibilityGranted(prompt: false) {
                            viewModel.onRequestOpenPermissions?(.accessibility)
                        }
                    }
                )) {
                    Text("关闭").tag(TrackpadPinchMode.off)
                    Text("四指或五指捏合").tag(TrackpadPinchMode.fourOrFiveFingers)
                    Text("五指捏合").tag(TrackpadPinchMode.fiveFingers)
                    Text("三指捏合").tag(TrackpadPinchMode.threeFingers)
                }

                HStack(spacing: 6) {
                    let active = triggers.systemKeyTap.isTapActive
                    let needed = viewModel.preferences.enableF4Key || viewModel.preferences.trackpadPinchMode != .off
                    if needed {
                        Circle()
                            .fill(active ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(active ? "手势/按键监听运行中：捏合唤醒，张开或再次捏合收起关闭" : "等待“辅助功能”权限（授予后自动生效，无需重启）")
                            .font(DesignSystem.Typography.sectionCaption)
                            .foregroundStyle(active ? Color.secondary : Color.orange)
                        if !active {
                            Spacer()
                            Button("打开权限引导") {
                                viewModel.onRequestOpenPermissions?(.accessibility)
                            }
                            .controlSize(.small)
                        }
                    } else {
                        Text("开启后：多指捏合唤醒启动台，张开或再次收拢即可取消唤醒。")
                            .font(DesignSystem.Typography.sectionCaption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Toggle("按键与手势探测", isOn: $isProbingKeys)
                        .onChange(of: isProbingKeys) { _, probing in
                            if probing && !PermissionCenter.isAccessibilityGranted(prompt: true) {
                                lastProbeLog = "需要辅助功能权限才能探测"
                            }
                            triggers.systemKeyTap.onProbeMessage = { msg in
                                lastProbeLog = msg
                            }
                            triggers.systemKeyTap.update(
                                enableF4: viewModel.preferences.enableF4Key,
                                pinchMode: viewModel.preferences.trackpadPinchMode,
                                probing: probing
                            )
                        }
                    Spacer()
                    Text(lastProbeLog)
                        .font(DesignSystem.Typography.sectionCaption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            Section("屏幕触发角") {
                Picker("触发角位置", selection: Binding(
                    get: { viewModel.preferences.hotCorner },
                    set: { viewModel.preferences.hotCorner = $0; triggers.applyAll() }
                )) {
                    Text("关闭").tag(HotCorner.off)
                    Text("左上角").tag(HotCorner.topLeft)
                    Text("右上角").tag(HotCorner.topRight)
                    Text("左下角").tag(HotCorner.bottomLeft)
                    Text("右下角").tag(HotCorner.bottomRight)
                }

                if viewModel.preferences.hotCorner != .off {
                    HStack(spacing: 14) {
                        Text("搭配修饰键")
                        Spacer()
                        modifierToggle("⌘", flag: .command)
                        modifierToggle("⌥", flag: .option)
                        modifierToggle("⌃", flag: .control)
                        modifierToggle("⇧", flag: .shift)
                    }

                    if HotCornerMonitor.conflictsWithSystemHotCorner(viewModel.preferences.hotCorner, modifiersRaw: viewModel.preferences.hotCornerModifiers) {
                        Label("当前角落与系统触发角设置冲突，建议勾选一个修饰键（如 ⌘ 或 ⌥）避开冲突。", systemImage: "exclamationmark.triangle.fill")
                            .font(DesignSystem.Typography.sectionCaption)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func modifierToggle(_ label: String, flag: NSEvent.ModifierFlags) -> some View {
        let current = NSEvent.ModifierFlags(rawValue: viewModel.preferences.hotCornerModifiers)
        let isOn = current.contains(flag)
        return Toggle(label, isOn: Binding(
            get: { isOn },
            set: { checked in
                var next = NSEvent.ModifierFlags(rawValue: viewModel.preferences.hotCornerModifiers)
                if checked { next.insert(flag) } else { next.remove(flag) }
                viewModel.preferences.hotCornerModifiers = next.rawValue
                triggers.applyAll()
            }
        ))
        .toggleStyle(.button)
    }

    // MARK: - 4. 排序与整理
    private var sortPane: some View {
        Form {
            Section("当前展示排序") {
                Picker("排序方式", selection: Binding(
                    get: { viewModel.preferences.sortMode },
                    set: { viewModel.preferences.sortMode = $0 }
                )) {
                    Text(L("sort.custom")).tag(SortMode.custom)
                    Text(L("sort.name")).tag(SortMode.name)
                    Text(L("sort.date_added")).tag(SortMode.dateAdded)
                    Text(L("sort.last_used")).tag(SortMode.lastUsed)
                    Text(L("sort.use_count")).tag(SortMode.useCount)
                    Text(L("sort.category")).tag(SortMode.category)
                }

                if viewModel.preferences.sortMode != .custom {
                    Picker("方向", selection: Binding(
                        get: { viewModel.preferences.sortDirection },
                        set: { viewModel.preferences.sortDirection = $0 }
                    )) {
                        Text(L("sort.ascending")).tag(SortDirection.ascending)
                        Text(L("sort.descending")).tag(SortDirection.descending)
                    }
                    .pickerStyle(.segmented)

                    Picker("文件夹位置", selection: Binding(
                        get: { viewModel.preferences.folderPlacement },
                        set: { viewModel.preferences.folderPlacement = $0 }
                    )) {
                        Text(L("folder_placement.before")).tag(FolderPlacement.beforeApps)
                        Text(L("folder_placement.after")).tag(FolderPlacement.afterApps)
                        Text(L("folder_placement.mixed")).tag(FolderPlacement.mixed)
                    }

                    Toggle("同时排序文件夹内应用", isOn: Binding(
                        get: { viewModel.preferences.sortInsideFolders },
                        set: { viewModel.preferences.sortInsideFolders = $0 }
                    ))
                }
            }

            Section(L("sort.new_apps")) {
                Toggle(L("sort.auto_categorize_new_apps"), isOn: Binding(
                    get: { viewModel.preferences.autoCategorizeNewApps },
                    set: { viewModel.preferences.autoCategorizeNewApps = $0 }
                ))
                Toggle(L("sort.show_new_badges"), isOn: Binding(
                    get: { viewModel.preferences.showNewAppBadges },
                    set: { viewModel.preferences.showNewAppBadges = $0 }
                ))
                Button(L("sort.clear_new_badges")) { viewModel.library.clearAllNewBadges() }
                    .disabled(!viewModel.library.layout.customizations.values.contains(where: \.isNew))
            }

            Section("批量整理布局") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("整理布局与一键智能分类")
                            .font(.body)
                        Text("支持跨页紧凑整理、按 Apple 分类自动建中文文件夹（带预览与自动快照）。")
                            .font(DesignSystem.Typography.sectionCaption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("打开整理工具…") {
                        onOpenReorganize()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func pickCustomBackground() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.preferences.customBackgroundPath = url.path
        }
    }
}

/// 优先预览本页的文件夹。没有文件夹时只借用可见图标，不写入布局。
private struct FolderHoverPreview: View {
    let viewModel: LauncherViewModel
    @State private var isHovered = false

    var body: some View {
        let items = viewModel.appearancePreviewItems
        let folder = items.compactMap(\.folderValue).max { $0.appIDs.count < $1.appIDs.count }
        let ids = folder?.appIDs ?? Array(items.compactMap(\.appIDValue).prefix(9))
        if !ids.isEmpty {
            FolderIconView(
                appIDs: ids,
                colorHex: folder?.colorHex,
                library: viewModel.library,
                iconSize: 88,
                isHovered: isHovered,
                isPressed: false,
                isDropTarget: false,
                isSnapshotMode: false
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .frame(width: 210, height: 120)
            .background(DesignSystem.Palette.windowGradient, in: RoundedRectangle(cornerRadius: 12))
            .environment(\.colorScheme, .dark)
            .accessibilityHidden(true)
        }
    }
}
