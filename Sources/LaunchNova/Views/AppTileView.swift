import SwiftUI
import AppKit
import LaunchNovaCore

/// 单个应用图标瓦片：精致单层投影、柔和悬停反馈、运行小圆点与“新”安装蓝点
struct AppTileView: View {
    let app: AppRecord
    let displayName: String
    let customIconFile: String?
    let iconSize: CGFloat
    let maxLabelWidth: CGFloat
    let labelFontSize: CGFloat
    let showLabel: Bool
    let isRunning: Bool
    let isNew: Bool
    let isHovered: Bool
    let isPressed: Bool
    let isSelected: Bool
    let isFocused: Bool
    let isSnapshotMode: Bool
    let iconProvider: IconProvider

    init(
        app: AppRecord,
        displayName: String,
        customIconFile: String?,
        iconSize: CGFloat,
        maxLabelWidth: CGFloat? = nil,
        labelFontSize: CGFloat,
        showLabel: Bool,
        isRunning: Bool,
        isNew: Bool,
        isHovered: Bool,
        isPressed: Bool,
        isSelected: Bool,
        isFocused: Bool,
        isSnapshotMode: Bool,
        iconProvider: IconProvider
    ) {
        self.app = app
        self.displayName = displayName
        self.customIconFile = customIconFile
        self.iconSize = iconSize
        self.maxLabelWidth = maxLabelWidth ?? max(iconSize + 56, 152)
        self.labelFontSize = labelFontSize
        self.showLabel = showLabel
        self.isRunning = isRunning
        self.isNew = isNew
        self.isHovered = isHovered
        self.isPressed = isPressed
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.isSnapshotMode = isSnapshotMode
        self.iconProvider = iconProvider
    }

    @State private var loadedImage: NSImage?

    private var scaleFactor: CGFloat {
        if isPressed { return DesignSystem.Metrics.pressedScale }
        if isHovered { return DesignSystem.Metrics.hoverScale }
        return 1.0
    }

    private var tileWidth: CGFloat {
        maxLabelWidth
    }

    var body: some View {
        VStack(spacing: DesignSystem.Spacing.iconToLabel) {
            ZStack {
                if let img = resolvedImage {
                    let baseImage = Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: iconSize, height: iconSize)

                    if customIconFile != nil {
                        baseImage
                            .clipShape(
                                RoundedRectangle(
                                    cornerRadius: DesignSystem.Radius.icon(iconSize),
                                    style: .continuous
                                )
                            )
                            .shadow(
                                color: DesignSystem.Palette.iconShadow,
                                radius: DesignSystem.Shadow.iconRadius,
                                x: 0,
                                y: DesignSystem.Shadow.iconY
                            )
                    } else {
                        baseImage
                            .shadow(
                                color: DesignSystem.Palette.iconShadow,
                                radius: DesignSystem.Shadow.iconRadius,
                                x: 0,
                                y: DesignSystem.Shadow.iconY
                            )
                    }
                } else {
                    RoundedRectangle(
                        cornerRadius: DesignSystem.Radius.icon(iconSize),
                        style: .continuous
                    )
                    .fill(Color.white.opacity(0.08))
                    .frame(width: iconSize, height: iconSize)
                }
            }
            .scaleEffect(scaleFactor)
            .animation(isSnapshotMode ? nil : DesignSystem.Motion.quick, value: scaleFactor)

            if showLabel {
                HStack(spacing: 4) {
                    if isNew {
                        Circle()
                            .fill(DesignSystem.Palette.newBadgeDot)
                            .frame(
                                width: DesignSystem.Metrics.newBadgeDiameter,
                                height: DesignSystem.Metrics.newBadgeDiameter
                            )
                    }
                    Text(displayName)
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
                }
                .frame(maxWidth: tileWidth)
            }

            // 运行状态极克制小圆点（预留固定高度避免图标上下抖动）
            Circle()
                .fill(isRunning ? DesignSystem.Palette.runningDot : Color.clear)
                .frame(
                    width: DesignSystem.Metrics.runningDotDiameter,
                    height: DesignSystem.Metrics.runningDotDiameter
                )
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background {
            if isFocused || isSelected {
                RoundedRectangle(cornerRadius: DesignSystem.Radius.selectionPlate, style: .continuous)
                    .fill(DesignSystem.Palette.focusPlateFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.selectionPlate, style: .continuous)
                            .strokeBorder(DesignSystem.Palette.focusPlateBorder, lineWidth: 1)
                    )
            }
        }
        .task(id: "\(app.id)|\(customIconFile ?? "")") {
            guard !isSnapshotMode else { return }
            if iconProvider.cachedIcon(for: app, customIconFile: customIconFile, pixelSize: 256) != nil {
                return
            }
            loadedImage = await iconProvider.loadIcon(for: app, customIconFile: customIconFile, pixelSize: 256)
        }
    }

    private var resolvedImage: NSImage? {
        if let cached = iconProvider.cachedIcon(for: app, customIconFile: customIconFile, pixelSize: 256) {
            return cached
        }
        if let loadedImage { return loadedImage }
        if isSnapshotMode {
            return iconProvider.loadIconSync(for: app, customIconFile: customIconFile, pixelSize: 256)
        }
        return nil
    }
}
