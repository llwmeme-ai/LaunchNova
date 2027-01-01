import SwiftUI
import AppKit
import LaunchNovaCore

/// 文件夹名称和命中区域始终保持原位，只有图标参与交互动效。
struct FolderTileView: View {
    let folder: Folder
    let library: AppLibrary
    let iconSize: CGFloat
    var maxLabelWidth: CGFloat? = nil
    let isHovered: Bool
    let isPressed: Bool
    let isSelected: Bool
    let isDropTarget: Bool
    let isSnapshotMode: Bool

    var body: some View {
        VStack(spacing: iconSize < 48 ? 2 : DesignSystem.Spacing.iconToLabel) {
            FolderIconView(
                appIDs: folder.appIDs,
                colorHex: folder.colorHex,
                library: library,
                iconSize: iconSize,
                isHovered: isHovered,
                isPressed: isPressed,
                isDropTarget: isDropTarget,
                isSnapshotMode: isSnapshotMode
            )

            if library.preferences.showLabels {
                HStack(spacing: 4) {
                    if folder.appIDs.contains(where: { library.layout.isAppNew($0) && !library.layout.isAppHidden($0) }) {
                        Circle()
                            .fill(DesignSystem.Palette.newBadgeDot)
                            .frame(width: DesignSystem.Metrics.newBadgeDiameter,
                                   height: DesignSystem.Metrics.newBadgeDiameter)
                    }
                    Text(folder.name)
                        .novaTileLabel(size: CGFloat(library.preferences.labelFontSize))
                }
                .drawingGroup()
                .frame(maxWidth: maxLabelWidth ?? max(iconSize + 56, 152))
            }

            // 与 AppTileView 对齐底部运行点占位高度
            Color.clear
                .frame(
                    width: DesignSystem.Metrics.runningDotDiameter,
                    height: DesignSystem.Metrics.runningDotDiameter
                )
        }
        .padding(.vertical, iconSize < 48 ? 1 : 8)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(folder.name)
        .help(folder.name)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: DesignSystem.Radius.selectionPlate, style: .continuous)
                    .fill(DesignSystem.Palette.focusPlateFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.selectionPlate, style: .continuous)
                            .strokeBorder(DesignSystem.Palette.focusPlateBorder, lineWidth: 1)
                    )
            }
        }
    }
}

/// 启动台与外观设置共用同一个图标，底板、九宫格与拖入提示分别绘制。
struct FolderIconView: View {
    let appIDs: [String]
    let colorHex: String?
    let library: AppLibrary
    let iconSize: CGFloat
    let isHovered: Bool
    let isPressed: Bool
    let isDropTarget: Bool
    let isSnapshotMode: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Interaction: Equatable {
        case idle, hover(FolderHoverStyle), pressed, dropTarget

        var scale: CGFloat {
            switch self {
            case .dropTarget: return 1.07
            case .pressed: return DesignSystem.Metrics.pressedScale
            case .hover(.minimal): return DesignSystem.Metrics.hoverScale
            default: return 1
            }
        }
    }

    private var interaction: Interaction {
        if isDropTarget { return .dropTarget }
        if isPressed { return .pressed }
        if isHovered { return .hover(library.preferences.folderHoverStyle) }
        return .idle
    }

    var body: some View {
        let state = interaction
        let lifted = state == .hover(.layered)
        let shape = RoundedRectangle(cornerRadius: DesignSystem.Radius.icon(iconSize), style: .continuous)
        let animation = DesignSystem.Motion.scaled(
            isPressed || isDropTarget ? DesignSystem.Motion.quick : .easeInOut(duration: 0.20),
            speed: library.preferences.animationSpeed
        )

        ZStack {
            // 独立磨砂底板避免原生玻璃高光和自绘描边叠加，柔光只改变底色。
            plate(shape, glowing: state == .hover(.softGlow))
                .shadow(color: DesignSystem.Palette.iconShadow, radius: DesignSystem.Shadow.iconRadius,
                        y: DesignSystem.Shadow.iconY)

            miniGrid
                .drawingGroup()
                .scaleEffect(lifted ? DesignSystem.Metrics.hoverScale : 1)
                .shadow(color: .black.opacity(lifted ? 0.22 : 0), radius: iconSize * 0.024, y: iconSize * 0.016)

            if isDropTarget {
                shape.strokeBorder(DesignSystem.Palette.folderDropRing, lineWidth: 2)
            }
        }
        .frame(width: iconSize, height: iconSize)
        .scaleEffect(state.scale)
        .animation(isSnapshotMode || reduceMotion ? nil : animation, value: state)
    }

    private func plate(_ shape: RoundedRectangle, glowing: Bool) -> some View {
        ZStack {
            if reduceTransparency {
                shape.fill(DesignSystem.Palette.slate)
            } else if !isSnapshotMode {
                shape.fill(.ultraThinMaterial).opacity(0.32)
            }
            if let tint = Color(hex: colorHex) {
                shape.fill(tint.opacity(0.28))
            } else if !reduceTransparency {
                shape.fill(Color.black.opacity(isSnapshotMode ? 0.22 : 0.10))
            }
            shape.fill(LinearGradient(
                colors: [.white.opacity(0.13), .white.opacity(0.04)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            shape.fill(Color.white.opacity(glowing ? 0.12 : 0))
        }
        .compositingGroup()
    }

    private var miniGrid: some View {
        let apps = appIDs.prefix(9).compactMap { library.appsByID[$0] }
        let innerPad = iconSize * 0.115
        let spacing = iconSize * 0.045
        let miniSize = (iconSize - innerPad * 2 - spacing * 2) / 3

        return VStack(spacing: spacing) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(0..<3, id: \.self) { col in
                        let index = row * 3 + col
                        if index < apps.count {
                            let app = apps[index]
                            MiniFolderAppIcon(
                                app: app,
                                customIconFile: library.layout.customizations[app.id]?.customIconFile,
                                size: miniSize,
                                isSnapshotMode: isSnapshotMode,
                                iconProvider: library.iconProvider
                            )
                        } else {
                            Color.clear.frame(width: miniSize, height: miniSize)
                        }
                    }
                }
            }
        }
    }
}

private struct MiniFolderAppIcon: View {
    let app: AppRecord
    let customIconFile: String?
    let size: CGFloat
    let isSnapshotMode: Bool
    let iconProvider: IconProvider

    var body: some View {
        AppIconView(
            app: app, customIconFile: customIconFile, pixelSize: 64,
            isSnapshotMode: isSnapshotMode, provider: iconProvider
        ) { resolvedImage in
            if let img = resolvedImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: DesignSystem.Radius.miniIcon(size),
                            style: .continuous
                        )
                    )
            } else {
                RoundedRectangle(cornerRadius: DesignSystem.Radius.miniIcon(size), style: .continuous)
                    .fill(Color.white.opacity(0.12))
            }
        }
        .frame(width: size, height: size)
    }
}
