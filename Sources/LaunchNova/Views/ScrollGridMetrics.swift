import Foundation

/// 窗口和全屏滚动使用同一套格位坐标。滚动时只更新整个网格的原点。
struct ScrollGridMetrics: Equatable {
    static let columnSpacing: CGFloat = 14
    static let rowSpacing: CGFloat = 24

    let origin: CGPoint
    let columns: Int
    let cell: CGSize

    var step: CGSize {
        CGSize(width: cell.width + Self.columnSpacing, height: cell.height + Self.rowSpacing)
    }

    func center(of index: Int) -> CGPoint {
        CGPoint(x: origin.x + cell.width / 2 + CGFloat(index % columns) * step.width,
                y: origin.y + cell.height / 2 + CGFloat(index / columns) * step.height)
    }

    func index(at point: CGPoint, count: Int) -> Int? {
        guard count > 0, step.width > 0, step.height > 0 else { return nil }
        let x = point.x - origin.x + Self.columnSpacing / 2
        let y = point.y - origin.y + Self.rowSpacing / 2
        guard x >= 0, x < step.width * CGFloat(columns), y >= 0,
              y < step.height * CGFloat((count + columns - 1) / columns) else { return nil }
        return min(count - 1, Int(y / step.height) * columns + Int(x / step.width))
    }
}
