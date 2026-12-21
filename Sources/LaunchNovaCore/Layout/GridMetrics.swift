import Foundation
import CoreGraphics

/// 网格命中检测结果
public struct GridHitResult: Equatable, Sendable {
    /// 命中的槽位索引（0 ..< rows * columns）
    public let index: Int
    /// 是否落在图标中心区域（半径 < iconSize * 0.32，用于判定建立/合并文件夹）
    public let isOverIconCenter: Bool
    /// 是否落在有效瓦片（图标或标签）范围内；false 表示点在空白区域
    public let isOverTile: Bool

    public init(index: Int, isOverIconCenter: Bool, isOverTile: Bool) {
        self.index = index
        self.isOverIconCenter = isOverIconCenter
        self.isOverTile = isOverTile
    }
}

/// 启动台分页网格的显式坐标度量计算器（纯值类型）
public struct GridMetrics: Equatable, Sendable {
    public let containerSize: CGSize
    public let rows: Int
    public let columns: Int
    public let iconSize: CGFloat
    public let labelFontSize: CGFloat
    public let topInset: CGFloat
    public let bottomInset: CGFloat

    public init(
        containerSize: CGSize,
        rows: Int,
        columns: Int,
        iconSize: CGFloat = 96,
        labelFontSize: CGFloat = 14,
        topInset: CGFloat = 90,
        bottomInset: CGFloat = 60
    ) {
        self.containerSize = containerSize
        self.rows = max(1, rows)
        self.columns = max(1, columns)
        self.iconSize = min(max(iconSize, 48), 160)
        self.labelFontSize = min(max(labelFontSize, 10), 20)
        self.topInset = max(0, topInset)
        self.bottomInset = max(0, bottomInset)
    }

    /// 每页容量
    public var pageCapacity: Int {
        rows * columns
    }

    /// 横向安全内边距：max(60, width * 0.09)
    public var horizontalPadding: CGFloat {
        max(60, containerSize.width * 0.09)
    }

    /// 网格可用矩形区域
    public var gridRect: CGRect {
        let availW = max(1, containerSize.width - horizontalPadding * 2)
        let availH = max(1, containerSize.height - topInset - bottomInset)
        return CGRect(x: horizontalPadding, y: topInset, width: availW, height: availH)
    }

    /// 单个网格单元宽度
    public var cellWidth: CGFloat {
        gridRect.width / CGFloat(columns)
    }

    /// 单个网格单元高度
    public var cellHeight: CGFloat {
        gridRect.height / CGFloat(rows)
    }

    /// 自适应有效图标尺寸（避免在紧凑窗口中图标超出单元格）
    public var effectiveIconSize: CGFloat {
        let maxByWidth = cellWidth * 0.72
        // 小屏幕配置高行数时优先保留字号，再缩减间距和图标。
        let normalHeight = cellHeight - labelHeightEstimate - 16
        let maxByHeight = normalHeight >= 48 ? normalHeight : min(47, cellHeight - ceil(labelFontSize * 1.25) - 10)
        return min(iconSize, max(18, min(maxByWidth, maxByHeight)))
    }

    /// 标签区域预估高度（图标与标签间距 8 + 单行文字高度）
    public var labelHeightEstimate: CGFloat {
        ceil(labelFontSize * 1.4) + 8
    }

    /// 计算某个索引对应单元格的中心坐标（SwiftUI 坐标系：左上角为原点）
    public func center(forIndex index: Int) -> CGPoint {
        let safeIndex = max(0, index)
        let row = safeIndex / columns
        let col = safeIndex % columns
        let x = gridRect.minX + (CGFloat(col) + 0.5) * cellWidth
        let y = gridRect.minY + (CGFloat(row) + 0.5) * cellHeight
        return CGPoint(x: x, y: y)
    }

    /// 计算某个索引对应图标本体的中心坐标（相对于单元格中心略微上移，为底部标签留空间）
    public func iconCenter(forIndex index: Int) -> CGPoint {
        let cellCenter = center(forIndex: index)
        return CGPoint(x: cellCenter.x, y: cellCenter.y - labelHeightEstimate * 0.42)
    }

    /// 文件夹按可见图标的方形区域接收应用，标签与图标间隙仍可用于排序。
    public func isOverFolderIcon(at point: CGPoint, index: Int) -> Bool {
        let center = iconCenter(forIndex: index)
        let half = effectiveIconSize / 2
        return abs(point.x - center.x) <= half && abs(point.y - center.y) <= half
    }

    /// 根据指针坐标计算命中槽位与是否落在图标中心
    public func slot(at point: CGPoint) -> GridHitResult? {
        guard gridRect.contains(point) else { return nil }
        let col = min(columns - 1, max(0, Int((point.x - gridRect.minX) / cellWidth)))
        let row = min(rows - 1, max(0, Int((point.y - gridRect.minY) / cellHeight)))
        let idx = row * columns + col

        let iCenter = iconCenter(forIndex: idx)
        let dx = point.x - iCenter.x
        let dy = point.y - iCenter.y
        let dist = hypot(dx, dy)
        let folderThreshold = effectiveIconSize * 0.32
        let isOverIconCenter = dist < folderThreshold

        // 瓦片有效范围：图标区域 + 下方标签区域
        let tileHalfW = max(effectiveIconSize * 0.56, min(cellWidth * 0.44, effectiveIconSize * 0.85))
        let tileTop = iCenter.y - effectiveIconSize * 0.54
        let tileBottom = iCenter.y + effectiveIconSize * 0.5 + labelHeightEstimate + 4
        let isOverTile = abs(point.x - iCenter.x) <= tileHalfW
            && point.y >= tileTop
            && point.y <= tileBottom

        return GridHitResult(index: idx, isOverIconCenter: isOverIconCenter, isOverTile: isOverTile)
    }

    /// 根据指针坐标估算拖拽插入槽位索引（即使稍微移出网格边缘也会钳位到合法范围）
    public func nearestSlotIndex(at point: CGPoint, maxCount: Int) -> Int {
        let clampedX = min(max(point.x, gridRect.minX), gridRect.maxX - 0.1)
        let clampedY = min(max(point.y, gridRect.minY), gridRect.maxY - 0.1)
        let col = min(columns - 1, max(0, Int((clampedX - gridRect.minX) / cellWidth)))
        let row = min(rows - 1, max(0, Int((clampedY - gridRect.minY) / cellHeight)))
        let raw = row * columns + col
        return min(max(0, raw), max(0, maxCount))
    }
}
