import SwiftUI
import LaunchNovaCore

/// 单页应用网格：基于 GridMetrics 显式 .position() 定位（不使用 LazyVGrid）
/// 指针交互由上层 AppKit InputCaptureView 接管；编辑模式角标按钮直接响应点击
struct PageView: View {
    let items: [LayoutItem]
    let metrics: GridMetrics
    let viewModel: LauncherViewModel
    let isSnapshotMode: Bool

    var body: some View {
        let drag = viewModel.dragSession
        let draggedSet = Set(drag?.itemIDs ?? [])
        let dropTargetID = viewModel.dragSession?.dropFolderTargetID

        ZStack(alignment: .topLeading) {
            Color.clear

            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                let center = metrics.center(forIndex: idx)
                let isBeingDragged = draggedSet.contains(item.id)
                let isDropTarget = (dropTargetID == item.id)
                let lift = drag.flatMap { session -> CGSize? in
                    guard isBeingDragged else { return nil }
                    return CGSize(width: session.previewCenter.x - center.x, height: session.previewCenter.y - center.y)
                }

                let isAppItem = (item.appIDValue != nil)
                tileView(for: item, isDropTarget: isDropTarget)
                    .accessibilityAction {
                        switch item {
                        case .app(let id):
                            if let app = viewModel.library.appsByID[id] { viewModel.launchApp(app) }
                        case .folder(let folder):
                            viewModel.openFolder(folder.id, from: metrics.iconCenter(forIndex: idx))
                        }
                    }
                    .editJiggle(active: isAppItem && viewModel.isEditMode && !isSnapshotMode && !isBeingDragged, seed: item.id)
                    .overlay(alignment: .topLeading) {
                        if viewModel.isEditMode && !isSnapshotMode && !isBeingDragged {
                            if case .app(let id) = item, let app = viewModel.library.appsByID[id] {
                                EditAppBadge(app: app, viewModel: viewModel)
                            }
                        }
                    }
                    .modifier(ReorderMotion(index: idx, columns: metrics.columns,
                                            step: CGSize(width: metrics.cellWidth, height: metrics.cellHeight),
                                            lift: lift, speed: viewModel.preferences.animationSpeed,
                                            dragging: drag != nil && !isSnapshotMode))
                    .position(x: center.x, y: center.y)
            }
        }
        .frame(width: metrics.containerSize.width, height: metrics.containerSize.height)
    }

    @ViewBuilder
    private func tileView(for item: LayoutItem, isDropTarget: Bool) -> some View {
        let layout = viewModel.library.layout
        let iconSize = metrics.effectiveIconSize
        let labelMaxW = metrics.cellWidth - 16
        let labelFontSize = CGFloat(viewModel.preferences.labelFontSize)
        let showLabels = viewModel.preferences.showLabels

        switch item {
        case .app(let appID):
            if let app = viewModel.library.appsByID[appID] {
                AppTileView(
                    app: app,
                    displayName: layout.displayName(for: app),
                    customIconFile: layout.customizations[appID]?.customIconFile,
                    iconSize: iconSize,
                    maxLabelWidth: labelMaxW,
                    labelFontSize: labelFontSize,
                    showLabel: showLabels,
                    isRunning: viewModel.library.isRunning(app),
                    isNew: viewModel.library.showsNewBadge(appID),
                    isHovered: viewModel.hoveredItemID == item.id,
                    isPressed: viewModel.pressedItemID == item.id,
                    isSelected: viewModel.selectedItemIDs.contains(item.id),
                    isFocused: isDropTarget,
                    isSnapshotMode: isSnapshotMode,
                    iconProvider: viewModel.library.iconProvider
                )
                .scaleEffect(isDropTarget ? 1.08 : 1.0)
            }

        case .folder(let folder):
            FolderTileView(
                folder: folder,
                library: viewModel.library,
                iconSize: iconSize,
                maxLabelWidth: labelMaxW,
                isHovered: viewModel.hoveredItemID == item.id && viewModel.dragSession == nil,
                isPressed: viewModel.pressedItemID == item.id,
                isSelected: viewModel.selectedItemIDs.contains(item.id),
                isDropTarget: isDropTarget,
                isSnapshotMode: isSnapshotMode
            )
        }
    }
}

/// 编辑时只有角标按钮透传，图标本身仍交给拖动控制器。
struct EditBadgeRects: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

/// 除分页网格外，应用单元格共用原位长按。角标留在手势外层，点击不会触发底下的应用。
struct EditableAppTile: ViewModifier {
    let app: AppRecord
    let interaction: InteractionController
    var compact = false
    var lifted = false

    func body(content: Content) -> some View {
        let model = interaction.viewModel
        let editing = model.isEditMode && !model.isSnapshotMode && !lifted
        content
            .simultaneousGesture(
                LongPressGesture(minimumDuration: InteractionController.editHoldDuration,
                                 maximumDistance: InteractionController.clickTolerance)
                    .onEnded { _ in interaction.recognizeTileHold() },
                isEnabled: !model.isSnapshotMode && !model.isEditMode
            )
            .editJiggle(active: editing, seed: app.id)
            .overlay(alignment: .topLeading) {
                if editing {
                    EditAppBadge(app: app, viewModel: model, compact: compact)
                }
            }
    }
}

struct EditAppBadge: View {
    let app: AppRecord
    let viewModel: LauncherViewModel
    var compact = false

    var body: some View {
        Button {
            if app.isSystemApp {
                let updated = LayoutEngine.setHidden(
                    viewModel.library.layout,
                    appIDs: [app.id],
                    hidden: true,
                    capacity: viewModel.preferences.pageCapacity
                )
                viewModel.applyLayoutChange(updated)
            } else {
                viewModel.onRequestUninstall?(app)
            }
        } label: {
            Image(systemName: app.isSystemApp ? "minus" : "xmark")
                .font(.system(size: compact ? 8 : 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: compact ? 16 : 22, height: compact ? 16 : 22)
                .background(Circle().fill(Color.black.opacity(0.62)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(app.isSystemApp ? L("context.hide") : L("context.uninstall"))
        .background {
            if !compact, viewModel.preferences.displayMode == .fullScreenPaged,
               !viewModel.isSearching, viewModel.openFolderID == nil {
                GeometryReader { geo in
                    Color.clear.preference(key: EditBadgeRects.self, value: [geo.frame(in: .named("launcherRoot"))])
                }
            }
        }
        .offset(x: compact ? -3 : 4, y: compact ? -3 : 2)
    }
}
