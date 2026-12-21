import XCTest
@testable import LaunchNovaCore

final class SortEngineTests: XCTestCase {

    private func fixture() -> (Layout, [String: AppRecord], [String: AppUsageRecord], Folder) {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let appA = AppRecord(path: "/Applications/Alpha.app", name: "Alpha", category: "public.app-category.utilities", dateAdded: now.addingTimeInterval(-100))
        let appB = AppRecord(path: "/Applications/Beta.app", name: "Beta", category: "public.app-category.developer-tools", dateAdded: now.addingTimeInterval(-300))
        let appC = AppRecord(path: "/Applications/Gamma.app", name: "Gamma", category: "public.app-category.productivity", dateAdded: now.addingTimeInterval(-50))
        let appZ = AppRecord(path: "/Applications/Zeta.app", name: "Zeta", category: "public.app-category.games", dateAdded: now.addingTimeInterval(-200))

        let folder = Folder(name: "MidFolder", appIDs: [appZ.id, appC.id], createdAt: now.addingTimeInterval(-400))
        let layout = Layout(pages: [[.app(appB.id), .folder(folder), .app(appA.id)]])

        let apps = Dictionary(uniqueKeysWithValues: [appA, appB, appC, appZ].map { ($0.id, $0) })
        let usage: [String: AppUsageRecord] = [
            appA.id: AppUsageRecord(appID: appA.id, launchCount: 5, lastUsedDate: now.addingTimeInterval(-200)),
            appB.id: AppUsageRecord(appID: appB.id, launchCount: 50, lastUsedDate: now.addingTimeInterval(-10)),
            appC.id: AppUsageRecord(appID: appC.id, launchCount: 12, lastUsedDate: now.addingTimeInterval(-50)),
            appZ.id: AppUsageRecord(appID: appZ.id, launchCount: 1, lastUsedDate: now.addingTimeInterval(-500))
        ]
        return (layout, apps, usage, folder)
    }

    // 25. 自定义排序保持原序
    func testCustomSortPreservesOrder() {
        let (layout, apps, usage, _) = fixture()
        let pages = SortEngine.sortedPages(from: layout, apps: apps, usage: usage, mode: .custom, direction: .ascending, folderPlacement: .beforeApps, sortInsideFolders: false, capacity: 10)
        XCTAssertEqual(pages, layout.pages)
    }

    // 26. 名称排序 × 3 种文件夹位置
    func testNameSortWithAllThreeFolderPlacements() {
        let (layout, apps, usage, folder) = fixture()

        let before = SortEngine.sortedPages(from: layout, apps: apps, usage: usage, mode: .name, direction: .ascending, folderPlacement: .beforeApps, sortInsideFolders: true, capacity: 10)
        XCTAssertEqual(before[0].map(\.id), ["folder:\(folder.id.uuidString)", "app:/Applications/Alpha.app", "app:/Applications/Beta.app"])
        // 文件夹内同步排序：Gamma 在 Zeta 前
        XCTAssertEqual(before[0][0].folderValue?.appIDs, ["/Applications/Gamma.app", "/Applications/Zeta.app"])

        let after = SortEngine.sortedPages(from: layout, apps: apps, usage: usage, mode: .name, direction: .ascending, folderPlacement: .afterApps, sortInsideFolders: false, capacity: 10)
        XCTAssertEqual(after[0].map(\.id), ["app:/Applications/Alpha.app", "app:/Applications/Beta.app", "folder:\(folder.id.uuidString)"])
        // 不排文件夹内：保持 Zeta 在 Gamma 前
        XCTAssertEqual(after[0][2].folderValue?.appIDs, ["/Applications/Zeta.app", "/Applications/Gamma.app"])

        let mixed = SortEngine.sortedPages(from: layout, apps: apps, usage: usage, mode: .name, direction: .ascending, folderPlacement: .mixed, sortInsideFolders: false, capacity: 10)
        // Alpha < Beta < MidFolder
        XCTAssertEqual(mixed[0].map(\.id), ["app:/Applications/Alpha.app", "app:/Applications/Beta.app", "folder:\(folder.id.uuidString)"])
    }

    // 27. 添加日期 / 最近使用 / 使用频次 / 分类排序
    func testDateUsageAndCategorySortModes() {
        let (layout, apps, usage, _) = fixture()

        // 使用频次降序：Beta(50) > Alpha(5)
        let byUse = SortEngine.sortedPages(from: layout, apps: apps, usage: usage, mode: .useCount, direction: .descending, folderPlacement: .afterApps, sortInsideFolders: true, capacity: 10)
        XCTAssertEqual(byUse[0][0], .app("/Applications/Beta.app"))
        XCTAssertEqual(byUse[0][1], .app("/Applications/Alpha.app"))

        // 最近使用降序：Beta(-10) > Alpha(-200)
        let byLastUsed = SortEngine.sortedPages(from: layout, apps: apps, usage: usage, mode: .lastUsed, direction: .descending, folderPlacement: .afterApps, sortInsideFolders: false, capacity: 10)
        XCTAssertEqual(byLastUsed[0][0], .app("/Applications/Beta.app"))

        // 添加日期降序：Alpha(-100) > Beta(-300)
        let byDateAdded = SortEngine.sortedPages(from: layout, apps: apps, usage: usage, mode: .dateAdded, direction: .descending, folderPlacement: .afterApps, sortInsideFolders: false, capacity: 10)
        XCTAssertEqual(byDateAdded[0][0], .app("/Applications/Alpha.app"))

        // 分类排序（全部模式不崩溃且完整保留 3 个条目）
        let byCat = SortEngine.sortedPages(from: layout, apps: apps, usage: usage, mode: .category, direction: .ascending, folderPlacement: .beforeApps, sortInsideFolders: true, capacity: 10)
        XCTAssertEqual(byCat[0].count, 3)
    }

    // 28. 智能分类映射与预览应用
    func testCategoryMapperSmartFolders() {
        let apps = [
            AppRecord(path: "/Applications/Xcode.app", name: "Xcode", category: "public.app-category.developer-tools"),
            AppRecord(path: "/Applications/ChessGame.app", name: "ChessGame", category: "public.app-category.board-games"),
            AppRecord(path: "/System/Applications/Calculator.app", name: "计算器", category: "public.app-category.utilities", isSystemApp: true),
            AppRecord(path: "/Applications/Unknown.app", name: "Unknown", category: nil)
        ]

        let previews = CategoryMapper.previewSmartFolders(apps: apps, groupAppleApps: true)
        XCTAssertEqual(previews.map(\.name), ["开发工具", "游戏", "系统应用", "其他"])

        var existing = Layout(pages: [[.app(apps[0].id)]])
        existing.customizations[apps[0].id] = AppCustomization(customName: "我的Xcode")
        let applied = CategoryMapper.applySmartFolders(previews: previews, existingLayout: existing, capacity: 10)
        XCTAssertEqual(applied.pages[0].count, 4)
        XCTAssertEqual(applied.customizations[apps[0].id]?.customName, "我的Xcode")
    }
}
