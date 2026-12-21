import Foundation

/// 展开面板、网格和拖出判定共用同一套尺寸，首屏只显示完整行。
struct FolderPanelMetrics: Equatable {
    static let columns = 4
    static let columnSpacing: CGFloat = 14
    static let rowSpacing: CGFloat = 20
    static let sideInset: CGFloat = 28
    static let headerHeight: CGFloat = 68
    static let gridInset: CGFloat = 8
    static let hintHeight: CGFloat = 32

    let panelRect: CGRect
    let appCount: Int
    let isSingleRow: Bool
    let footerHeight: CGFloat
    let iconSize: CGFloat
    let cellWidth: CGFloat
    let rowHeight: CGFloat
    let visibleRows: Int
    let viewportHeight: CGFloat
    let canScroll: Bool

    private var columnsInUse: Int { max(1, min(Self.columns, appCount)) }
    private var columnStride: CGFloat { cellWidth + Self.columnSpacing }
    private var rowStride: CGFloat { rowHeight + Self.rowSpacing }
    private var gridTop: CGFloat { panelRect.minY + (isSingleRow ? 0 : Self.headerHeight) }
    private var firstColumnX: CGFloat { panelRect.midX - CGFloat(columnsInUse - 1) * columnStride / 2 }
    var maxScroll: CGFloat {
        let rows = (appCount + Self.columns - 1) / Self.columns
        return CGFloat(max(0, rows - visibleRows)) * rowStride
    }

    func center(of index: Int, scrollOffset: CGFloat) -> CGPoint {
        CGPoint(x: firstColumnX + CGFloat(index % columnsInUse) * columnStride,
                y: gridTop + Self.gridInset + rowHeight / 2 + CGFloat(index / columnsInUse) * rowStride - scrollOffset)
    }

    /// 按固定格位命中，避开正在让位的图标，末行空位落在最后一项。
    func index(at point: CGPoint, scrollOffset: CGFloat) -> Int {
        let column = Int(((point.x - firstColumnX) / columnStride).rounded())
        let y = min(max(point.y - gridTop, 0), viewportHeight) + scrollOffset
        let row = max(0, Int((y - Self.gridInset + Self.rowSpacing / 2) / rowStride))
        return min(max(0, appCount - 1), row * columnsInUse + min(max(column, 0), columnsInUse - 1))
    }

    func scrollDirection(at point: CGPoint?) -> Int {
        guard canScroll, let point, panelRect.contains(point) else { return 0 }
        if point.y < gridTop + 20 { return -1 }
        if point.y > gridTop + viewportHeight - 20 { return 1 }
        return 0
    }

    init(container: CGSize, appCount: Int, iconSize: CGFloat, labelSize: CGFloat, showLabels: Bool) {
        self.appCount = appCount
        let fullWidth = min(max(560, container.width * 0.50), 780, max(1, container.width - 32))
        cellWidth = (fullWidth - 2 * Self.sideInset - Self.columnSpacing * CGFloat(Self.columns - 1)) / CGFloat(Self.columns)
        isSingleRow = appCount <= Self.columns
        self.iconSize = min(84, max(64, iconSize * 0.85))

        // AppTileView 的上下内边距、运行圆点、图文间隔和单行文字。
        let gap = DesignSystem.Spacing.iconToLabel
        let labelHeight = showLabels ? ceil(labelSize * 1.4) + gap : 0
        rowHeight = ceil(self.iconSize + 16 + DesignSystem.Metrics.runningDotDiameter + gap + labelHeight)
        let rows = max(1, (appCount + Self.columns - 1) / Self.columns)
        let stride = rowHeight + Self.rowSpacing
        let insets = Self.headerHeight + 2 * Self.gridInset
        let limit = min(600, container.height * 0.72)
        // 所有行能放下时不为提示预留高度，避免临界尺寸平白少一行。
        canScroll = insets + CGFloat(rows) * stride - Self.rowSpacing + 16 > limit && rows > 1
        footerHeight = isSingleRow ? 0 : (canScroll ? Self.hintHeight : 16)
        let capacity = Int((limit - insets - footerHeight + Self.rowSpacing) / stride)
        visibleRows = min(rows, max(1, capacity))
        viewportHeight = CGFloat(visibleRows) * stride - Self.rowSpacing + 2 * Self.gridInset
        // 单行标题悬在横条上方，拖出边界仍以实际玻璃区域为准。
        let height = isSingleRow ? viewportHeight : Self.headerHeight + viewportHeight + footerHeight
        panelRect = CGRect(x: (container.width - fullWidth) / 2, y: (container.height - height) / 2,
                           width: fullWidth, height: height)
    }
}
