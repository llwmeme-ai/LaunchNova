import XCTest
@testable import LaunchNovaCore

final class LayoutEngineTests: XCTestCase {

    private func makeApp(_ name: String) -> AppRecord {
        AppRecord(path: "/Applications/\(name).app", name: name)
    }

    func testBadgeLifetimeIgnoresRenamingAndExpiresOldMarkers() throws {
        let a = makeApp("A"), b = makeApp("B")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let week: TimeInterval = 7 * 86400
        let legacy = AppCustomization(customName: "旧名称", isNew: true,
                                      createdAt: now.addingTimeInterval(-week), updatedAt: now)
        let original = Layout(pages: [[.app(a.id)]], customizations: [a.id: legacy])
        let scanned = LayoutEngine.reconcile(original, installed: [a, b], capacity: 10, now: now)
        XCTAssertFalse(scanned.isAppNew(a.id))
        XCTAssertEqual(scanned.customizations[a.id]?.customName, "旧名称")
        XCTAssertEqual(scanned.customizations[b.id]?.newBadgeAddedAt, now)
        let renamed = LayoutEngine.setCustomName(scanned, appID: b.id, customName: "新名称",
                                                 now: now.addingTimeInterval(week - 1))
        XCTAssertTrue(renamed.expiredBadgeIDs(at: now.addingTimeInterval(week - 1)).isEmpty)
        let end = LayoutEngine.reconcile(renamed, installed: [a, b], capacity: 10,
                                         now: now.addingTimeInterval(week))
        XCTAssertFalse(end.isAppNew(b.id))
        XCTAssertEqual(end.customizations[b.id]?.customName, "新名称")
        XCTAssertEqual(end.pages, scanned.pages)
    }

    func testUninstallersLoseOnlyBadgesAndRemainInLayout() {
        let old = makeApp("Uninstall Resolve")
        let others = [makeApp("Demo Uninstaller"), makeApp("卸载程序"),
                      AppRecord(path: "/Applications/Uninstall Suite/Editor.app", name: "Editor")]
        let original = Layout(pages: [[.app(old.id)]], customizations: [
            old.id: AppCustomization(customIconFile: "keep.png", isNew: true)
        ])
        let result = LayoutEngine.reconcile(original, installed: [old] + others, capacity: 10)
        XCTAssertEqual(result.allReferencedAppIDs(), Set(([old] + others).map(\.id)))
        XCTAssertEqual(result.customizations[old.id]?.customIconFile, "keep.png")
        XCTAssertFalse(result.isAppNew(old.id))
        XCTAssertFalse(result.isAppNew(others[0].id))
        XCTAssertFalse(result.isAppNew(others[1].id))
        XCTAssertTrue(result.isAppNew(others[2].id))
    }

    func testNewAppsReuseFoldersAndRespectManualMoves() throws {
        let a = makeApp("A"), b = makeApp("B")
        var c = makeApp("C"), d = makeApp("D")
        c.category = "public.app-category.developer-tools"
        d.category = c.category
        let folder = Folder(name: "开发工具", appIDs: [b.id], colorHex: "#123456")
        let original = Layout(pages: [[.folder(folder)], [.app(a.id)]])
        let installed = [a, b, d, c]
        let next = LayoutEngine.reconcile(original, installed: installed, capacity: 1, autoCategorizeNewApps: true)
        let updated = try XCTUnwrap(next.folder(withID: folder.id))
        XCTAssertEqual(updated.colorHex, folder.colorHex)
        XCTAssertEqual(updated.appIDs, [b.id, c.id, d.id])
        XCTAssertEqual(next.pages[1], [.app(a.id)])
        XCTAssertTrue(next.isAppNew(c.id))
        XCTAssertFalse(next.isAppNew(b.id))
        var manual = next
        manual.pages = [[.folder(folder)], [.app(a.id)], [.app(d.id)], [.app(c.id)]]
        XCTAssertEqual(LayoutEngine.reconcile(manual, installed: installed, capacity: 1,
                                              autoCategorizeNewApps: true).pages, manual.pages)
    }

    func testAutoCategoryDoesNotRegroupFirstScanAndSharesNewFolderAcrossOverflow() throws {
        let a = makeApp("A")
        var b = makeApp("B"), c = makeApp("C")
        b.category = "public.app-category.music"
        c.category = b.category
        let all = [a, b, c]
        let initial = LayoutEngine.reconcile(Layout(), installed: all, capacity: 3, autoCategorizeNewApps: true)
        XCTAssertEqual(initial.pages, [[.app(a.id), .app(b.id), .app(c.id)]])
        let base = Layout(pages: [[.app(a.id)]])
        XCTAssertEqual(LayoutEngine.reconcile(base, installed: all, capacity: 3).pages, initial.pages)
        let next = LayoutEngine.reconcile(base, installed: all, capacity: 1, autoCategorizeNewApps: true)
        XCTAssertEqual(next.pages.count, 2)
        let folder = try XCTUnwrap(next.pages.last?.first?.folderValue)
        XCTAssertEqual(folder.name, "音乐")
        XCTAssertEqual(folder.appIDs, [b.id, c.id])
    }

    func testAmbiguousHiddenAndMissingCategoriesStayLoose() {
        let a = makeApp("A"), b = makeApp("B"), unknown = makeApp("New")
        var c = makeApp("C")
        c.category = "public.app-category.utilities"
        let one = Folder(name: "实用工具", appIDs: [a.id])
        let two = Folder(name: "实用工具", appIDs: [b.id])
        let base = Layout(pages: [[.folder(one), .folder(two)]])
        let next = LayoutEngine.reconcile(base, installed: [a,b,c,unknown], capacity: 8, autoCategorizeNewApps: true)
        XCTAssertEqual(next.pages, [[.folder(one), .folder(two), .app(c.id), .app(unknown.id)]])
        let hidden = Layout(pages: [[.app(b.id), .folder(one)]], customizations: [a.id: AppCustomization(isHidden: true)])
        let result = LayoutEngine.reconcile(hidden, installed: [a,b,c], capacity: 8, autoCategorizeNewApps: true)
        XCTAssertEqual(result.pages, [[.app(b.id), .folder(one), .app(c.id)]])
    }

    // 1. 溢出级联到下一页
    func testNormalizeCascadesOverflowAcrossPages() {
        let items: [LayoutItem] = (1...7).map { .app("/Applications/A\($0).app") }
        let layout = Layout(pages: [items])
        let normalized = LayoutEngine.normalize(layout, capacity: 3)

        XCTAssertEqual(normalized.pages.count, 3)
        XCTAssertEqual(normalized.pages[0].count, 3)
        XCTAssertEqual(normalized.pages[1].count, 3)
        XCTAssertEqual(normalized.pages[2].count, 1)
        XCTAssertEqual(normalized.pages[2][0], .app("/Applications/A7.app"))
    }

    // 2. 删除空页且至少保留 1 页
    func testNormalizeRemovesEmptyPagesAndKeepsAtLeastOne() {
        let empty = Layout(pages: [[], [], []])
        let resEmpty = LayoutEngine.normalize(empty, capacity: 4)
        XCTAssertEqual(resEmpty.pages.count, 1)
        XCTAssertTrue(resEmpty.pages[0].isEmpty)

        let withGaps = Layout(pages: [[], [.app("/A.app")], [], [.app("/B.app")], []])
        let res = LayoutEngine.normalize(withGaps, capacity: 4)
        XCTAssertEqual(res.pages.count, 2)
        XCTAssertEqual(res.pages[0], [.app("/A.app")])
        XCTAssertEqual(res.pages[1], [.app("/B.app")])
    }

    // 3. 合并仅包含隐藏条目的页，防止出现视觉空白页
    func testNormalizeMergesHiddenOnlyPages() {
        var layout = Layout(pages: [
            [.app("/A.app")],
            [.app("/Hidden.app")],
            [.app("/B.app")]
        ])
        layout.customizations["/Hidden.app"] = AppCustomization(isHidden: true)

        let normalized = LayoutEngine.normalize(layout, capacity: 4)
        XCTAssertEqual(normalized.pages.count, 2)
        XCTAssertEqual(normalized.visibleItems(onPage: 0), [.app("/A.app")])
        XCTAssertEqual(normalized.visibleItems(onPage: 1), [.app("/B.app")])
        // 隐藏应用仍保留在底层布局里，取消隐藏时可找回
        XCTAssertTrue(normalized.allReferencedAppIDs().contains("/Hidden.app"))
    }

    // 4. 清理空文件夹与全局去重
    func testNormalizeDeduplicatesAndRemovesEmptyFolders() {
        let emptyFolder = Folder(name: "空", appIDs: [])
        let folder = Folder(name: "工具", appIDs: ["/A.app", "/B.app", "/A.app"])
        let layout = Layout(pages: [
            [.folder(emptyFolder), .app("/A.app"), .folder(folder), .app("/B.app")]
        ])
        let normalized = LayoutEngine.normalize(layout, capacity: 10)
        // /A.app 先作为独立项出现，因此文件夹中去重后只剩 /B.app，后面的独立 /B.app 也被去重
        XCTAssertEqual(normalized.pages[0].count, 2)
        XCTAssertEqual(normalized.pages[0][0], .app("/A.app"))
        XCTAssertEqual(normalized.pages[0][1].folderValue?.appIDs, ["/B.app"])
    }

    // 5. 同页移动条目
    func testMoveSingleItemWithinPage() {
        let layout = Layout(pages: [[.app("/A"), .app("/B"), .app("/C"), .app("/D")]])
        let movedForward = LayoutEngine.move(layout, ids: ["app:/A"], toPage: 0, index: 3, capacity: 4)
        XCTAssertEqual(movedForward.pages[0], [.app("/B"), .app("/C"), .app("/A"), .app("/D")])

        let movedBackward = LayoutEngine.move(layout, ids: ["app:/D"], toPage: 0, index: 1, capacity: 4)
        XCTAssertEqual(movedBackward.pages[0], [.app("/A"), .app("/D"), .app("/B"), .app("/C")])
    }

    // 6. 多选跨页移动
    func testMoveMultipleItemsAcrossPages() {
        let layout = Layout(pages: [
            [.app("/A"), .app("/B"), .app("/C")],
            [.app("/D"), .app("/E")]
        ])
        let moved = LayoutEngine.move(layout, ids: ["app:/A", "app:/C"], toPage: 1, index: 1, capacity: 4)
        XCTAssertEqual(moved.pages[0], [.app("/B")])
        XCTAssertEqual(moved.pages[1], [.app("/D"), .app("/A"), .app("/C"), .app("/E")])
    }

    // 7. 隐藏应用的可见索引到真实索引映射（防止错位）
    func testMoveWithHiddenItemsUsingVisibleIndex() {
        // 真实序列：[H1(隐), A, H2(隐), B, C]
        // 可见序列：[A(0), B(1), C(2)]
        var layout = Layout(pages: [[.app("/H1"), .app("/A"), .app("/H2"), .app("/B"), .app("/C")]])
        layout.customizations["/H1"] = AppCustomization(isHidden: true)
        layout.customizations["/H2"] = AppCustomization(isHidden: true)

        XCTAssertEqual(layout.visibleToLayoutIndex(page: 0, visibleIndex: 0), 1)
        XCTAssertEqual(layout.visibleToLayoutIndex(page: 0, visibleIndex: 1), 3)
        XCTAssertEqual(layout.layoutToVisibleIndex(page: 0, layoutIndex: 2), nil)
        XCTAssertEqual(layout.layoutToVisibleIndex(page: 0, layoutIndex: 4), 2)

        // 将 C 拖到可见索引 1（也就是 A 之后、B 之前）
        let moved = LayoutEngine.move(layout, ids: ["app:/C"], toPage: 0, index: 1, capacity: 10, isVisibleIndex: true)
        XCTAssertEqual(moved.visibleItems(onPage: 0), [.app("/A"), .app("/C"), .app("/B")])
        // 隐藏项未丢失
        XCTAssertTrue(moved.allReferencedAppIDs().contains("/H1"))
        XCTAssertTrue(moved.allReferencedAppIDs().contains("/H2"))
    }

    // 8. 拖拽建文件夹
    func testMakeFolderFromTwoApps() {
        let layout = Layout(pages: [[.app("/A"), .app("/B"), .app("/C")]])
        let result = LayoutEngine.makeFolder(layout, dragged: ["app:/C"], onto: "app:/A", name: "效率")

        XCTAssertEqual(result.pages[0].count, 2)
        guard case .folder(let f) = result.pages[0][0] else {
            return XCTFail("第 0 位应当变为新文件夹")
        }
        XCTAssertEqual(f.name, "效率")
        XCTAssertEqual(f.appIDs, ["/A", "/C"])
        XCTAssertEqual(result.pages[0][1], .app("/B"))
    }

    // 9. 多选合并进现有文件夹 & 不能拖到自身
    func testAddMultipleItemsToExistingFolder() {
        let existing = Folder(name: "开发", appIDs: ["/Xcode", "/Term"])
        let layout = Layout(pages: [[.folder(existing), .app("/Git"), .app("/VSCode")]])
        let merged = LayoutEngine.addToFolder(layout, ids: ["app:/Git", "app:/VSCode"], folderID: existing.id)

        XCTAssertEqual(merged.pages[0].count, 1)
        XCTAssertEqual(merged.pages[0][0].folderValue?.appIDs, ["/Xcode", "/Term", "/Git", "/VSCode"])

        // 拖到自身保持不变
        let selfDrop = LayoutEngine.makeFolder(layout, dragged: ["folder:\(existing.id.uuidString)"], onto: "folder:\(existing.id.uuidString)", name: "X")
        XCTAssertEqual(selfDrop.pages, layout.pages)
    }

    // 10. 从文件夹移出应用，文件夹清空时自动删除
    func testRemoveFromFolderAndAutoDeleteWhenEmpty() {
        let folder = Folder(name: "临时", appIDs: ["/A"])
        let layout = Layout(pages: [[.folder(folder), .app("/B")]])
        let after = LayoutEngine.removeFromFolder(layout, appID: "/A", folderID: folder.id, toPage: 0, index: 1, capacity: 5)

        XCTAssertEqual(after.pages[0], [.app("/B"), .app("/A")])
        XCTAssertNil(after.folder(withID: folder.id))
    }

    // 11. 文件夹内部重排与重命名/设色
    func testFolderInternalReorderRenameAndColor() {
        let folder = Folder(name: "旧名", appIDs: ["/A", "/B", "/C"])
        let layout = Layout(pages: [[.folder(folder)]])
        let reordered = LayoutEngine.reorderInsideFolder(layout, folderID: folder.id, appID: "/C", toIndex: 0)
        XCTAssertEqual(reordered.folder(withID: folder.id)?.appIDs, ["/C", "/A", "/B"])

        let renamed = LayoutEngine.renameFolder(reordered, folderID: folder.id, name: "新名称")
        XCTAssertEqual(renamed.folder(withID: folder.id)?.name, "新名称")

        let colored = LayoutEngine.setFolderColor(renamed, folderID: folder.id, colorHex: "#3B82F6")
        XCTAssertEqual(colored.folder(withID: folder.id)?.colorHex, "#3B82F6")
    }

    // 12. 解散文件夹并级联到下一页
    func testUngroupFolderInsertsInPlaceAndCascades() {
        let folder = Folder(name: "组", appIDs: ["/F1", "/F2", "/F3"])
        let layout = Layout(pages: [[.app("/A"), .folder(folder), .app("/B")]])
        let result = LayoutEngine.ungroup(layout, folderID: folder.id, capacity: 3)

        XCTAssertEqual(result.pages.count, 2)
        XCTAssertEqual(result.pages[0], [.app("/A"), .app("/F1"), .app("/F2")])
        XCTAssertEqual(result.pages[1], [.app("/F3"), .app("/B")])
    }

    // 13. Reconcile：新增应用追加并打“新”标记、卸载应用移除并清掉空文件夹
    func testReconcileAddsNewAndPrunesRemovedApps() {
        let folder = Folder(name: "将被清空", appIDs: ["/Applications/Old.app"])
        let existing = Layout(pages: [[.app("/Applications/Stay.app"), .folder(folder)]])
        let installed = [makeApp("Stay"), makeApp("BrandNew")]

        let reconciled = LayoutEngine.reconcile(existing, installed: installed, capacity: 5)
        XCTAssertEqual(reconciled.pages[0], [.app("/Applications/Stay.app"), .app("/Applications/BrandNew.app")])
        XCTAssertTrue(reconciled.isAppNew("/Applications/BrandNew.app"))
        XCTAssertFalse(reconciled.isAppNew("/Applications/Stay.app"))

        // 首次建库不应全部标“新”
        let initial = LayoutEngine.reconcile(Layout(), installed: installed, capacity: 5)
        XCTAssertFalse(initial.isAppNew("/Applications/BrandNew.app"))
    }

    // 14. Compact 跨页紧凑整理
    func testCompactFillsPageGaps() {
        let layout = Layout(pages: [
            [.app("/1"), .app("/2")],
            [.app("/3"), .app("/4")],
            [.app("/5")]
        ])
        let compacted = LayoutEngine.compact(layout, capacity: 3)
        XCTAssertEqual(compacted.pages.count, 2)
        XCTAssertEqual(compacted.pages[0], [.app("/1"), .app("/2"), .app("/3")])
        XCTAssertEqual(compacted.pages[1], [.app("/4"), .app("/5")])
    }

    // 15. GridMetrics 槽位与图标中心命中判定
    func testGridMetricsHitDetection() {
        let metrics = GridMetrics(
            containerSize: CGSize(width: 1400, height: 900),
            rows: 5,
            columns: 7,
            iconSize: 96
        )
        let iCenter = metrics.iconCenter(forIndex: 8) // 第 2 行第 2 列
        let hitCenter = metrics.slot(at: iCenter)
        XCTAssertEqual(hitCenter?.index, 8)
        XCTAssertEqual(hitCenter?.isOverIconCenter, true)
        XCTAssertEqual(hitCenter?.isOverTile, true)

        // 距离图标中心超出 0.32 * iconSize 但在瓦片边缘
        let edgePoint = CGPoint(x: iCenter.x + metrics.effectiveIconSize * 0.45, y: iCenter.y)
        let hitEdge = metrics.slot(at: edgePoint)
        XCTAssertEqual(hitEdge?.index, 8)
        XCTAssertEqual(hitEdge?.isOverIconCenter, false)
        XCTAssertEqual(hitEdge?.isOverTile, true)

        // 搜索栏上方区域不在网格内
        XCTAssertNil(metrics.slot(at: CGPoint(x: 700, y: 20)))
    }
}
