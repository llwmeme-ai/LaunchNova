import SwiftUI
import AppKit
import LaunchNovaCore

/// 文件夹瓦片视图：连续圆角 Liquid Glass 方块 + 3x3 精致迷你图标预览
struct FolderTileView: View {
    let folder: Folder
    let appsByID: [String: AppRecord]
    let customizations: [String: AppCustomization]
    let iconSize: CGFloat
    let maxLabelWidth: CGFloat
    let labelFontSize: CGFloat
    let showLabel: Bool
    let isHovered: Bool
    let isPressed: Bool
    let isSelected: Bool
    let isDropTarget: Bool
    let isSnapshotMode: Bool
    let iconProvider: IconProvider

    init(
        folder: Folder,
        appsByID: [String: AppRecord],
        customizations: [String: AppCustomization],
        iconSize: CGFloat,
        maxLabelWidth: CGFloat? = nil,
        labelFontSize: CGFloat,
        showLabel: Bool,
        isHovered: Bool,
        isPressed: Bool,
        isSelected: Bool,
        isDropTarget: Bool,
        isSnapshotMode: Bool,
        iconProvider: IconProvider
    ) {
        self.folder = folder
        self.appsByID = appsByID
        self.customizations = customizations
        self.iconSize = iconSize
        self.maxLabelWidth = maxLabelWidth ?? max(iconSize + 56, 152)
        self.labelFontSize = labelFontSize
        self.showLabel = showLabel
        self.isHovered = isHovered
        self.isPressed = isPressed
        self.isSelected = isSelected
        self.isDropTarget = isDropTarget
        self.isSnapshotMode = isSnapshotMode
        self.iconProvider = iconProvider
    }

    private var scaleFactor: CGFloat {
        if isDropTarget { return 1.07 }
        if isPressed { return DesignSystem.Metrics.pressedScale }
        if isHovered { return DesignSystem.Metrics.hoverScale }
        return 1.0
    }

    private var previewApps: [AppRecord] {
        folder.appIDs.prefix(9).compactMap { appsByID[$0] }
    }

    private var tileWidth: CGFloat {
        maxLabelWidth
    }

    var body: some View {
        let corner = DesignSystem.Radius.icon(iconSize)
        let innerPad = max(7, iconSize * 0.115)
        let miniSpacing = max(3, iconSize * 0.045)
        let miniSize = max(10, (iconSize - innerPad * 2 - miniSpacing * 2) / 3.0)
        let tintColor = Color(hex: folder.colorHex)

        VStack(spacing: DesignSystem.Spacing.iconToLabel) {
            ZStack {
                VStack(spacing: miniSpacing) {
                    ForEach(0..<3, id: \.self) { row in
                        HStack(spacing: miniSpacing) {
                            ForEach(0..<3, id: \.self) { col in
                                let idx = row * 3 + col
                                if idx < previewApps.count {
                                    let app = previewApps[idx]
                                    MiniFolderAppIcon(
                                        app: app,
                                        customIconFile: customizations[app.id]?.customIconFile,
                                        size: miniSize,
                                        isSnapshotMode: isSnapshotMode,
                                        iconProvider: iconProvider
                                    )
                                } else {
                                    Color.clear
                                        .frame(width: miniSize, height: miniSize)
                                }
                            }
                        }
                    }
                }
                .padding(innerPad)
            }
            .frame(width: iconSize, height: iconSize)
            .novaGlass(
                in: RoundedRectangle(cornerRadius: corner, style: .continuous),
                tint: tintColor,
                darkness: 0.22,
                isSnapshotMode: isSnapshotMode
            )
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(DesignSystem.Palette.folderDropRing, lineWidth: 2)
                }
            }
            .shadow(
                color: DesignSystem.Palette.iconShadow,
                radius: DesignSystem.Shadow.iconRadius,
                x: 0,
                y: DesignSystem.Shadow.iconY
            )
            .scaleEffect(scaleFactor)
            .animation(isSnapshotMode ? nil : DesignSystem.Motion.quick, value: scaleFactor)

            if showLabel {
                Text(folder.name)
                    .font(DesignSystem.Typography.appLabel(size: labelFontSize))
                    .foregroundStyle(DesignSystem.Palette.labelPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shadow(
                        color: DesignSystem.Palette.labelShadow,
                        radius: DesignSystem.Shadow.labelRadius,
                        x: 0,
                        y: DesignSystem.Shadow.labelY
                    )
                    .frame(maxWidth: tileWidth)
            }

            // 与 AppTileView 对齐底部运行点占位高度
            Color.clear
                .frame(
                    width: DesignSystem.Metrics.runningDotDiameter,
                    height: DesignSystem.Metrics.runningDotDiameter
                )
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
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

private struct MiniFolderAppIcon: View {
    let app: AppRecord
    let customIconFile: String?
    let size: CGFloat
    let isSnapshotMode: Bool
    let iconProvider: IconProvider

    @State private var image: NSImage?

    var body: some View {
        Group {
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
        .task(id: "\(app.id)|mini") {
            guard !isSnapshotMode else { return }
            if let cached = iconProvider.cachedIcon(for: app, customIconFile: customIconFile, pixelSize: 64) {
                image = cached
            } else {
                image = await iconProvider.loadIcon(for: app, customIconFile: customIconFile, pixelSize: 64)
            }
        }
    }

    private var resolvedImage: NSImage? {
        if let image { return image }
        if isSnapshotMode {
            return iconProvider.loadIconSync(for: app, customIconFile: customIconFile, pixelSize: 64)
        }
        return iconProvider.cachedIcon(for: app, customIconFile: customIconFile, pixelSize: 64)
    }
}
