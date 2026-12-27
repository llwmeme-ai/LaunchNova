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
    let hideLabelDuringDrag: Bool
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
        hideLabelDuringDrag: Bool = false,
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
        self.hideLabelDuringDrag = hideLabelDuringDrag
        self.isRunning = isRunning
        self.isNew = isNew
        self.isHovered = isHovered
        self.isPressed = isPressed
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.isSnapshotMode = isSnapshotMode
        self.iconProvider = iconProvider
    }

    @Environment(\.darkTileLabels) private var darkLabels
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
        VStack(spacing: iconSize < 48 ? 2 : DesignSystem.Spacing.iconToLabel) {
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
                        .novaTileLabel(size: labelFontSize)
                }
                .frame(maxWidth: tileWidth)
                // 保留文字占用的高度，提起时只显示图标，抓取位置不会随标签消失而偏移。
                .opacity(hideLabelDuringDrag ? 0 : 1)
            }

            // 运行状态极克制小圆点（预留固定高度避免图标上下抖动）
            Circle()
                .fill(isRunning ? (darkLabels ? DesignSystem.Palette.slate : DesignSystem.Palette.runningDot) : Color.clear)
                .frame(
                    width: DesignSystem.Metrics.runningDotDiameter,
                    height: DesignSystem.Metrics.runningDotDiameter
                )
        }
        .padding(.vertical, iconSize < 48 ? 1 : 8)
        .padding(.horizontal, 6)
        // 仅合并图标、标签与运行点，原生菜单、辅助功能与点击区域留在外层。
        .drawingGroup()
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(displayName)
        .help(displayName)
        .background {
            if isFocused || isSelected {
                RoundedRectangle(cornerRadius: DesignSystem.Radius.selectionPlate, style: .continuous)
                    .fill(darkLabels ? Color.black.opacity(0.09) : DesignSystem.Palette.focusPlateFill)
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
            loadedImage = nil
            let loaded = await iconProvider.loadIcon(for: app, customIconFile: customIconFile, pixelSize: 256)
            if !Task.isCancelled { loadedImage = loaded }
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
