import SwiftUI
import LaunchNovaCore

/// 启动台根视图：支持多指触控板 0%–100% 连续跟手渐进展开/收起、刘海/灵动岛与程序坞避让、零卡顿文件夹展开与全屏空白点击关闭
struct LauncherRootView: View {
    @Bindable var viewModel: LauncherViewModel
    let interaction: InteractionController
    @State private var editBadgeRects: [CGRect] = []
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let isSnapshot = viewModel.isSnapshotMode
        let progress: CGFloat = isSnapshot ? 1.0 : viewModel.presentationProgress
        let contentScale: CGFloat = 1.0 + (1.0 - progress) * 0.14
        let contentOpacity: Double = Double(max(0.0, min(1.0, (progress - 0.06) / 0.94)))
        let isWindowMode = viewModel.preferences.displayMode == .window
        let isScrollMode = viewModel.preferences.displayMode == .fullScreenScroll || isWindowMode

        GeometryReader { geo in
            let size = geo.size
            let hasFrequent = !viewModel.frequentApps.isEmpty

            // 1. 顶部刘海与第三方灵动岛安全留白（默认开启，确保搜索栏完全低于灵动岛）
            let searchTopPadding: CGFloat = {
                if isWindowMode { return 22 }
                if viewModel.preferences.avoidNotchArea {
                    return max(viewModel.screenInsets.topNotchAndMenuBar, 44) + 18
                } else {
                    return 30
                }
            }()

            // 2. 底部程序坞安全留白（仅在不隐藏程序坞的全屏模式下避让）
            let dockBottomInset: CGFloat = isWindowMode ? 0 : viewModel.screenInsets.dockBottom
            let topInset = searchTopPadding + DesignSystem.Spacing.searchBarHeight + 24 + (hasFrequent ? 60 : 0)
            let bottomInset = (isScrollMode ? 24 : DesignSystem.Spacing.pageIndicatorBottomArea) + dockBottomInset

            let metrics = GridMetrics(
                containerSize: size,
                rows: viewModel.preferences.rows,
                columns: viewModel.preferences.columns,
                iconSize: CGFloat(viewModel.preferences.iconSize),
                labelFontSize: CGFloat(viewModel.preferences.labelFontSize),
                topInset: topInset,
                bottomInset: bottomInset
            )

            let _ = syncMetrics(metrics)

            let passthroughRects = computePassthroughRects(
                size: size,
                searchTopPadding: searchTopPadding,
                hasFrequent: hasFrequent,
                dockBottomInset: dockBottomInset,
                showPageDots: !viewModel.isSearching && !isScrollMode && viewModel.pageCount > 1
            )

            ZStack {
                // 1. 背景层：使用 Equatable + 固定 frame 裁切锁定像素，确保文件夹发散展开/收回时背景纹丝不动、零抖动
                Group {
                    if isWindowMode {
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.panel, style: .continuous)
                            .fill(DesignSystem.Palette.windowGradient.opacity(reduceTransparency ? 1 : 0.82))
                            .novaGlass(
                                in: RoundedRectangle(cornerRadius: DesignSystem.Radius.panel, style: .continuous),
                                darkness: 0.15,
                                isSnapshotMode: isSnapshot
                            )
                    } else {
                        BackgroundView(
                            style: viewModel.preferences.backgroundStyle,
                            wallpaper: viewModel.wallpaper,
                            dimAmount: viewModel.preferences.dimAmount,
                            isSnapshotMode: isSnapshot
                        )
                        .equatable()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                    }
                }
                .opacity(Double(progress))

                // 独立的透明空白点击承接层
                if !isSnapshot {
                    Color.white.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            handleBackgroundTap()
                        }
                }

                // 2. 主内容容器：跟随手势进度同步做景深缩放与淡入淡出
                let isFolderOpen = (viewModel.openFolderID != nil)
                let hideMainGridForFolder = viewModel.isFolderExpanded
                ZStack {
                    // 主网格、搜索栏与页码在文件夹发散展开时同步淡出，在缩回原位时同步柔和归位
                    ZStack {
                        if viewModel.isSearching {
                            SearchResultsView(
                                viewModel: viewModel,
                                interaction: interaction,
                                metrics: metrics,
                                isSnapshotMode: isSnapshot,
                                onBackgroundTap: handleBackgroundTap
                            )
                            .transition(.opacity)
                        } else if isScrollMode {
                            scrollableGridContent(metrics: metrics, isSnapshot: isSnapshot)
                                .padding(.top, topInset)
                                .padding(.bottom, bottomInset)
                        } else {
                            PagedGrid(viewModel: viewModel, metrics: metrics, isSnapshot: isSnapshot)
                        }

                        // 顶部搜索栏 + 可选常用应用条
                        VStack(spacing: DesignSystem.Spacing.md) {
                            SearchBarView(viewModel: viewModel)
                                .padding(.top, searchTopPadding)

                            if hasFrequent {
                                FrequentRowView(
                                    apps: viewModel.frequentApps,
                                    interaction: interaction,
                                    isSnapshotMode: isSnapshot
                                )
                                .frame(maxWidth: min(size.width * 0.78, 860))
                            }

                            Spacer(minLength: 0)
                        }

                        // 底部页码指示胶囊
                        if !viewModel.isSearching && !isScrollMode {
                            VStack {
                                Spacer(minLength: 0)
                                PageIndicatorView(
                                    pageCount: viewModel.pageCount,
                                    currentPage: viewModel.currentPage,
                                    isSnapshotMode: isSnapshot
                                ) { selectedPage in
                                    viewModel.goToPage(selectedPage)
                                }
                                .padding(.bottom, 22 + dockBottomInset)
                            }
                        }

                        // 全屏 AppKit 指针输入层（分页模式）
                        if !isSnapshot && !isScrollMode && !viewModel.isSearching && !isFolderOpen && viewModel.dialog == nil {
                            InputCaptureView(
                                controller: interaction,
                                passthroughRects: passthroughRects + (viewModel.isEditMode ? editBadgeRects : [])
                            )
                            .frame(width: size.width, height: size.height)
                        }
                    }
                    .environment(\.darkTileLabels, viewModel.wallpaper?.needsDarkLabels(dimAmount: viewModel.preferences.dimAmount) == true)
                    .geometryGroup()
                    .compositingGroup()
                    .opacity(hideMainGridForFolder ? 0.0 : 1.0)
                    .allowsHitTesting(!isFolderOpen)
                    .accessibilityHidden(isFolderOpen)
                    .animation(
                        isSnapshot ? nil : .easeOut(duration: 0.16 / max(0.5, viewModel.preferences.animationSpeed)),
                        value: hideMainGridForFolder
                    )

                    // 编辑模式底部退出按钮提示
                    if viewModel.isEditMode && !isSnapshot && !isFolderOpen {
                        VStack {
                            Spacer(minLength: 0)
                            Button {
                                withAnimation(DesignSystem.Motion.quick) {
                                    viewModel.isEditMode = false
                                }
                            } label: {
                                Text(L("common.done"))
                                    .font(DesignSystem.Typography.toast)
                                    .foregroundStyle(DesignSystem.Palette.labelPrimary)
                                    .padding(.horizontal, 22)
                                    .padding(.vertical, 8)
                                    .novaGlass(in: Capsule(), darkness: 0.30, isSnapshotMode: false)
                            }
                            .buttonStyle(.plain)
                            .padding(.bottom, 64 + dockBottomInset)
                        }
                    }

                    // 框选矩形
                    if let marquee = viewModel.marqueeSelection {
                        MarqueeView(marquee: marquee)
                    }

                    FolderOverlay(viewModel: viewModel, interaction: interaction, size: size)

                    // 拖拽跟手浮层（置于最顶层）
                    if let drag = viewModel.dragSession {
                        DragOverlayView(
                            session: drag,
                            viewModel: viewModel,
                            iconSize: isScrollMode ? min(max(metrics.effectiveIconSize, 48), 92) : metrics.effectiveIconSize
                        )
                    }

                    // 底部 Toast 轻提示
                    if let toast = viewModel.toastMessage {
                        VStack {
                            Spacer(minLength: 0)
                            ToastView(message: toast, isSnapshotMode: isSnapshot)
                                .padding(.bottom, 68 + dockBottomInset)
                        }
                    }
                }
                .allowsHitTesting(viewModel.dialog == nil)
                .accessibilityHidden(viewModel.dialog != nil)
                .overlay {
                    if let dialog = viewModel.dialog {
                        LauncherDialogView(dialog: dialog, viewModel: viewModel)
                    }
                }
                .scaleEffect(contentScale)
                .opacity(contentOpacity)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .coordinateSpace(name: "launcherRoot")
            .onPreferenceChange(EditBadgeRects.self) { rects in
                editBadgeRects = rects
            }
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: viewModel.preferences.backgroundStyle) { _, _ in viewModel.refreshWallpaper() }
        .onChange(of: viewModel.preferences.customBackgroundPath) { _, _ in viewModel.refreshWallpaper() }
        .onChange(of: viewModel.preferences.blurRadius) { _, _ in viewModel.refreshWallpaper() }
        .onChange(of: viewModel.library.layoutRevision) { _, _ in viewModel.refreshAfterLibraryChange() }
        .onChange(of: viewModel.preferences.showHiddenInSearch) { _, _ in viewModel.recomputeSearchResults() }
        .onChange(of: viewModel.pageCount) { _, _ in viewModel.clampCurrentPage() }
        .ignoresSafeArea()
    }

    private func computePassthroughRects(
        size: CGSize,
        searchTopPadding: CGFloat,
        hasFrequent: Bool,
        dockBottomInset: CGFloat,
        showPageDots: Bool
    ) -> [CGRect] {
        var rects: [CGRect] = []

        let sw = DesignSystem.Spacing.searchBarWidth + 12
        let sh = DesignSystem.Spacing.searchBarHeight + 8
        rects.append(CGRect(
            x: (size.width - sw) / 2,
            y: searchTopPadding - 4,
            width: sw,
            height: sh
        ))

        if hasFrequent {
            let fw = min(size.width * 0.78, 860)
            rects.append(CGRect(
                x: (size.width - fw) / 2,
                y: searchTopPadding + DesignSystem.Spacing.searchBarHeight + 8,
                width: fw,
                height: 52
            ))
        }

        if showPageDots {
            let pw = max(80, CGFloat(viewModel.pageCount) * 18 + 36)
            let ph: CGFloat = 34
            rects.append(CGRect(
                x: (size.width - pw) / 2,
                y: size.height - dockBottomInset - 22 - ph,
                width: pw,
                height: ph
            ))
        }

        return rects
    }

    private func syncMetrics(_ metrics: GridMetrics) -> Bool {
        interaction.currentMetrics = metrics
        return true
    }

    private func handleBackgroundTap() {
        if viewModel.isEditMode {
            withAnimation(DesignSystem.Motion.quick) { viewModel.isEditMode = false }
        } else if viewModel.openFolderID != nil {
            viewModel.closeOpenFolder()
        } else if viewModel.preferences.clickEmptyToClose {
            viewModel.onRequestDismiss?()
        }
    }

    /// 全屏滚动模式 & 现代窗口模式的垂直滚动网格（悬停状态完全局部化，零全局 Diff）
    @ViewBuilder
    private func scrollableGridContent(metrics: GridMetrics, isSnapshot: Bool) -> some View {
        let allItems = viewModel.displayPages.flatMap { $0 }
        let cols = max(3, viewModel.preferences.columns)
        let iconSize = min(max(metrics.effectiveIconSize, 48), 92)
        let inset = max(36, metrics.horizontalPadding * 0.72)
        let spacing = ScrollGridMetrics.columnSpacing
        let width = (metrics.containerSize.width - 2 * inset - spacing * CGFloat(cols - 1)) / CGFloat(cols)
        let labelMaxW = width - 12
        let cell = CGSize(width: width, height: DesignSystem.Metrics.tileHeight(
            iconSize: iconSize, labelSize: metrics.labelFontSize, showLabels: viewModel.preferences.showLabels
        ))
        let step = CGSize(width: width + spacing, height: cell.height + ScrollGridMetrics.rowSpacing)
        let drag = viewModel.dragSession
        let minContentHeight = max(200, metrics.gridRect.height)

        let gridBody = ZStack(alignment: .top) {
            Color.white.opacity(0.001)
                .frame(maxWidth: .infinity, minHeight: minContentHeight)
                .contentShape(Rectangle())
                .onTapGesture {
                    handleBackgroundTap()
                }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: cols),
                spacing: ScrollGridMetrics.rowSpacing
            ) {
                ForEach(Array(allItems.enumerated()), id: \.element.id) { index, item in
                    let lift = drag.flatMap { session -> CGSize? in
                        guard session.leadItemID == item.id, let grid = interaction.scrollGrid else { return nil }
                        let center = grid.center(of: index)
                        return CGSize(width: session.previewCenter.x - center.x, height: session.previewCenter.y - center.y)
                    }
                    ZStack {
                        switch item {
                        case .app(let appID):
                            if let app = viewModel.library.appsByID[appID] {
                                ScrollableAppCell(app: app, itemID: item.id, iconSize: iconSize,
                                                  labelMaxW: labelMaxW, isSnapshot: isSnapshot,
                                                  viewModel: viewModel, interaction: interaction)
                            }
                        case .folder(let folder):
                            ScrollableFolderCell(folder: folder, interaction: interaction, itemID: item.id,
                                                 iconSize: iconSize, labelMaxW: labelMaxW,
                                                 isSnapshot: isSnapshot, viewModel: viewModel)
                        }
                    }
                    .frame(height: cell.height)
                    .modifier(ReorderMotion(index: index, columns: cols, step: step, lift: lift,
                                            speed: viewModel.preferences.animationSpeed,
                                            dragging: drag != nil && !isSnapshot))
                    .background {
                        if item.folderValue != nil {
                            GeometryReader { geo in
                                let frame = geo.frame(in: .named("launcherRoot"))
                                let icon = CGRect(x: frame.midX - iconSize / 2, y: frame.minY + 8,
                                                  width: iconSize, height: iconSize)
                                Color.clear.preference(key: ScrollFolderFrames.self, value: [item.id: icon])
                            }
                        }
                    }
                }
            }
            .onGeometryChange(for: ScrollGridMetrics.self) { geo in
                ScrollGridMetrics(origin: geo.frame(in: .named("launcherRoot")).origin, columns: cols,
                                  cell: cell)
            } action: { grid in
                guard !isSnapshot else { return }
                interaction.scrollGrid = grid
            }
            .padding(.horizontal, inset)
            .padding(.vertical, 12)
            .geometryGroup()
        }

        if isSnapshot {
            gridBody
                .frame(width: metrics.containerSize.width, height: metrics.gridRect.height, alignment: .top)
                .clipped()
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                gridBody
            }
            .onPreferenceChange(ScrollFolderFrames.self) { frames in
                interaction.scrollFolderFrames = frames
            }
        }
    }
}

/// 记录滚动视口下实际渲染的文件夹图标，坐标与面板拖动事件一致。
private struct ScrollFolderFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

/// 滚动模式下的独立应用单元格：局部悬停状态避免触发整屏重绘
private struct ScrollableAppCell: View {
    let app: AppRecord
    let itemID: String
    let iconSize: CGFloat
    let labelMaxW: CGFloat
    let isSnapshot: Bool
    let viewModel: LauncherViewModel

    let interaction: InteractionController

    @State private var dragStarted = false
    @State private var isHovered: Bool = false

    var body: some View {
        let layout = viewModel.library.layout
        AppTileView(
            app: app,
            displayName: layout.displayName(for: app),
            customIconFile: layout.customizations[app.id]?.customIconFile,
            iconSize: iconSize,
            maxLabelWidth: labelMaxW,
            labelFontSize: CGFloat(viewModel.preferences.labelFontSize),
            showLabel: viewModel.preferences.showLabels,
            isRunning: viewModel.library.isRunning(app),
            isNew: viewModel.library.showsNewBadge(app.id),
            isHovered: isHovered && viewModel.dragSession == nil,
            isPressed: false,
            isSelected: viewModel.selectedItemIDs.contains(itemID),
            isFocused: false,
            isSnapshotMode: isSnapshot,
            iconProvider: viewModel.library.iconProvider
        )
        .onHover { hovering in
            isHovered = hovering
            if hovering { interaction.trackBadgeHover(app.id) }
            else { interaction.cancelBadgeHover(for: app.id) }
        }
        .onDisappear { interaction.cancelBadgeHover(for: app.id) }
        .onTapGesture { interaction.activateTile(app) }
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("launcherRoot"))
                .onChanged { value in
                    guard !dragStarted else { return }
                    dragStarted = true
                    interaction.beginScrollableAppDrag(appID: app.id, from: value.startLocation, at: value.location)
                }
                .onEnded { _ in dragStarted = false }
        )
        .modifier(EditableAppTile(app: app, interaction: interaction,
                                  lifted: viewModel.dragSession?.leadItemID == itemID))
        .overlay {
            if !isSnapshot { ItemMenuOverlay(item: .app(app.id), interaction: interaction) }
        }
    }
}

/// 滚动模式下的独立文件夹单元格：精确捕获当前屏幕中心点，供文件夹从原位发散展开与缩回
private struct ScrollableFolderCell: View {
    let folder: Folder
    let interaction: InteractionController
    let itemID: String
    let iconSize: CGFloat
    let labelMaxW: CGFloat
    let isSnapshot: Bool
    let viewModel: LauncherViewModel

    @State private var isHovered: Bool = false
    @State private var tileCenterInRoot: CGPoint?
    @GestureState private var isPressed = false

    var body: some View {
        FolderTileView(
            folder: folder,
            library: viewModel.library,
            iconSize: iconSize,
            maxLabelWidth: labelMaxW,
            isHovered: isHovered && viewModel.dragSession == nil,
            isPressed: isPressed && viewModel.dragSession == nil,
            isSelected: viewModel.selectedItemIDs.contains(itemID),
            isDropTarget: viewModel.dragSession?.dropFolderTargetID == itemID,
            isSnapshotMode: isSnapshot
        )
        .background(
            GeometryReader { tileGeo in
                let frame = tileGeo.frame(in: .named("launcherRoot"))
                Color.clear
                    .onAppear {
                        tileCenterInRoot = CGPoint(x: frame.midX, y: frame.midY)
                    }
                    .onChange(of: frame) { _, newFrame in
                        tileCenterInRoot = CGPoint(x: newFrame.midX, y: newFrame.midY)
                    }
            }
        )
        .onHover { isHovered = $0 }
        .onTapGesture {
            viewModel.openFolder(folder.id, from: tileCenterInRoot)
        }
        // 只读取按压状态，点击和滚动仍由原手势处理。
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($isPressed) { value, pressed, _ in
                    pressed = hypot(value.translation.width, value.translation.height) < 8
                }
        )
        .overlay {
            if !isSnapshot { ItemMenuOverlay(item: .folder(folder), interaction: interaction) }
        }
    }
}

/// 跟手位移只由分页容器读取，不让每个图标订阅触控板的连续变化。
private struct PagedGrid: View {
    let viewModel: LauncherViewModel
    let metrics: GridMetrics
    let isSnapshot: Bool

    var body: some View {
        let pages = viewModel.displayPages
        let total = pages.count
        let current = min(max(0, viewModel.currentPage), max(0, total - 1))
        let range = PageWindow.indices(current: current, count: total)

        ZStack(alignment: .topLeading) {
            ForEach(range, id: \.self) { pageIdx in
                let offsetX = CGFloat(pageIdx - current) * metrics.containerSize.width
                PageView(
                    items: pages.indices.contains(pageIdx) ? pages[pageIdx] : [],
                    metrics: metrics,
                    viewModel: viewModel,
                    isSnapshotMode: isSnapshot
                )
                .geometryGroup()
                .accessibilityHidden(pageIdx != current)
                .offset(x: offsetX)
            }
        }
        .geometryGroup()
        .offset(x: viewModel.pageDragOffset)
        .animation(
            isSnapshot ? nil : DesignSystem.Motion.scaled(DesignSystem.Motion.standard, speed: viewModel.preferences.animationSpeed),
            value: viewModel.currentPage
        )
    }
}

/// 在首尾两页之间来回滑动也复用同一组页面，避免刚松手就创建一整页新图标。
enum PageWindow {
    static func indices(current: Int, count: Int) -> ClosedRange<Int> {
        let last = max(0, count - 1)
        let start = min(max(0, current - 1), max(0, last - 2))
        return start...min(last, start + 2)
    }
}
