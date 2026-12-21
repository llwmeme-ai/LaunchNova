import SwiftUI
import LaunchNovaCore

/// 拖拽跟手浮层：放大 1.08 + 柔和投影，多选时右上角显示精致数量角标
struct DragOverlayView: View {
    let session: DragSessionState
    let viewModel: LauncherViewModel
    let iconSize: CGFloat
    @State private var lifted = false

    var body: some View {
        let count = session.itemIDs.count
        ZStack(alignment: .topTrailing) {
            previewContent
                .scaleEffect(session.dropFolderTargetID == nil ? (lifted ? 1.08 : 1) : 0.72)
                .opacity(session.dropFolderTargetID == nil ? 1 : 0.8)
                .animation(DesignSystem.Motion.quick, value: session.dropFolderTargetID)
                .shadow(color: DesignSystem.Palette.panelShadow, radius: 18, x: 0, y: 10)

            if count > 1 {
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                    .offset(x: 8, y: -8)
            }
        }
        .onAppear {
            withAnimation(DesignSystem.Motion.scaled(DesignSystem.Motion.quick, speed: viewModel.preferences.animationSpeed)) {
                lifted = true
            }
        }
        .position(session.previewCenter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var previewContent: some View {
        let layout = viewModel.library.layout
        if let item = findItem(id: session.leadItemID) {
            switch item {
            case .app(let appID):
                if let app = viewModel.library.appsByID[appID] {
                    AppTileView(
                        app: app,
                        displayName: layout.displayName(for: app),
                        customIconFile: layout.customizations[appID]?.customIconFile,
                        iconSize: session.folder?.metrics.iconSize ?? iconSize,
                        maxLabelWidth: session.folder.map { $0.metrics.cellWidth - 12 },
                        labelFontSize: CGFloat(viewModel.preferences.labelFontSize),
                        showLabel: viewModel.preferences.showLabels,
                        hideLabelDuringDrag: session.folder != nil,
                        isRunning: false,
                        isNew: false,
                        isHovered: false,
                        isPressed: false,
                        isSelected: false,
                        isFocused: false,
                        isSnapshotMode: false,
                        iconProvider: viewModel.library.iconProvider
                    )
                }
            case .folder(let folder):
                FolderTileView(
                    folder: folder,
                    appsByID: viewModel.library.appsByID,
                    customizations: layout.customizations,
                    iconSize: iconSize,
                    labelFontSize: CGFloat(viewModel.preferences.labelFontSize),
                    showLabel: viewModel.preferences.showLabels,
                    isHovered: false,
                    isPressed: false,
                    isSelected: false,
                    isDropTarget: false,
                    isSnapshotMode: false,
                    iconProvider: viewModel.library.iconProvider
                )
            }
        }
    }

    private func findItem(id: String) -> LayoutItem? {
        if let folder = session.folder { return .app(folder.appID) }
        let layout = viewModel.dragPreviewLayout ?? viewModel.library.layout
        for page in layout.pages {
            if let hit = page.first(where: { $0.id == id }) {
                return hit
            }
        }
        return nil
    }
}

/// ⌘ + 拖拽空白处产生的多选框选矩形
struct MarqueeView: View {
    let marquee: MarqueeSelectionState

    var body: some View {
        let r = marquee.rect
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
            )
            .frame(width: max(1, r.width), height: max(1, r.height))
            .position(x: r.midX, y: r.midY)
            .allowsHitTesting(false)
    }
}
