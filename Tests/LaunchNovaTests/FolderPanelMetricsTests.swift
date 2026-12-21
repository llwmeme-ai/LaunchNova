import XCTest
@testable import LaunchNova

final class FolderPanelMetricsTests: XCTestCase {
    private let screen = CGSize(width: 1728, height: 1117)

    private func metrics(_ count: Int) -> FolderPanelMetrics {
        FolderPanelMetrics(container: screen, appCount: count, iconSize: 96, labelSize: 14, showLabels: true)
    }

    func testCompactFoldersGrowOnlyWhenAnotherRowIsNeeded() {
        let single = metrics(1)
        XCTAssertEqual(single.visibleRows, 1)
        XCTAssertEqual(single.panelRect.height, metrics(4).panelRect.height)
        XCTAssertEqual(single.panelRect.width, metrics(2).panelRect.width)
        XCTAssertEqual(single.panelRect.width, metrics(4).panelRect.width)
        XCTAssertEqual(single.cellWidth, metrics(4).cellWidth)
        XCTAssertEqual(single.panelRect.height, single.viewportHeight)
        XCTAssertGreaterThan(single.panelRect.width / single.panelRect.height, 4)
        XCTAssertEqual(metrics(5).visibleRows, 2)
        XCTAssertFalse(metrics(5).isSingleRow)
        XCTAssertFalse(metrics(8).canScroll)
    }

    func testOverflowReservesSpaceForHintOutsideGrid() {
        let full = metrics(12)
        let overflowing = metrics(13)
        XCTAssertEqual(full.visibleRows, 3)
        XCTAssertFalse(full.canScroll)
        XCTAssertTrue(overflowing.canScroll)
        XCTAssertEqual(overflowing.viewportHeight, full.viewportHeight)
        XCTAssertEqual(overflowing.panelRect.height,
                       FolderPanelMetrics.headerHeight + full.viewportHeight + FolderPanelMetrics.hintHeight)
        XCTAssertEqual(overflowing.panelRect, metrics(66).panelRect)
    }

    func testGridAndDragBoundsStayAlignedAcrossSizes() {
        for container in [screen, CGSize(width: 980, height: 690), CGSize(width: 800, height: 480)] {
            for showLabels in [true, false] {
                for size in [CGFloat(48), 96, 160] {
                    for count in [1, 4, 7, 12, 15, 23, 66] {
                        let m = FolderPanelMetrics(container: container, appCount: count, iconSize: size,
                                                   labelSize: 18, showLabels: showLabels)
                        XCTAssertEqual(m.panelRect.midX, container.width / 2)
                        XCTAssertEqual(m.panelRect.midY, container.height / 2)
                        XCTAssertLessThanOrEqual(m.panelRect.height, container.height)
                        XCTAssertGreaterThan(m.visibleRows, 0)
                        XCTAssertEqual(m.canScroll, count > m.visibleRows * FolderPanelMetrics.columns)
                        XCTAssertEqual(m.viewportHeight - 2 * FolderPanelMetrics.gridInset,
                                       CGFloat(m.visibleRows) * m.rowHeight +
                                       CGFloat(m.visibleRows - 1) * FolderPanelMetrics.rowSpacing)
                    }
                }
            }
        }
    }
}
