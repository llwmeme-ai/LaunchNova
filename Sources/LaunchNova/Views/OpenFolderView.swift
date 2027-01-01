import SwiftUI
import LaunchNovaCore

/// 每个打开的文件夹独占一份坐标。普通滚动只记下位置，开始拖动时读取最新值。
final class FolderScrollOffset {
    var y: CGFloat = 0
}

/// 展开的文件夹通透玻璃面板：
/// - 从被点击文件夹的精确屏幕中心发散展开到屏幕中央，关闭时原路聚拢飞回原位
/// - 中性磨砂材质透出背后的壁纸，按可见应用行数收紧面板
/// - 支持触控板双指上下平滑滚动、标题内联编辑、拖出边界移出文件夹与局部悬停优化
struct OpenFolderView: View {
    let folder: Folder
    @Bindable var viewModel: LauncherViewModel
    let interaction: InteractionController
    let containerSize: CGSize

    @FocusState private var isTitleFocused: Bool
    @State private var scrollOffset = FolderScrollOffset()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var visibleApps: [AppRecord] {
        // 拖动预览直接在当前宿主内更新，避免每经过一格就替换 NSHostingView 的根视图。
        let displayed = viewModel.dragPreviewLayout?.folder(withID: folder.id) ?? folder
        return viewModel.library.layout.visibleAppIDs(in: displayed)
            .compactMap { viewModel.library.appsByID[$0] }
    }

    /// 壁纸缓存中已有模糊时，降低第二层材质的覆盖度，保留原来的色块和明暗。
    private var materialOpacity: Double {
        guard let wallpaper = viewModel.wallpaper,
              !wallpaper.needsDarkLabels(dimAmount: viewModel.preferences.dimAmount) else { return 1 }
        return 1 - 0.68 * min(1, viewModel.preferences.blurRadius / 36)
    }

    private var rimGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(0.50),
                Color.white.opacity(0.24),
                Color.white.opacity(0.38)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var folderTitle: some View {
        TextField("", text: Binding(
            get: { viewModel.title(for: folder) },
            set: { viewModel.editFolderTitle($0, for: folder.id) }
        ))
            .textFieldStyle(.plain)
            .font(DesignSystem.Typography.folderTitle)
            .foregroundStyle(DesignSystem.Palette.labelPrimary)
            .shadow(color: DesignSystem.Palette.labelShadow, radius: 2, x: 0, y: 1)
            .multilineTextAlignment(.center)
            .focused($isTitleFocused)
            .onSubmit {
                viewModel.commitFolderTitle(for: folder.id)
                isTitleFocused = false
            }
            .padding(.horizontal, 32)
    }

    var body: some View {
        let apps = visibleApps
        let visibleIDs = apps.map(\.id)
        let metrics = FolderPanelMetrics(
            container: containerSize, appCount: apps.count,
            iconSize: CGFloat(viewModel.preferences.iconSize),
            labelSize: CGFloat(viewModel.preferences.labelFontSize),
            showLabels: viewModel.preferences.showLabels
        )
        let column = GridItem(.fixed(metrics.cellWidth), spacing: FolderPanelMetrics.columnSpacing)
        let columns = min(FolderPanelMetrics.columns, max(1, apps.count))
        let drag = viewModel.dragSession
        let liftedID = drag?.folder?.id == folder.id ? drag?.folder?.appID : nil
        let direction = metrics.scrollDirection(at: liftedID == nil ? nil : drag?.currentPoint)

        let panelShape = RoundedRectangle(cornerRadius: DesignSystem.Radius.panel, style: .continuous)

        ZStack {
            // 完全透明的外部点击承接层：绝不压暗、不给背景蒙灰，保持与主画布 100% 一致的通透亮度
            Color.white.opacity(0.001)
                .frame(width: containerSize.width, height: containerSize.height)
                .contentShape(Rectangle())
                .onTapGesture {
                    if viewModel.isEditMode {
                        viewModel.isEditMode = false
                    } else {
                        viewModel.closeOpenFolder()
                    }
                }

            VStack(spacing: 0) {
                if !metrics.isSingleRow {
                    folderTitle
                        .padding(.top, DesignSystem.Spacing.md)
                        .frame(height: FolderPanelMetrics.headerHeight)
                }

                // 原生垂直滚动网格：支持触控板双指上下滑动与惯性回弹
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(
                        columns: Array(repeating: column, count: columns),
                        spacing: FolderPanelMetrics.rowSpacing
                    ) {
                        ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                            FolderInnerAppCell(
                                app: app,
                                folder: folder,
                                metrics: metrics,
                                visibleIDs: visibleIDs,
                                scrollOffset: scrollOffset,
                                isLifted: liftedID == app.id,
                                viewModel: viewModel,
                                interaction: interaction
                            )
                            .frame(height: metrics.rowHeight)
                            .modifier(ReorderMotion(index: index, columns: columns, step: metrics.step,
                                                    lift: liftedID == app.id ? drag?.folderTileOffset : nil,
                                                    speed: viewModel.preferences.animationSpeed,
                                                    dragging: liftedID != nil && !viewModel.isSnapshotMode))
                        }
                    }
                    .geometryGroup()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, FolderPanelMetrics.gridInset)
                    .background {
                        if viewModel.isEditMode {
                            Color.clear.contentShape(Rectangle())
                                .onTapGesture { viewModel.isEditMode = false }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .modifier(FolderScrollControl(direction: direction, folderID: folder.id,
                                              metrics: metrics, offset: scrollOffset, viewModel: viewModel))
                .onScrollGeometryChange(for: CGFloat.self) { $0.visibleRect.minY } action: { _, y in
                    scrollOffset.y = y
                    interaction.folderDidScroll(folder.id, to: y)
                }
                .frame(height: metrics.viewportHeight)
                .modifier(VerticalScrollHint(footerHeight: metrics.footerHeight))
            }
            .frame(width: metrics.panelRect.width, height: metrics.panelRect.height)
            .background {
                if reduceTransparency {
                    panelShape.fill(Color(white: 0.22))
                } else {
                    panelShape.fill(.ultraThinMaterial).opacity(materialOpacity)
                    panelShape.fill(Color(white: 0.17).opacity(0.18))
                }
                if let tint = Color(hex: folder.colorHex) {
                    panelShape.fill(tint.opacity(0.08))
                }
                panelShape.fill(LinearGradient(
                    colors: [.white.opacity(0.09), .white.opacity(0.025), .black.opacity(0.045)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
            }
            .clipShape(panelShape)
            .overlay(
                panelShape
                    .strokeBorder(rimGradient, lineWidth: 0.85)
                    .allowsHitTesting(false)
            )
            .compositingGroup()
            .shadow(
                color: Color.black.opacity(0.16),
                radius: 22,
                x: 0,
                y: 8
            )
            .overlay(alignment: .top) {
                if metrics.isSingleRow {
                    folderTitle.offset(y: -56)
                }
            }
        }
        .frame(width: containerSize.width, height: containerSize.height)
        .coordinateSpace(name: "launcherRoot")
        .environment(\.colorScheme, .dark)
    }
}

/// 文件夹内部单个应用单元格：悬停状态完全隔离在本地 @State，杜绝划过图标触发主视图树 Diff
private struct FolderInnerAppCell: View {
    let app: AppRecord
    let folder: Folder
    let metrics: FolderPanelMetrics
    let visibleIDs: [String]
    let scrollOffset: FolderScrollOffset
    let isLifted: Bool
    let viewModel: LauncherViewModel
    let interaction: InteractionController

    @State private var isHovered: Bool = false
    @State private var dragStarted = false

    var body: some View {
        let layout = viewModel.library.layout
        AppTileView(
            app: app,
            displayName: layout.displayName(for: app),
            customIconFile: layout.customizations[app.id]?.customIconFile,
            iconSize: metrics.iconSize,
            maxLabelWidth: metrics.cellWidth - 12,
            labelFontSize: CGFloat(viewModel.preferences.labelFontSize),
            showLabel: viewModel.preferences.showLabels,
            hideLabelDuringDrag: isLifted,
            isRunning: viewModel.library.isRunning(app),
            isNew: viewModel.library.showsNewBadge(app.id),
            isHovered: isHovered && viewModel.dragSession == nil,
            isPressed: false,
            isSelected: false,
            isFocused: false,
            isSnapshotMode: viewModel.isSnapshotMode,
            iconProvider: viewModel.library.iconProvider
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            if hovering { interaction.trackBadgeHover(app.id, folderID: folder.id) }
            else { interaction.cancelBadgeHover(for: app.id) }
        }
        .onDisappear { interaction.cancelBadgeHover(for: app.id) }
        .onTapGesture { interaction.activateTile(app) }
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named("launcherRoot"))
                .onChanged { value in
                    guard !dragStarted else { return }
                    dragStarted = true
                    interaction.beginFolderDrag(appID: app.id, folderID: folder.id, from: value.startLocation,
                                                at: value.location, metrics: metrics, visibleIDs: visibleIDs,
                                                scrollOffset: scrollOffset.y)
                }
                .onEnded { _ in dragStarted = false }
        )
        .modifier(EditableAppTile(app: app, interaction: interaction, lifted: isLifted))
        .contextMenu {
            Button(L("context.open")) { viewModel.launchApp(app) }
            if viewModel.library.showsNewBadge(app.id) {
                Button(L("context.clear_new_badge")) { viewModel.library.clearNewBadges([app.id]) }
            }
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

/// 将滚动位置的双向绑定留在滚动容器，普通滚动不重新生成应用数组和网格参数。
private struct FolderScrollControl: ViewModifier {
    let direction: Int
    let folderID: UUID
    let metrics: FolderPanelMetrics
    let offset: FolderScrollOffset
    let viewModel: LauncherViewModel
    @State private var scrollPosition = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($scrollPosition)
            .task(id: direction) {
                guard direction != 0 else { return }
                // 短暂经过边缘时仍可直接拖出，停住才向上下滚动。
                try? await Task.sleep(for: .milliseconds(280))
                while !Task.isCancelled, viewModel.dragSession?.folder?.inside == true,
                      viewModel.openFolderID == folderID {
                    let next = min(metrics.maxScroll, max(0, offset.y + CGFloat(direction) * 5))
                    guard abs(next - offset.y) > 0.1 else { return }
                    scrollPosition.scrollTo(y: next)
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
    }
}
