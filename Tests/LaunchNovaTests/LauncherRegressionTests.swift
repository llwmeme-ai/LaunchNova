import AppKit
import XCTest
import LaunchNovaCore
@testable import LaunchNova

/// 使用独立偏好、临时布局和虚拟扫描结果，不依赖本机安装了哪些应用。
final class LauncherRegressionTests: XCTestCase {
    @MainActor
    private func makeModel(count: Int = 20) throws -> LauncherViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "LaunchNovaTests." + UUID().uuidString
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let prefs = PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let library = AppLibrary(preferences: prefs, persistence: PersistenceStore(baseDirectory: directory))
        let apps = (0..<count).map { number in
            AppRecord(path: directory.appendingPathComponent("Demo\(number).app").path, name: "Demo\(number)")
        }
        library.applyScannedApps(apps, markNewAsBadge: false)
        return LauncherViewModel(library: library, preferences: prefs)
    }

    @MainActor
    func testSearchBeyondFirstScreenAndNewQuery() async throws {
        let model = try makeModel()
        model.updateGrid(rows: 3, columns: 5)
        model.searchQuery = "Demo"
        XCTAssertEqual(model.searchResults.count, 20)
        for _ in 0..<3 { model.moveSearchSelection(delta: 5) }
        XCTAssertEqual(model.selectedSearchIndex, 15)
        model.searchQuery = "Demo19"
        XCTAssertEqual(model.selectedSearchIndex, 0)
        model.searchQuery = "   "
        XCTAssertTrue(model.searchResults.isEmpty)
    }

    @MainActor
    func testSearchSelectionAlwaysInBoundsForIncompleteRows() async throws {
        let model = try makeModel(count: 2)
        model.searchQuery = "Demo"
        for columns in 3...10 {
            for delta in [-columns, columns, -1, 1] {
                model.moveSearchSelection(delta: delta)
                XCTAssertTrue(model.searchResults.indices.contains(model.selectedSearchIndex))
            }
        }
        model.searchQuery = "不存在的名字"
        model.moveSearchSelection(delta: -10)
        XCTAssertEqual(model.selectedSearchIndex, 0)
    }

    @MainActor
    func testRescanClampsPageClearsMissingFolderAndRefreshesSearch() async throws {
        let model = try makeModel(count: 41)
        let apps = model.library.allApps
        let folder = Folder(name: "临时", appIDs: [apps[0].id])
        var layout = model.library.layout
        layout.pages[0][0] = .folder(folder)
        model.applyLayoutChange(layout)
        model.updateGrid(rows: 3, columns: 3)
        model.goToPage(4)
        XCTAssertEqual(model.currentPage, 4)
        model.openFolder(folder.id, from: nil)
        model.searchQuery = "Demo"
        model.library.applyScannedApps([apps[1]], markNewAsBadge: false)
        model.refreshAfterLibraryChange()
        XCTAssertEqual(model.currentPage, 0)
        XCTAssertNil(model.openFolderID)
        XCTAssertEqual(model.searchResults.map(\.app.id), [apps[1].id])
    }

    @MainActor
    func testGridResizeWithUndoRedoPreservesOrderAndCapacity() async throws {
        let model = try makeModel(count: 31)
        let items = model.library.layout.pages.flatMap { $0 }
        model.applyLayoutChange(Layout(pages: [Array(items.reversed())]))
        model.updateGrid(rows: 3, columns: 3)
        XCTAssertEqual(model.displayPages.map(\.count), [9, 9, 9, 4])
        model.undo()
        XCTAssertEqual(model.displayPages.flatMap { $0 }, items)
        XCTAssertEqual(model.displayPages.map(\.count), [9, 9, 9, 4])
        model.redo()
        XCTAssertEqual(model.displayPages.flatMap { $0 }, Array(items.reversed()))
        model.updateGrid(rows: 4, columns: 5)
        XCTAssertEqual(model.displayPages.map(\.count), [20, 11])
        XCTAssertEqual(model.library.persistence.loadLayout()?.pages, model.library.layout.pages)
    }

    @MainActor
    func testGrowingGridKeepsManuallySeparatedPages() async throws {
        let model = try makeModel()
        let items = model.displayPages[0]
        let pages = [Array(items.prefix(3)), Array(items.dropFirst(3))]
        model.applyLayoutChange(Layout(pages: pages))
        model.updateGrid(columns: 10)
        XCTAssertEqual(model.displayPages, pages)
    }

    @MainActor
    func testSortedFolderDoesNotRewriteCustomOrder() async throws {
        let model = try makeModel(count: 3)
        let ids = model.library.allApps.map(\.id)
        let folder = Folder(name: "工具", appIDs: Array(ids.reversed()))
        model.applyLayoutChange(Layout(pages: [[.folder(folder)]]))
        model.preferences.sortMode = .name
        XCTAssertEqual(model.displayedFolder(withID: folder.id)?.appIDs, ids)
        model.preferences.sortInsideFolders = false
        XCTAssertEqual(model.displayedFolder(withID: folder.id), folder)
        XCTAssertEqual(model.library.layout.folder(withID: folder.id), folder)
    }

    @MainActor
    func testSearchRespectsHiddenAppsAndUndo() async throws {
        let model = try makeModel(count: 2)
        model.searchQuery = "Demo"
        let id = model.library.allApps[0].id
        model.applyLayoutChange(LayoutEngine.setHidden(model.library.layout, appIDs: [id], hidden: true, capacity: 35))
        XCTAssertEqual(model.searchResults.count, 1)
        model.preferences.showHiddenInSearch = true
        model.recomputeSearchResults()
        XCTAssertEqual(model.searchResults.count, 2)
        model.preferences.showHiddenInSearch = false
        model.undo()
        XCTAssertEqual(model.searchResults.count, 2)
    }

    @MainActor
    func testNewAppCategoryAfterPartialCopyAndRestart() async throws {
        let model = try makeModel(count: 2)
        let library = model.library
        XCTAssertFalse(model.preferences.autoCategorizeNewApps)
        model.preferences.autoCategorizeNewApps = true
        let original = library.allApps
        let bundle = library.persistence.baseDirectory.appendingPathComponent("DemoMusic.app")
        let contents = bundle.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let partial = try XCTUnwrap(AppScanner.parseAppBundle(at: bundle))
        library.applyScannedApps(original + [partial], markNewAsBadge: true)
        XCTAssertFalse(library.layout.allReferencedAppIDs().contains(partial.id))
        let info = ["CFBundleIdentifier": "test.DemoMusic", "LSApplicationCategoryType": "public.app-category.music"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        let ready = try XCTUnwrap(AppScanner.parseAppBundle(at: bundle))
        library.applyScannedApps(original + [ready], markNewAsBadge: true)
        let saved = try XCTUnwrap(library.persistence.loadLayout())
        XCTAssertEqual(saved.pages.first?.last?.folderValue?.appIDs, [ready.id])
        XCTAssertTrue(saved.isAppNew(ready.id))
        library.applyScannedApps(original + [ready], markNewAsBadge: true)
        XCTAssertEqual(library.layout.pages.first?.last?.folderValue?.id, saved.pages.first?.last?.folderValue?.id)
        library.recordAppLaunch(ready)
        XCTAssertFalse(library.layout.isAppNew(ready.id))
    }

    @MainActor
    func testHoverReadsOnlyTheLastVisibleBadgeAndKeepsSearchSelection() async throws {
        let model = try makeModel(count: 1)
        let controller = InteractionController(viewModel: model)
        let a = AppRecord(path: "/DemoA.app", name: "DemoA")
        let b = AppRecord(path: "/DemoB.app", name: "DemoB")
        model.library.applyScannedApps(model.library.allApps + [a, b], markNewAsBadge: true)
        model.isPresented = true
        model.searchQuery = "Demo"
        model.selectedSearchIndex = 1
        let revision = model.library.layoutRevision
        controller.trackBadgeHover(a.id, searching: true)
        controller.cancelBadgeHover(for: a.id)
        controller.trackBadgeHover(b.id, searching: true)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(model.library.layout.isAppNew(b.id))
        controller.trackBadgeHover(b.id, searching: true)
        try await Task.sleep(for: .milliseconds(480))
        let saved = try XCTUnwrap(model.library.persistence.loadLayout())
        XCTAssertTrue(saved.isAppNew(a.id))
        XCTAssertFalse(saved.isAppNew(b.id))
        XCTAssertEqual(model.library.layoutRevision, revision)
        XCTAssertEqual(model.selectedSearchIndex, 1)
        XCTAssertFalse(model.canUndo)
    }

    @MainActor
    func testBadgeVisibilityFolderClearingAndLayoutUndo() async throws {
        let model = try makeModel(count: 1)
        let library = model.library
        let a = AppRecord(path: "/DemoA.app", name: "DemoA")
        let b = AppRecord(path: "/DemoB.app", name: "DemoB")
        library.applyScannedApps(library.allApps + [a, b], markNewAsBadge: true)
        XCTAssertTrue(library.showsNewBadge(a.id))
        model.preferences.showNewAppBadges = false
        XCTAssertFalse(library.showsNewBadge(a.id))
        XCTAssertTrue(library.layout.isAppNew(a.id))
        model.preferences.showNewAppBadges = true
        // 布局 JSON 使用秒精度的 ISO 8601 时间。
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let folder = Folder(name: "工具", appIDs: [a.id], createdAt: date, updatedAt: date)
        var layout = library.layout
        layout.pages[0][1] = .folder(folder)
        model.applyLayoutChange(layout)
        library.clearFolderBadges(folder.id)
        XCTAssertFalse(library.showsNewBadge(a.id))
        XCTAssertTrue(library.showsNewBadge(b.id))
        model.undo()
        XCTAssertFalse(library.layout.isAppNew(a.id))
        library.clearAllNewBadges()
        model.redo()
        XCTAssertFalse(library.layout.isAppNew(b.id))
        XCTAssertEqual(library.layout.pages, layout.pages)
        let saved = try XCTUnwrap(library.persistence.loadLayout())
        XCTAssertEqual(saved.pages, layout.pages)
        XCTAssertFalse(saved.isAppNew(a.id))
        XCTAssertFalse(saved.isAppNew(b.id))
    }

    @MainActor
    func testBackupAppearanceAndLegacyDefaults() async throws {
        let prefs = try makeModel().preferences
        XCTAssertEqual(prefs.labelFontSize, 14)
        prefs.labelFontSize = 17
        prefs.animationSpeed = 1.6
        prefs.hideDockWhenActive = true
        prefs.avoidNotchArea = false
        prefs.autoCategorizeNewApps = true
        XCTAssertTrue(prefs.showNewAppBadges)
        prefs.showNewAppBadges = false
        let backup = LaunchNovaBackup(layout: Layout(), preferences: prefs.toBackupPreferences())
        prefs.autoCategorizeNewApps = false
        prefs.showNewAppBadges = true
        let data = try BackupCodec.encode(backup)
        prefs.animationSpeed = 1
        prefs.hideDockWhenActive = false
        prefs.avoidNotchArea = true
        prefs.applyBackupPreferences(try XCTUnwrap(BackupCodec.decode(data).preferences))
        XCTAssertEqual(prefs.labelFontSize, 17)
        XCTAssertEqual(prefs.animationSpeed, 1.6)
        XCTAssertTrue(prefs.autoCategorizeNewApps)
        XCTAssertFalse(prefs.showNewAppBadges)
        XCTAssertTrue(prefs.hideDockWhenActive)
        XCTAssertFalse(prefs.avoidNotchArea)
        let legacy = LaunchNovaBackup(layout: Layout(), preferences: BackupPreferences(labelFontSize: 13))
        let decoded = try BackupCodec.decode(BackupCodec.encode(legacy))
        prefs.applyBackupPreferences(try XCTUnwrap(decoded.preferences))
        XCTAssertEqual(prefs.labelFontSize, 13)
        XCTAssertEqual(prefs.animationSpeed, 1.6)
        XCTAssertTrue(prefs.autoCategorizeNewApps)
        XCTAssertFalse(prefs.showNewAppBadges)
        XCTAssertTrue(prefs.hideDockWhenActive)
        XCTAssertFalse(prefs.avoidNotchArea)
    }

    @MainActor
    func testSnapshotScanLeavesSavedLayoutAlone() async throws {
        let library = try makeModel().library
        let before = try Data(contentsOf: library.persistence.layoutFileURL)
        library.applyScannedApps([], markNewAsBadge: false, persist: false)
        XCTAssertTrue(library.layout.allReferencedAppIDs().isEmpty)
        XCTAssertEqual(try Data(contentsOf: library.persistence.layoutFileURL), before)
    }

    @MainActor
    func testAppLongPressToleratesSmallPointerMovements() async throws {
        let model = try makeModel(count: 1)
        let controller = InteractionController(viewModel: model)
        let start = controller.currentMetrics.iconCenter(forIndex: 0)
        let limit = CGPoint(x: start.x + 8, y: start.y)
        var dismissed = false
        model.onRequestDismissWithoutRestore = { dismissed = true }
        controller.handleMouseDown(at: start, modifiers: [])
        // 来回移动的路程超过 8 点，但指针始终在按下位置的容差内。
        for point in [CGPoint(x: start.x + 3, y: start.y + 3),
                      CGPoint(x: start.x - 5, y: start.y), limit] {
            controller.handleMouseDragged(at: point, modifiers: [])
            XCTAssertNil(model.dragSession)
        }
        XCTAssertFalse(model.isEditMode)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertTrue(model.isEditMode)
        XCTAssertNil(model.pressedItemID)
        controller.handleMouseUp(at: limit, modifiers: [])
        XCTAssertTrue(model.isEditMode)
        XCTAssertFalse(dismissed)
        XCTAssertFalse(model.canUndo)
    }

    @MainActor
    func testAppDragBeyondToleranceCancelsLongPressEvenAfterReturning() async throws {
        let model = try makeModel(count: 1)
        let controller = InteractionController(viewModel: model)
        let start = controller.currentMetrics.iconCenter(forIndex: 0)
        let outside = CGPoint(x: start.x + 6, y: start.y + 6)
        controller.handleMouseDown(at: start, modifiers: [])
        controller.handleMouseDragged(at: outside, modifiers: [])
        XCTAssertEqual(model.dragSession?.currentPoint, outside)
        controller.handleMouseDragged(at: start, modifiers: [])
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertFalse(model.isEditMode)
        XCTAssertEqual(model.dragSession?.currentPoint, start)
        controller.handleMouseUp(at: start, modifiers: [])
        XCTAssertNil(model.dragSession)
        XCTAssertFalse(model.canUndo)
    }

    @MainActor
    func testScrollableGridAcceptsFirstDragAtEightPoints() async throws {
        let model = try makeModel(count: 1)
        let controller = InteractionController(viewModel: model)
        let app = try XCTUnwrap(model.library.allApps.first)
        let start = CGPoint(x: 300, y: 200)
        let point = CGPoint(x: 308, y: 200)
        for mode in [DisplayMode.fullScreenScroll, .window] {
            model.preferences.displayMode = mode
            controller.beginScrollableAppDrag(appID: app.id, from: start, at: point)
            XCTAssertEqual(model.dragSession?.currentPoint, point)
            controller.cancelPointerInteraction()
        }
    }

    @MainActor
    func testEditModeSuppressesLaunchAndTypingExitsEditing() async throws {
        let model = try makeModel()
        var dismissed = false
        model.onRequestDismissWithoutRestore = { dismissed = true }
        model.isEditMode = true
        model.launchApp(model.library.allApps[0])
        XCTAssertFalse(dismissed)
        model.searchQuery = "Demo"
        XCTAssertFalse(model.isEditMode)
    }
}

extension LauncherRegressionTests {
    @MainActor
    func testAppearancePreviewRespectsVisibilityFoldersAndSelectedPage() async throws {
        let model = try makeModel(count: 20)
        model.updateGrid(rows: 3, columns: 3)
        let ids = model.library.allApps.map(\.id)
        let folder = Folder(name: "办公", appIDs: [ids[0], ids[1]])
        let items = [LayoutItem.folder(folder)] + ids.dropFirst(2).map(LayoutItem.app)
        model.applyLayoutChange(Layout(pages: [items], customizations: [ids[2]: AppCustomization(isHidden: true)]))
        model.preferences.sortMode = .name
        model.preferences.sortDirection = .descending
        XCTAssertEqual(model.appearancePreviewItems.first?.folderValue?.id, folder.id)
        model.goToPage(1)
        XCTAssertEqual(model.appearancePreviewItems, model.displayPages[1])
        model.preferences.displayMode = .window
        XCTAssertEqual(model.appearancePreviewItems, model.displayPages[0])
        XCTAssertFalse(model.appearancePreviewItems.contains(.app(ids[2])))
    }

    @MainActor
    func testWallpaperContrastChangesWithDimming() async throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8,
                                              bytesPerRow: 24, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        let bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        let white = RenderedWallpaper(image: try XCTUnwrap(context.makeImage()))
        XCTAssertTrue(white.needsDarkLabels(dimAmount: 0.25))
        XCTAssertFalse(white.needsDarkLabels(dimAmount: 0.65))
        context.setFillColor(gray: 0.1, alpha: 1)
        context.fill(bounds)
        let dark = RenderedWallpaper(image: try XCTUnwrap(context.makeImage()))
        XCTAssertFalse(dark.needsDarkLabels(dimAmount: 0))
    }

    @MainActor
    func testFrequentAppsExcludeHiddenAndColdLaunchIsCountedOnlyOnNotification() async throws {
        let model = try makeModel(count: 3)
        let library = model.library
        let apps = library.allApps
        library.recordAppLaunch(apps[0])
        XCTAssertEqual(library.usageStore.record(for: apps[0].id)?.launchCount ?? 0, 0)
        for app in apps { library.usageStore.recordLaunch(appID: app.id) }
        library.usageStore.recordLaunch(appID: apps[0].id)
        XCTAssertEqual(library.topFrequentApps().first?.id, apps[0].id)
        model.applyLayoutChange(LayoutEngine.setHidden(library.layout, appIDs: [apps[0].id], hidden: true, capacity: 35))
        XCTAssertFalse(library.topFrequentApps().contains { $0.id == apps[0].id })
        library.usageStore.flush()
    }

    func testDenseGridDoesNotOverlapNextRowWithLargeLabels() {
        let metrics = GridMetrics(containerSize: CGSize(width: 1200, height: 740), rows: 10, columns: 10,
                                  labelFontSize: 18, topInset: 130, bottomInset: 62)
        XCTAssertLessThanOrEqual(metrics.effectiveIconSize + 23 + 10, metrics.cellHeight)
        for index in 0..<metrics.pageCapacity {
            let center = metrics.iconCenter(forIndex: index)
            XCTAssertEqual(metrics.slot(at: center)?.index, index)
        }
    }

    func testPageWindowReusesNeighboursAtBothEnds() {
        XCTAssertEqual(PageWindow.indices(current: 0, count: 0), 0...0)
        for count in 1...24 {
            for current in 0..<count {
                let range = PageWindow.indices(current: current, count: count)
                XCTAssertEqual(range.count, min(count, 3))
                XCTAssertTrue(range.allSatisfy { (0..<count).contains($0) })
                for page in max(0, current - 1)...min(count - 1, current + 1) {
                    XCTAssertTrue(range.contains(page))
                }
            }
        }
        XCTAssertEqual(PageWindow.indices(current: 0, count: 5), PageWindow.indices(current: 1, count: 5))
        XCTAssertEqual(PageWindow.indices(current: 4, count: 5), PageWindow.indices(current: 3, count: 5))
    }

    @MainActor
    func testPanelStartsAtClickedIconWithAnyAnchor() async {
        let size = CGSize(width: 1728, height: 1117)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for anchor in [CGPoint.zero, CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 1)] {
            let ax = size.width * anchor.x
            let ay = size.height * anchor.y
            for origin in [nil, CGPoint(x: 241, y: 196), CGPoint(x: 1490, y: 830)] {
                let t = FolderAnimationHost.collapsedTransform(size: size, origin: origin, anchor: anchor)
                let result = CGPoint(x: center.x - ax, y: center.y - ay).applying(t)
                XCTAssertEqual(result.x + ax, (origin ?? center).x, accuracy: 0.001)
                XCTAssertEqual(result.y + ay, (origin ?? center).y, accuracy: 0.001)
                XCTAssertEqual(t.a, 0.18)
                XCTAssertEqual(t.d, 0.18)
            }
        }
    }

    @MainActor
    func testPrepareOnlyCurrentFolderAndCancelWithoutOpening() async throws {
        let model = try makeModel(count: 4)
        let apps = model.library.allApps
        let folder = Folder(name: "应用", appIDs: [apps[0].id, apps[1].id])
        let item = LayoutItem.folder(folder)
        model.applyLayoutChange(Layout(pages: [[item, .app(apps[2].id)], [.app(apps[3].id)]]))
        let controller = InteractionController(viewModel: model)
        let point = controller.currentMetrics.iconCenter(forIndex: 0)
        controller.handleMouseDown(at: point, modifiers: [])
        XCTAssertNil(model.openFolderID)
        XCTAssertEqual(model.folderForPresentation, folder.id)
        controller.cancelPointerInteraction()
        XCTAssertNil(model.folderForPresentation)
        controller.handleMouseDown(at: point, modifiers: [])
        model.isEditMode = true
        XCTAssertNil(model.folderForPresentation)
        model.isEditMode = false
        controller.handleMouseUp(at: point, modifiers: [])
        XCTAssertEqual(model.openFolderID, folder.id)
        XCTAssertTrue(model.isFolderExpanded)
        XCTAssertEqual(model.folderForPresentation, folder.id)
        model.dismissOpenFolderImmediately()
        XCTAssertNil(model.folderForPresentation)
        model.pressedItemID = item.id
        model.goToPage(1)
        XCTAssertNil(model.folderForPresentation)
        model.goToPage(0)
        model.preferences.displayMode = .window
        XCTAssertNil(model.folderForPresentation)
    }
}

extension LauncherRegressionTests {
    @MainActor
    func testHoldKeepsSearchAndSuppressesReleaseAcrossDisplayModes() async throws {
        for mode in DisplayMode.allCases {
            let model = try makeModel(count: 3)
            model.preferences.displayMode = mode
            model.searchQuery = "Demo"
            model.selectedSearchIndex = 1
            let results = model.searchResults.map(\.id)
            let controller = InteractionController(viewModel: model)
            var dismissed = false
            model.onRequestDismissWithoutRestore = { dismissed = true }
            controller.beginPrimaryPress(modifiers: [])
            controller.recognizeTileHold()
            XCTAssertTrue(model.isEditMode)
            XCTAssertEqual(model.searchQuery, "Demo")
            XCTAssertEqual(model.selectedSearchIndex, 1)
            XCTAssertEqual(model.searchResults.map(\.id), results)
            controller.interruptPress()
            XCTAssertTrue(model.isEditMode)
            controller.activateTile(model.library.allApps[0])
            controller.endPrimaryPress()
            XCTAssertFalse(dismissed)
            model.searchQuery = ""
            XCTAssertFalse(model.isEditMode)
        }
    }

    @MainActor
    func testInterruptedPressCannotActivateOrEnterEditMode() async throws {
        let model = try makeModel(count: 2)
        model.preferences.displayMode = .fullScreenScroll
        let controller = InteractionController(viewModel: model)
        var dismissed = false
        model.onRequestDismissWithoutRestore = { dismissed = true }
        controller.beginPrimaryPress(modifiers: [])
        controller.interruptPress()
        controller.recognizeTileHold()
        controller.activateTile(model.library.allApps[0])
        XCTAssertFalse(dismissed)
        XCTAssertFalse(model.isEditMode)
        controller.endPrimaryPress()
        for flags: NSEvent.ModifierFlags in [.command, .control] {
            controller.beginPrimaryPress(modifiers: flags)
            controller.recognizeTileHold()
            controller.endPrimaryPress()
            XCTAssertFalse(model.isEditMode)
        }
        controller.beginPrimaryPress(modifiers: [])
        controller.cancelPointerInteraction()
        controller.recognizeTileHold()
        XCTAssertFalse(model.isEditMode)
        controller.beginPrimaryPress(modifiers: [])
        controller.recognizeTileHold()
        XCTAssertTrue(model.isEditMode)
    }

    @MainActor
    func testScrollCancelsPagedPressAndPreservesActiveDrag() async throws {
        let model = try makeModel(count: 2)
        let controller = InteractionController(viewModel: model)
        let start = controller.currentMetrics.iconCenter(forIndex: 0)
        var dismissed = false
        model.onRequestDismissWithoutRestore = { dismissed = true }
        controller.handleMouseDown(at: start, modifiers: [])
        controller.interruptPress()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(model.pressedItemID)
        XCTAssertFalse(model.isEditMode)
        controller.handleMouseUp(at: start, modifiers: [])
        XCTAssertFalse(dismissed)

        controller.handleMouseDown(at: start, modifiers: [])
        controller.handleMouseDragged(at: CGPoint(x: start.x + 12, y: start.y), modifiers: [])
        let drag = try XCTUnwrap(model.dragSession)
        controller.interruptPress()
        XCTAssertEqual(model.dragSession, drag)
        controller.cancelPointerInteraction()
        XCTAssertFalse(model.canUndo)
    }

    @MainActor
    func testGridDragTakesPrecedenceOverHoldInScrollableModes() async throws {
        for mode in [DisplayMode.fullScreenScroll, .window] {
            let model = try makeModel(count: 2)
            model.preferences.displayMode = mode
            let controller = InteractionController(viewModel: model)
            let start = CGPoint(x: 200, y: 200)
            controller.beginPrimaryPress(modifiers: [])
            controller.beginScrollableAppDrag(appID: model.library.allApps[0].id, from: start,
                                               at: CGPoint(x: start.x + 8, y: start.y))
            controller.recognizeTileHold()
            controller.interruptPress()
            XCTAssertNotNil(model.dragSession)
            XCTAssertFalse(model.isEditMode)
            controller.cancelPointerInteraction()
        }
    }
}
