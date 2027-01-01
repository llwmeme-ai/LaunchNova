import SwiftUI

/// LaunchNova 统一视觉设计规范（高级、克制、原生、不浮夸）
/// 所有界面视图仅引用此处定义的 Token，不硬编码魔法数字
enum DesignSystem {

    // MARK: - 圆角
    enum Radius {
        /// 图标与文件夹连续圆角比例
        static func icon(_ iconSize: CGFloat) -> CGFloat {
            iconSize * 0.225
        }
        /// 展开文件夹 / 主浮层面板圆角
        static let panel: CGFloat = 28
        /// 设置页卡片与分组容器圆角
        static let card: CGFloat = 12
        /// 键盘聚焦背板圆角
        static let selectionPlate: CGFloat = 18
        /// 迷你文件夹图标小格圆角
        static func miniIcon(_ miniSize: CGFloat) -> CGFloat {
            miniSize * 0.24
        }
    }

    // MARK: - 间距（4pt 基数）
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32

        /// 图标与名称标签间距
        static let iconToLabel: CGFloat = 8
        /// 顶部搜索栏预留高度（基础值，实际运行时叠加刘海/灵动岛安全区）
        static let searchBarTopArea: CGFloat = 112
        /// 底部页码预留高度
        static let pageIndicatorBottomArea: CGFloat = 62
        /// 一体式极简搜索胶囊尺寸
        static let searchBarWidth: CGFloat = 476
        static let searchBarHeight: CGFloat = 46
    }

    // MARK: - 字体（纯系统 SF Pro）
    enum Typography {
        static func appLabel(size: CGFloat = 14) -> Font {
            .system(size: size, weight: .medium, design: .default)
        }
        static let folderTitle: Font = .system(size: 23, weight: .semibold, design: .default)
        static let searchInput: Font = .system(size: 15, weight: .medium, design: .default)
        static let toast: Font = .system(size: 13, weight: .medium, design: .default)
        static let sectionCaption: Font = .system(size: 12, weight: .medium, design: .default)
    }

    // MARK: - 颜色（中性克制，不引入霓虹与花哨渐变）
    enum Palette {
        static let labelPrimary = Color.white
        static let labelSecondary = Color.white.opacity(0.86)
        static let labelShadow = Color.black.opacity(0.68)
        static let iconShadow = Color.black.opacity(0.25)
        static let panelShadow = Color.black.opacity(0.30)

        static let slate = Color(red: 0.08, green: 0.11, blue: 0.17)
        static let windowGradient = LinearGradient(
            colors: [Color(red: 0.22, green: 0.25, blue: 0.39), slate, Color(red: 0.10, green: 0.21, blue: 0.26)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )

        /// 低饱和蓝点（新安装应用标记）
        static let newBadgeDot = Color(red: 0.36, green: 0.64, blue: 0.98)
        /// 运行中状态微弱指示圆点
        static let runningDot = Color.white.opacity(0.85)
        /// 页码指示圆点
        static let pageDotActive = Color.white.opacity(0.90)
        static let pageDotInactive = Color.white.opacity(0.35)

        /// 柔和的键盘焦点与多选高亮背板
        static let focusPlateFill = Color.white.opacity(0.14)
        static let focusPlateBorder = Color.white.opacity(0.6)
        static let folderDropRing = Color.white.opacity(0.95)

        /// 搜索框与小控件玻璃回退微衬（用于无窗口合成器的离屏快照，保持克制通透）
        static let subtleHairline = Color.white.opacity(0.18)
        static let snapshotGlassFill = Color.white.opacity(0.14)
        static let snapshotDarkGlassFill = Color.black.opacity(0.28)
    }

    // MARK: - 尺寸常量
    enum Metrics {
        /// 滚动网格与文件夹面板共用瓦片的上下内边距、圆点、图文间隔和单行文字高度。
        static func tileHeight(iconSize: CGFloat, labelSize: CGFloat, showLabels: Bool) -> CGFloat {
            let gap = Spacing.iconToLabel
            let label = showLabels ? ceil(labelSize * 1.4) + gap : 0
            return ceil(iconSize + 16 + runningDotDiameter + gap + label)
        }

        static let newBadgeDiameter: CGFloat = 6
        static let runningDotDiameter: CGFloat = 4
        static let pageDotDiameter: CGFloat = 7
        static let pageDotSpacing: CGFloat = 9
        static let hoverScale: CGFloat = 1.04
        static let pressedScale: CGFloat = 0.94
        static let openStartScale: CGFloat = 1.04
        static let jiggleDegrees: Double = 1.5
    }

    // MARK: - 阴影参数
    enum Shadow {
        static let labelRadius: CGFloat = 1
        static let labelY: CGFloat = 1
        static let iconRadius: CGFloat = 8
        static let iconY: CGFloat = 4
        static let panelRadius: CGFloat = 30
        static let panelY: CGFloat = 14
    }

    // MARK: - 动效节奏
    enum Motion {
        static let standard: Animation = .spring(response: 0.35, dampingFraction: 0.86)
        static let quick: Animation = .spring(response: 0.22, dampingFraction: 0.90)
        static let openClose: Animation = .spring(response: 0.28, dampingFraction: 0.88)
        static let fadeDuration: Double = 0.22

        static func scaled(_ base: Animation, speed: Double) -> Animation {
            let clamped = min(max(speed, 0.5), 2.0)
            return base.speed(clamped)
        }
    }
}

/// 统一通透暗调 Liquid Glass 表面修饰器：
/// - 真机运行：采用 macOS 26 原生 `.glassEffect(.clear)` 搭配克制暗调微透底与精细高光内描边，
///   在亮色/浅色壁纸前始终保持深邃通透的光学玻璃质感，不会发白发灰
/// - 离屏快照模式：同款通透暗底与柔光边缘，与真机视觉一致
struct NovaGlassSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let tint: Color?
    let darkness: Double
    let isSnapshotMode: Bool

    init(in shape: S, tint: Color? = nil, darkness: Double = 0.24, isSnapshotMode: Bool = false) {
        self.shape = shape
        self.tint = tint
        self.darkness = darkness
        self.isSnapshotMode = isSnapshotMode
    }

    private var rimGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(0.30),
                Color.white.opacity(0.10),
                Color.white.opacity(0.18)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    func body(content: Content) -> some View {
        let baseTint = reduceTransparency ? DesignSystem.Palette.slate : (tint?.opacity(0.28) ?? Color.black.opacity(darkness))
        if isSnapshotMode || reduceTransparency {
            content
                .background(
                    shape
                        .fill(baseTint)
                        .overlay(
                            shape.strokeBorder(rimGradient, lineWidth: 0.85)
                        )
                )
        } else {
            content
                .background(shape.fill(baseTint))
                .glassEffect(.clear, in: shape)
                .overlay(
                    shape.strokeBorder(rimGradient, lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
        }
    }
}

extension EnvironmentValues {
    @Entry var darkTileLabels = false
}

private struct TileLabelStyle: ViewModifier {
    @Environment(\.darkTileLabels) private var dark
    let size: CGFloat

    func body(content: Content) -> some View {
        content.font(DesignSystem.Typography.appLabel(size: size))
            .foregroundStyle(dark ? DesignSystem.Palette.slate : DesignSystem.Palette.labelPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
            .shadow(color: dark ? .clear : DesignSystem.Palette.labelShadow, radius: DesignSystem.Shadow.labelRadius, y: DesignSystem.Shadow.labelY)
            .shadow(color: dark ? .clear : .black.opacity(0.48), radius: 3)
    }
}

extension View {
    /// 短阴影保持笔画边缘清晰，外层阴影分隔浅色壁纸与文字。
    func novaTileLabel(size: CGFloat) -> some View {
        modifier(TileLabelStyle(size: size))
    }

    func novaGlass<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        darkness: Double = 0.24,
        isSnapshotMode: Bool = false
    ) -> some View {
        modifier(NovaGlassSurface(in: shape, tint: tint, darkness: darkness, isSnapshotMode: isSnapshotMode))
    }

    /// 编辑模式下克制的 ±1.5° 微微抖动（每个图标独立随机相位）
    func editJiggle(active: Bool, seed: String) -> some View {
        modifier(EditJiggleModifier(active: active, seed: seed))
    }
}

private struct EditJiggleModifier: ViewModifier {
    let active: Bool
    let seed: String

    private var phaseOffset: Double {
        let hash = seed.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }
        return Double(abs(hash) % 100) / 100.0 * .pi * 2
    }

    func body(content: Content) -> some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let angle = sin(t * 10.0 + phaseOffset) * 1.15
                content.rotationEffect(.degrees(angle))
            }
        } else {
            content
        }
    }
}

extension Color {
    /// 从十六进制字符串解析柔和色调（如 "#3B82F6"）
    init?(hex: String?) {
        guard let hex else { return nil }
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
