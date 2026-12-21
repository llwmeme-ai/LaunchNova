import SwiftUI
import LaunchNovaCore

/// 展开的文件夹通透玻璃面板：
/// - 从被点击文件夹的精确屏幕中心发散展开到屏幕中央，关闭时原路聚拢飞回原位
/// - 采用零透镜形变的通透晶体玻璃面（不变灰、不扭曲背后壁纸、彻底消除背景抖动）
/// - 支持触控板双指上下平滑滚动、标题内联编辑、拖出边界移出文件夹与局部悬停优化
struct OpenFolderView: View {
    let folder: Folder
    @Bindable var viewModel: LauncherViewModel
    let interaction: InteractionController
    let containerSize: CGSize

    @State private var editingTitle: String = ""
    @FocusState private var isTitleFocused: Bool

    private let columns = 4

    private var visibleApps: [AppRecord] {
        viewModel.library.layout.visibleAppIDs(in: folder)
            .compactMap { viewModel.library.appsByID[$0] }
    }

    private var rimGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(0.34),
                Color.white.opacity(0.12),
                Color.white.opacity(0.22)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        let panelW = min(max(560, containerSize.width * 0.50), 780)
        let panelH = min(max(440, containerSize.height * 0.58), 600)
        let panelRect = CGRect(
            x: (containerSize.width - panelW) / 2,
            y: (containerSize.height - panelH) / 2,
            width: panelW,
            height: panelH
        )
        let tintColor = Color(hex: folder.colorHex)
        let iconSize: CGFloat = min(84, max(64, CGFloat(viewModel.preferences.iconSize) * 0.85))
        let labelMaxW = max(iconSize + 32, (panelW - 96) / CGFloat(columns))

        // 计算从被点击文件夹中心到屏幕中心的起点偏移量
        let origin = viewModel.openFolderOrigin ?? CGPoint(x: containerSize.width / 2, y: containerSize.height / 2)
        let collapsedOffsetX = origin.x - containerSize.width / 2
        let collapsedOffsetY = origin.y - containerSize.height / 2
        let expanded = viewModel.isFolderExpanded
        let panelShape = RoundedRectangle(cornerRadius: DesignSystem.Radius.panel, style: .continuous)

        ZStack {
            // 完全透明的外部点击承接层：绝不压暗、不给背景蒙灰，保持与主画布 100% 一致的通透亮度
            Color.white.opacity(0.001)
                .frame(width: containerSize.width, height: containerSize.height)
                .contentShape(Rectangle())
                .onTapGesture {
                    commitTitleIfNeeded()
                    viewModel.closeOpenFolder()
                }

            VStack(spacing: DesignSystem.Spacing.md) {
                // 顶部固定：可直接编辑的文件夹标题
                TextField("", text: $editingTitle)
                    .textFieldStyle(.plain)
                    .font(DesignSystem.Typography.folderTitle)
                    .foregroundStyle(DesignSystem.Palette.labelPrimary)
                    .shadow(color: DesignSystem.Palette.labelShadow, radius: 2, x: 0, y: 1)
                    .multilineTextAlignment(.center)
                    .focused($isTitleFocused)
                    .onSubmit {
                        commitTitleIfNeeded()
                        isTitleFocused = false
                    }
                    .padding(.top, 24)
                    .padding(.horizontal, 32)

                // 原生垂直滚动网格：支持触控板双指上下滑动与惯性回弹
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns),
                        spacing: 20
                    ) {
                        ForEach(visibleApps, id: \.id) { app in
                            FolderInnerAppCell(
                                app: app,
                                folder: folder,
                                panelRect: panelRect,
                                iconSize: iconSize,
                                labelMaxW: labelMaxW,
                                viewModel: viewModel,
                                interaction: interaction
                            )
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: panelW, height: panelH)
            // 采用零透镜形变的清澈通透晶体玻璃面：既清透优雅不变灰，又绝不在缩放时拉扯扭曲背后壁纸
            .background {
                panelShape
                    .fill(tintColor?.opacity(0.18) ?? Color.white.opacity(0.09))
                    .background(panelShape.fill(Color.black.opacity(0.06)))
            }
            .clipShape(panelShape)
            .overlay(
                panelShape
                    .strokeBorder(rimGradient, lineWidth: 1.0)
                    .allowsHitTesting(false)
            )
            .compositingGroup()
            .shadow(
                color: Color.black.opacity(0.16),
                radius: 22,
                x: 0,
                y: 8
            )
            // 从被点击文件夹图标精确位置发散放大到中央，关闭时原路缩回
            .scaleEffect(expanded ? 1.0 : 0.18)
            .offset(
                x: expanded ? 0 : collapsedOffsetX,
                y: expanded ? 0 : collapsedOffsetY
            )
            .opacity(expanded ? 1.0 : 0.0)
            .animation(
                DesignSystem.Motion.scaled(
                    expanded
                        ? .spring(response: 0.30, dampingFraction: 0.86)
                        : .spring(response: 0.23, dampingFraction: 0.90),
                    speed: viewModel.preferences.animationSpeed
                ),
                value: expanded
            )
        }
        .frame(width: containerSize.width, height: containerSize.height)
        .onAppear {
            editingTitle = folder.name
            // 下一帧触发从文件夹原位发散展开的弹簧过渡
            DispatchQueue.main.async {
                viewModel.isFolderExpanded = true
            }
        }
        .onDisappear {
            commitTitleIfNeeded()
        }
    }

    private func commitTitleIfNeeded() {
        let trimmed = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != folder.name else { return }
        let updated = LayoutEngine.renameFolder(viewModel.library.layout, folderID: folder.id, name: trimmed)
        viewModel.applyLayoutChange(updated)
    }
}

/// 文件夹内部单个应用单元格：悬停状态完全隔离在本地 @State，杜绝划过图标触发主视图树 Diff
private struct FolderInnerAppCell: View {
    let app: AppRecord
    let folder: Folder
    let panelRect: CGRect
    let iconSize: CGFloat
    let labelMaxW: CGFloat
    let viewModel: LauncherViewModel
    let interaction: InteractionController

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
            isNew: layout.isAppNew(app.id),
            isHovered: isHovered,
            isPressed: false,
            isSelected: false,
            isFocused: false,
            isSnapshotMode: viewModel.isSnapshotMode,
            iconProvider: viewModel.library.iconProvider
        )
        .onHover { isHovered = $0 }
        .onTapGesture {
            viewModel.launchApp(app)
        }
        .gesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .onChanged { value in
                    let pt = value.location
                    if !panelRect.insetBy(dx: -10, dy: -10).contains(pt) {
                        interaction.beginExternalDragFromFolder(appID: app.id, folderID: folder.id, at: pt)
                    }
                }
        )
        .contextMenu {
            Button(L("context.open")) { viewModel.launchApp(app) }
            Button("移出文件夹") {
                let updated = LayoutEngine.removeFromFolder(
                    viewModel.library.layout,
                    appID: app.id,
                    folderID: folder.id,
                    toPage: viewModel.currentPage,
                    index: viewModel.preferences.pageCapacity,
                    capacity: viewModel.preferences.pageCapacity,
                    isVisibleIndex: true
                )
                viewModel.applyLayoutChange(updated)
                if updated.folder(withID: folder.id) == nil {
                    viewModel.dismissOpenFolderImmediately()
                }
            }
            Divider()
            Button(L("context.show_in_finder")) {
                viewModel.onRequestDismiss?()
                AppActions.showInFinder(app)
            }
            Button(L("context.hide")) {
                let updated = LayoutEngine.setHidden(
                    viewModel.library.layout,
                    appIDs: [app.id],
                    hidden: true,
                    capacity: viewModel.preferences.pageCapacity
                )
                viewModel.applyLayoutChange(updated)
            }
        }
    }
}
