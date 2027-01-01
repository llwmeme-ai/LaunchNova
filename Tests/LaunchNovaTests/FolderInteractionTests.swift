import AppKit
import XCTest
import LaunchNovaCore
@testable import LaunchNova

/// 直接驱动启动台交互控制器，布局与偏好均使用临时副本。
final class FolderInteractionTests: XCTestCase {
    private let source = Folder(name: "工具", appIDs: ["A", "B"])
    private let other = Folder(name: "办公", appIDs: ["C"])
    private let blank = CGPoint(x: 700, y: 720)

    @MainActor
    private func makeController(mode: DisplayMode = .fullScreenPaged) throws -> InteractionController {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "LaunchNovaTests." + UUID().uuidString
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let prefs = PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        prefs.displayMode = mode
        prefs.sortMode = .custom
        let store = PersistenceStore(baseDirectory: directory)
        try store.saveLayout(Layout(pages: [[.folder(source), .folder(other), .app("D")]]))
        let library = AppLibrary(preferences: prefs, persistence: store)
        let model = LauncherViewModel(library: library, preferences: prefs)
        model.openFolder(source.id, from: nil)
        return InteractionController(viewModel: model)
    }

    private func panel(_ count: Int) -> FolderPanelMetrics {
        FolderPanelMetrics(container: CGSize(width: 1440, height: 900), appCount: count,
                           iconSize: 96, labelSize: 14, showLabels: true)
    }

    @MainActor
    private func dragOutside(_ controller: InteractionController, appID: String, folderID: UUID, at point: CGPoint) {
        let ids = controller.viewModel.library.layout.folder(withID: folderID)?.appIDs ?? []
        let metrics = panel(ids.count)
        let start = metrics.center(of: ids.firstIndex(of: appID) ?? 0, scrollOffset: 0)
        controller.beginFolderDrag(appID: appID, folderID: folderID, from: start, at: point,
                                   metrics: metrics, visibleIDs: ids, scrollOffset: 0)
    }

    @MainActor
    func testLiftFollowsGrabPointAndReordersOnceInEveryMode() async throws {
        for mode in DisplayMode.allCases {
            let controller = try makeController(mode: mode)
            let model = controller.viewModel
            let original = model.library.layout
            let metrics = panel(2)
            let center = metrics.center(of: 0, scrollOffset: 0)
            let start = CGPoint(x: center.x + 12, y: center.y - 15)
            let point = CGPoint(x: start.x + 20, y: start.y + 5)
            let target = metrics.center(of: 1, scrollOffset: 0)
            controller.beginFolderDrag(appID: "A", folderID: source.id, from: start, at: point,
                                       metrics: metrics, visibleIDs: source.appIDs, scrollOffset: 0)
            XCTAssertTrue(controller.needsPanelDragEvents)
            XCTAssertEqual(model.dragSession?.previewCenter, CGPoint(x: center.x + 20, y: center.y + 5))
            XCTAssertNil(model.dragPreviewLayout)
            controller.handleMouseDragged(at: target, modifiers: [])
            XCTAssertEqual(model.displayedFolder(withID: source.id)?.appIDs, ["B", "A"])
            XCTAssertEqual(model.library.persistence.loadLayout(), original)
            XCTAssertFalse(model.canUndo)
            controller.handleMouseUp(at: target, modifiers: [])
            controller.handleMouseUp(at: target, modifiers: [])
            XCTAssertEqual(model.undoStack, [original])
            XCTAssertNil(model.dragSession)
            XCTAssertNil(model.dragPreviewLayout)
            XCTAssertEqual(model.openFolderID, source.id)
            XCTAssertEqual(model.library.persistence.loadLayout()?.folder(withID: source.id)?.appIDs, ["B", "A"])
            model.undo()
            XCTAssertEqual(model.library.layout, original)
            model.redo()
            XCTAssertEqual(model.displayedFolder(withID: source.id)?.appIDs, ["B", "A"])
        }
    }

    @MainActor
    func testCancelReturnToOriginAndStaleFolderPreviewDoNotSave() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        let metrics = panel(2)
        let original = model.library.layout
        let start = metrics.center(of: 0, scrollOffset: 0)
        let end = metrics.center(of: 1, scrollOffset: 0)
        for scenario in 0...2 {
            controller.beginFolderDrag(appID: "A", folderID: source.id, from: start, at: end,
                                       metrics: metrics, visibleIDs: source.appIDs, scrollOffset: 0)
            XCTAssertNotNil(model.dragPreviewLayout)
            switch scenario {
            case 0: controller.cancelPointerInteraction()
            case 1: controller.handleMouseUp(at: start, modifiers: [])
            default: model.library.commitLayout(LayoutEngine.renameFolder(original, folderID: other.id, name: "其他"))
            }
            controller.handleMouseUp(at: end, modifiers: [])
            XCTAssertNil(model.dragSession)
            XCTAssertNil(model.dragPreviewLayout)
            XCTAssertFalse(model.canUndo)
            XCTAssertEqual(model.library.persistence.loadLayout()?.folder(withID: source.id)?.appIDs, ["A", "B"])
        }
        XCTAssertEqual(model.library.layout.folder(withID: other.id)?.name, "其他")
    }

    @MainActor
    func testFolderScrollMovesDropSlotWithoutMovingLiftedIconOrHiddenApps() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        let ids = (0..<19).map { "app-\($0)" }
        var folder = source
        folder.appIDs = ids
        folder.appIDs.insert("隐藏", at: 1)
        let layout = LayoutEngine.setHidden(Layout(pages: [[.folder(folder)]]), appIDs: ["隐藏"], hidden: true, capacity: 35)
        model.applyLayoutChange(layout, recordUndo: false)
        let metrics = panel(ids.count)
        let start = metrics.center(of: 0, scrollOffset: 0)
        let end = metrics.center(of: 18, scrollOffset: metrics.maxScroll)
        controller.beginFolderDrag(appID: ids[0], folderID: source.id, from: start, at: end,
                                   metrics: metrics, visibleIDs: ids, scrollOffset: 0)
        let before = model.dragSession?.folder?.targetIndex
        controller.folderDidScroll(other.id, to: metrics.maxScroll)
        XCTAssertEqual(model.dragSession?.folder?.targetIndex, before)
        controller.folderDidScroll(source.id, to: metrics.maxScroll)
        XCTAssertEqual(model.dragSession?.folder?.targetIndex, 18)
        XCTAssertEqual(model.dragSession?.previewCenter, end)
        XCTAssertEqual(model.dragSession?.folderTileOffset, .zero)
        XCTAssertEqual(model.library.layout, layout)
        controller.handleMouseUp(at: end, modifiers: [])
        let saved = try XCTUnwrap(model.library.layout.folder(withID: source.id))
        XCTAssertEqual(saved.appIDs[1], "隐藏")
        XCTAssertEqual(model.library.layout.visibleAppIDs(in: saved), Array(ids.dropFirst()) + [ids[0]])
        XCTAssertEqual(model.undoStack, [layout])
    }

    @MainActor
    func testMovingAcrossBoundaryDoesNotCommitInternalPreview() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        let original = model.library.layout
        let metrics = panel(2)
        let start = metrics.center(of: 0, scrollOffset: 0)
        controller.beginFolderDrag(appID: "A", folderID: source.id, from: start,
                                   at: metrics.center(of: 1, scrollOffset: 0),
                                   metrics: metrics, visibleIDs: source.appIDs, scrollOffset: 0)
        XCTAssertEqual(model.displayedFolder(withID: source.id)?.appIDs, ["B", "A"])
        controller.handleMouseDragged(at: blank, modifiers: [])
        XCTAssertEqual(model.dragSession?.previewCenter, blank)
        XCTAssertEqual(model.dragSession?.startPoint, start)
        XCTAssertEqual(model.dragSession?.folder?.inside, false)
        XCTAssertNil(model.openFolderID)
        XCTAssertEqual(model.library.layout, original)
        controller.handleMouseUp(at: controller.currentMetrics.iconCenter(forIndex: 1), modifiers: [])
        XCTAssertEqual(model.library.layout.folder(withID: other.id)?.appIDs, ["C", "A"])
        XCTAssertEqual(model.undoStack, [original])
        model.undo()
        XCTAssertEqual(model.library.layout, original)
    }

    @MainActor
    func testMenuMoveFromGridPersistsAndUndoesOnce() async throws {
        for mode in DisplayMode.allCases {
            let model = try makeController(mode: mode).viewModel
            model.dismissOpenFolderImmediately()
            let original = model.library.layout
            model.moveApp("D", toFolder: other.id)
            let moved = model.library.layout
            XCTAssertEqual(moved.folder(withID: other.id)?.appIDs, ["C", "D"])
            XCTAssertFalse(moved.pages.joined().contains(.app("D")))
            XCTAssertEqual(model.undoStack, [original])
            XCTAssertEqual(model.library.persistence.loadLayout()?.folder(withID: other.id)?.appIDs, ["C", "D"])
            model.undo()
            XCTAssertEqual(model.library.persistence.loadLayout(), original)
            model.redo()
            XCTAssertEqual(model.library.layout, moved)
        }
    }

    @MainActor
    func testSearchMoveOfLastAppRestoresSourceAndOrderOnUndo() async throws {
        let model = try makeController().viewModel
        model.dismissOpenFolderImmediately()
        let original = model.library.layout
        model.moveApp("C", toFolder: source.id)
        let layout = model.library.layout
        XCTAssertNil(layout.folder(withID: other.id))
        XCTAssertEqual(layout.folder(withID: source.id)?.appIDs, ["A", "B", "C"])
        XCTAssertEqual(layout.pages.count, 1)
        XCTAssertEqual(layout.pages.joined().flatMap(\.containedAppIDs), ["A", "B", "C", "D"])
        XCTAssertEqual(model.undoStack, [original])
        model.undo()
        XCTAssertEqual(model.library.persistence.loadLayout(), original)
    }

    @MainActor
    func testMenuIgnoresStaleAndHiddenItemsWithoutUndo() async throws {
        let model = try makeController().viewModel
        let layout = LayoutEngine.setHidden(model.library.layout, appIDs: ["D", "C"], hidden: true, capacity: 35)
        model.applyLayoutChange(layout, recordUndo: false)
        model.moveApp("A", toFolder: source.id)
        model.moveApp("B", toFolder: UUID())
        model.moveApp("B", toFolder: other.id)
        model.moveApp("D", toFolder: source.id)
        model.moveApp("missing", toFolder: source.id)
        XCTAssertEqual(model.library.layout, layout)
        XCTAssertFalse(model.canUndo)
    }

    @MainActor
    func testRenameDraftCancellationAndPersistenceInBothModes() async throws {
        for editing in [false, true] {
            let model = try makeController().viewModel
            model.dismissOpenFolderImmediately()
            model.isEditMode = editing
            let original = model.library.layout
            let dialog = LauncherViewModel.Dialog.rename(.folder(source), source.name)
            model.dialog = dialog
            model.confirmRename("  ")
            XCTAssertEqual(model.dialog, dialog)
            model.dialog = nil
            model.confirmRename("取消的草稿")
            XCTAssertEqual(model.library.persistence.loadLayout(), original)
            XCTAssertFalse(model.canUndo)
            model.dialog = dialog
            model.confirmRename("  学习  ")
            XCTAssertNil(model.dialog)
            XCTAssertEqual(model.isEditMode, editing)
            XCTAssertEqual(model.library.persistence.loadLayout()?.folder(withID: source.id)?.name, "学习")
            XCTAssertEqual(model.undoStack, [original])
            model.undo()
            XCTAssertEqual(model.library.layout, original)
        }
    }

    @MainActor
    func testFolderMenuShowsDistinctColorPreviewsAndSelection() async throws {
        let model = try makeController().viewModel
        var folder = source
        folder.colorHex = "#14B8A6"
        let menu = ContextMenuBuilder.buildFolderMenu(folder: folder, viewModel: model, windowController: nil)
        let options = try XCTUnwrap(menu.items.compactMap(\.submenu).first).items
        XCTAssertEqual(options.count, ContextMenuBuilder.folderColorPresets.count)
        var colors = Set<Data>()
        for (item, preset) in zip(options, ContextMenuBuilder.folderColorPresets) {
            let image = try XCTUnwrap(item.image)
            XCTAssertEqual(item.state, folder.colorHex == preset.hex ? .on : .off)
            if preset.hex != nil {
                XCTAssertFalse(image.isTemplate)
                colors.insert(try XCTUnwrap(image.tiffRepresentation))
            }
        }
        XCTAssertEqual(colors.count, options.count - 1)
    }

    @MainActor
    func testFolderDragCommitsOnlyOnceAndCanUndoRedo() async throws {
        for mode in DisplayMode.allCases {
            let controller = try makeController(mode: mode)
            let model = controller.viewModel
            let original = model.library.layout
            let store = model.library.persistence
            _ = model.displayPages
            dragOutside(controller, appID: "A", folderID: source.id, at: blank)
            XCTAssertTrue(controller.isDraggingFromFolder)
            XCTAssertNil(model.openFolderID)
            XCTAssertEqual(model.displayPages[0].last, .app("A"))
            XCTAssertEqual(model.library.layout, original)
            XCTAssertEqual(store.loadLayout(), original)
            XCTAssertFalse(model.canUndo)

            // 旧视图的重复回调与重复松手不能覆盖起始布局或多压一次撤销栈。
            dragOutside(controller, appID: "B", folderID: source.id, at: blank)
            controller.handleMouseUp(at: blank, modifiers: [])
            controller.handleMouseUp(at: blank, modifiers: [])
            XCTAssertNil(model.dragSession)
            XCTAssertNil(model.dragPreviewLayout)
            XCTAssertEqual(model.undoStack, [original])
            XCTAssertEqual(model.library.layout.folder(withID: source.id)?.appIDs, ["B"])
            XCTAssertEqual(store.loadLayout()?.pages.first?.last, .app("A"))
            model.undo()
            XCTAssertEqual(store.loadLayout(), original)
            model.redo()
            XCTAssertEqual(model.displayPages[0].last, .app("A"))
        }
    }

    @MainActor
    func testCancelAndLateReleasePreserveOriginalLayout() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        let original = model.library.layout
        dragOutside(controller, appID: "A", folderID: source.id, at: blank)
        controller.cancelPointerInteraction()
        controller.handleMouseUp(at: blank, modifiers: [])
        XCTAssertNil(model.dragSession)
        XCTAssertNil(model.dragPreviewLayout)
        XCTAssertFalse(model.canUndo)
        XCTAssertEqual(model.displayPages, original.pages)
        XCTAssertEqual(model.library.persistence.loadLayout(), original)
    }

    @MainActor
    func testDragLastAppAndReopenAnotherFolder() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.openFolder(other.id, from: nil)
        dragOutside(controller, appID: "C", folderID: other.id, at: blank)
        controller.handleMouseUp(at: blank, modifiers: [])
        XCTAssertNil(model.library.layout.folder(withID: other.id))
        XCTAssertEqual(model.library.layout.pages[0].last, .app("C"))
        model.openFolder(source.id, from: nil)
        model.expandFolderIfCurrent(other.id)
        XCTAssertFalse(model.isFolderExpanded)
        model.expandFolderIfCurrent(source.id)
        XCTAssertTrue(model.isFolderExpanded)
        model.undo()
        XCTAssertEqual(model.library.layout.folder(withID: other.id)?.appIDs, ["C"])
    }

    @MainActor
    func testRedoWhileRestoredFolderIsOpenReleasesGrid() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.openFolder(other.id, from: nil)
        dragOutside(controller, appID: "C", folderID: other.id, at: blank)
        controller.handleMouseUp(at: blank, modifiers: [])
        model.undo()
        model.openFolder(other.id, from: nil)
        model.expandFolderIfCurrent(other.id)
        model.redo()
        XCTAssertNil(model.openFolderID)
        XCTAssertFalse(model.isFolderExpanded)
        XCTAssertEqual(model.displayPages[0].last, .app("C"))
    }

    @MainActor
    func testSortedFolderRefusesReorderWithoutStartingDrag() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        let original = model.library.layout
        model.preferences.sortMode = .name
        dragOutside(controller, appID: "A", folderID: source.id, at: blank)
        XCTAssertEqual(model.openFolderID, source.id)
        XCTAssertNil(model.dragSession)
        XCTAssertNil(model.dragPreviewLayout)
        XCTAssertFalse(model.canUndo)
        XCTAssertEqual(model.library.layout, original)
    }

    @MainActor
    func testStaleDragCannotOverwriteAnotherChange() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        dragOutside(controller, appID: "A", folderID: source.id, at: blank)
        let updated = LayoutEngine.renameFolder(model.library.layout, folderID: other.id, name: "新标题")
        model.library.commitLayout(updated)
        controller.handleMouseUp(at: blank, modifiers: [])
        XCTAssertNil(model.dragSession)
        XCTAssertNil(model.dragPreviewLayout)
        XCTAssertEqual(model.library.layout, updated)
        XCTAssertFalse(model.canUndo)
    }

    @MainActor
    func testFolderTitleIsBoundToItsOwner() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.editFolderTitle("新工具", for: source.id)
        dragOutside(controller, appID: "A", folderID: source.id, at: blank)
        controller.handleMouseUp(at: blank, modifiers: [])
        model.openFolder(other.id, from: nil)
        model.editFolderTitle("旧回调", for: source.id)
        model.commitFolderTitle(for: source.id)
        XCTAssertEqual(model.title(for: other), other.name)
        model.closeOpenFolder()
        XCTAssertEqual(model.library.layout.folder(withID: source.id)?.name, "新工具")
        XCTAssertEqual(model.library.layout.folder(withID: other.id)?.name, other.name)
        XCTAssertEqual(model.undoStack.count, 2)
    }

    @MainActor
    func testGridDragUpdatesPreviewAndCommitsCorrectSlot() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.dismissOpenFolderImmediately()
        let initial = model.library.layout
        let from = controller.currentMetrics.iconCenter(forIndex: 2)
        let to = controller.currentMetrics.iconCenter(forIndex: 0).applying(.init(translationX: 62, y: 0))
        controller.handleMouseDown(at: from, modifiers: [])
        controller.handleMouseDragged(at: to, modifiers: [])
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.displayPages[0].first, .app("D"))
        XCTAssertEqual(model.library.layout, initial)
        controller.handleMouseUp(at: to, modifiers: [])
        XCTAssertEqual(model.library.layout.pages[0].first, .app("D"))
        model.undo()
        XCTAssertEqual(model.library.layout, initial)
    }

    @MainActor
    func testQuickDropOnExistingFolderAfterCrossingSlotEdge() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.dismissOpenFolderImmediately()
        let original = model.library.layout
        let metrics = controller.currentMetrics
        let start = metrics.iconCenter(forIndex: 2)
        let target = metrics.iconCenter(forIndex: 1)
        controller.handleMouseDown(at: start, modifiers: [])
        for dx: CGFloat in [74, 59, 40, 20, 0] {
            controller.handleMouseDragged(at: CGPoint(x: target.x + dx, y: target.y), modifiers: [])
        }
        XCTAssertEqual(model.dragSession?.dropFolderTargetID, LayoutItem.folder(other).id)
        XCTAssertEqual(model.library.layout, original)
        controller.handleMouseUp(at: target, modifiers: [])
        XCTAssertEqual(model.library.layout.folder(withID: other.id)?.appIDs, ["C", "D"])
        XCTAssertEqual(model.library.persistence.loadLayout()?.folder(withID: other.id)?.appIDs, ["C", "D"])
        XCTAssertEqual(model.undoStack.count, 1)
        XCTAssertNil(model.dragSession)
        model.undo()
        XCTAssertEqual(model.library.layout, original)
        model.redo()
        XCTAssertEqual(model.displayPages[0].count, 2)
    }

    @MainActor
    func testFolderAcceptsDropOffCenterInBothDirections() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.dismissOpenFolderImmediately()
        let metrics = controller.currentMetrics
        model.library.commitLayout(Layout(pages: [[.app("D"), .folder(other), .app("E")]]))
        for index in [0, 2] {
            let start = metrics.iconCenter(forIndex: index)
            let center = metrics.iconCenter(forIndex: 1)
            let target = CGPoint(x: center.x + (index == 0 ? -39 : 39), y: center.y + 12)
            controller.handleMouseDown(at: start, modifiers: [])
            controller.handleMouseDragged(at: target, modifiers: [])
            controller.handleMouseUp(at: target, modifiers: [])
            XCTAssertEqual(model.library.layout.folder(withID: other.id)?.appIDs, ["C", index == 0 ? "D" : "E"])
            model.undo()
        }
    }

    @MainActor
    func testExternalDragFromOneFolderDirectlyIntoAnother() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        let original = model.library.layout
        dragOutside(controller, appID: "A", folderID: source.id, at: blank)
        let target = controller.currentMetrics.iconCenter(forIndex: 1)
        controller.handleMouseUp(at: target, modifiers: [])
        XCTAssertEqual(model.library.layout.folder(withID: source.id)?.appIDs, ["B"])
        XCTAssertEqual(model.library.layout.folder(withID: other.id)?.appIDs, ["C", "A"])
        XCTAssertEqual(model.undoStack, [original])
        model.undo()
        XCTAssertEqual(model.library.layout, original)
    }

    @MainActor
    func testLeavingFolderCancelsHighlightAndMultiSelectionCanBeDropped() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.dismissOpenFolderImmediately()
        model.library.commitLayout(Layout(pages: [[.folder(other), .app("D"), .app("E")]]))
        model.selectedItemIDs = ["app:D", "app:E"]
        let start = controller.currentMetrics.iconCenter(forIndex: 2)
        let target = controller.currentMetrics.iconCenter(forIndex: 0)
        controller.handleMouseDown(at: start, modifiers: [])
        controller.handleMouseDragged(at: target, modifiers: [])
        XCTAssertNotNil(model.dragSession?.dropFolderTargetID)
        controller.handleMouseDragged(at: blank, modifiers: [])
        XCTAssertNil(model.dragSession?.dropFolderTargetID)
        controller.handleMouseDragged(at: target, modifiers: [])
        controller.handleMouseUp(at: target, modifiers: [])
        XCTAssertEqual(model.library.layout.folder(withID: other.id)?.appIDs, ["C", "D", "E"])
        XCTAssertTrue(model.selectedItemIDs.isEmpty)
    }

    @MainActor
    func testScrollTargetsFollowVisibleFramesAndIgnoreGaps() async throws {
        for mode in [DisplayMode.fullScreenScroll, .window] {
            let controller = try makeController(mode: mode)
            let model = controller.viewModel
            model.dismissOpenFolderImmediately()
            let initial = model.library.layout
            let start = CGPoint(x: 600, y: 400)
            let center = CGPoint(x: 220, y: 250)
            let frame = CGRect(x: 180, y: 210, width: 80, height: 80)
            controller.scrollFolderFrames = [LayoutItem.folder(other).id: frame]
            controller.beginScrollableAppDrag(appID: "D", from: start, at: center)
            XCTAssertTrue(controller.needsPanelDragEvents)
            XCTAssertEqual(model.dragSession?.dropFolderTargetID, LayoutItem.folder(other).id)
            controller.scrollFolderFrames = [LayoutItem.folder(other).id: frame.offsetBy(dx: 0, dy: 160)]
            controller.handleMouseUp(at: center, modifiers: [])
            XCTAssertFalse(model.canUndo)
            XCTAssertNil(model.dragSession)
            controller.beginScrollableAppDrag(appID: "D", from: start, at: center)
            controller.handleMouseUp(at: CGPoint(x: 220, y: 410), modifiers: [])
            XCTAssertEqual(model.library.layout.folder(withID: other.id)?.appIDs, ["C", "D"])
            XCTAssertEqual(model.undoStack, [initial])
            model.undo()
            XCTAssertEqual(model.library.layout, initial)
        }
    }

    @MainActor
    func testDropBackOnSourceDoesNotChangeOrder() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        let initial = model.library.layout
        dragOutside(controller, appID: "A", folderID: source.id, at: blank)
        controller.handleMouseUp(at: controller.currentMetrics.iconCenter(forIndex: 0), modifiers: [])
        XCTAssertEqual(model.library.layout, initial)
        XCTAssertFalse(model.canUndo)
        XCTAssertNil(model.dragPreviewLayout)
    }

    @MainActor
    func testFastPassOverAppDoesNotCreateFolderButDwellDoes() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.dismissOpenFolderImmediately()
        model.library.commitLayout(Layout(pages: [[.app("A"), .app("B")]]))
        let start = controller.currentMetrics.iconCenter(forIndex: 1)
        let target = controller.currentMetrics.iconCenter(forIndex: 0)
        controller.handleMouseDown(at: start, modifiers: [])
        controller.handleMouseDragged(at: target, modifiers: [])
        controller.handleMouseUp(at: target, modifiers: [])
        XCTAssertFalse(model.canUndo)
        controller.handleMouseDown(at: start, modifiers: [])
        controller.handleMouseDragged(at: target, modifiers: [])
        try await Task.sleep(for: .milliseconds(500))
        controller.handleMouseUp(at: target, modifiers: [])
        XCTAssertEqual(model.displayPages[0].first?.folderValue?.appIDs, ["A", "B"])
        XCTAssertEqual(model.undoStack.count, 1)
    }

    @MainActor
    func testCancelledGapPreviewCannotMoveOrMergeLater() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.dismissOpenFolderImmediately()
        let initial = model.library.layout
        let target = controller.currentMetrics.iconCenter(forIndex: 0)
        controller.handleMouseDown(at: controller.currentMetrics.iconCenter(forIndex: 2), modifiers: [])
        controller.handleMouseDragged(at: target, modifiers: [])
        controller.handleMouseDragged(at: CGPoint(x: target.x + 60, y: target.y), modifiers: [])
        controller.cancelPointerInteraction()
        try await Task.sleep(for: .milliseconds(280))
        XCTAssertNil(model.dragPreviewLayout)
        XCTAssertNil(model.dragSession)
        XCTAssertEqual(model.library.layout, initial)
    }

    @MainActor
    func testCrossedTilesSlideBeforeReleaseAndReverseWithoutSaving() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.dismissOpenFolderImmediately()
        let initial = Layout(pages: [[.app("A"), .app("B"), .app("C"), .app("D")]])
        model.library.commitLayout(initial)
        let grid = controller.currentMetrics
        let start = grid.iconCenter(forIndex: 0)
        controller.handleMouseDown(at: start, modifiers: [])
        controller.handleMouseDragged(at: grid.iconCenter(forIndex: 3), modifiers: [])
        XCTAssertEqual(model.displayPages[0], [.app("B"), .app("C"), .app("A"), .app("D")])
        XCTAssertNil(model.dragSession?.dropFolderTargetID)
        let back = grid.iconCenter(forIndex: 0).applying(.init(translationX: -45, y: 0))
        controller.handleMouseDragged(at: back, modifiers: [])
        XCTAssertEqual(model.displayPages, initial.pages)
        controller.handleMouseUp(at: start, modifiers: [])
        XCTAssertFalse(model.canUndo)
        XCTAssertEqual(model.library.persistence.loadLayout()?.pages, initial.pages)
    }

    @MainActor
    func testSmallContinuousPointerMovementsDontPostponePreview() async throws {
        let controller = try makeController()
        let model = controller.viewModel
        model.dismissOpenFolderImmediately()
        let original = Layout(pages: [[.app("A"), .app("B"), .app("C")]])
        model.library.commitLayout(original)
        let grid = controller.currentMetrics
        let start = grid.iconCenter(forIndex: 0)
        controller.handleMouseDown(at: start, modifiers: [])
        let next = grid.iconCenter(forIndex: 1)
        for offset in 0..<10 {
            let point = CGPoint(x: next.x - 62 + CGFloat(offset), y: next.y)
            controller.handleMouseDragged(at: point, modifiers: [])
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertEqual(model.displayPages[0], [.app("B"), .app("A"), .app("C")])
        XCTAssertEqual(model.library.layout.pages, original.pages)
        controller.cancelPointerInteraction()
        XCTAssertEqual(model.displayPages, original.pages)
        XCTAssertFalse(model.canUndo)
    }

    @MainActor
    func testScrolledGridReorderPreservesSparsePagesHiddenItemsAndUndo() async throws {
        for mode in [DisplayMode.window, .fullScreenScroll] {
            let controller = try makeController(mode: mode)
            let model = controller.viewModel
            model.dismissOpenFolderImmediately()
            let layout = Layout(pages: [[.app("A"), .app("H"), .app("B")],
                                        [.app("C"), .app("D"), .app("E")]])
            let original = LayoutEngine.setHidden(layout, appIDs: ["H"], hidden: true, capacity: 35)
            model.library.commitLayout(original)
            let grid = ScrollGridMetrics(origin: CGPoint(x: 80, y: 58), columns: 3,
                                         cell: CGSize(width: 160, height: 130))
            controller.scrollGrid = grid
            let start = grid.center(of: 0)
            let end = grid.center(of: 4)
            controller.beginScrollableAppDrag(appID: "A", from: start, at: end)
            XCTAssertEqual(model.displayPages, [[.app("B"), .app("C")], [.app("D"), .app("E"), .app("A")]])
            XCTAssertEqual(model.dragPreviewLayout?.pages[0][1], .app("H"))
            XCTAssertEqual(model.library.layout, original)
            controller.handleMouseDragged(at: start, modifiers: [])
            XCTAssertEqual(model.dragPreviewLayout?.pages, original.pages)
            controller.handleMouseUp(at: end, modifiers: [])
            XCTAssertEqual(model.library.layout.pages[1].last, .app("A"))
            XCTAssertEqual(model.undoStack, [original])
            model.undo()
            XCTAssertEqual(model.library.layout, original)
        }
    }

    func testSlotTravelMovesHorizontallyAndWrapsOnlyAtRowEdges() {
        let step = CGSize(width: 160, height: 135)
        let left = SlotTravel(destination: 1, columns: 4, step: step, slot: 1.75)
        let right = SlotTravel(destination: 2, columns: 4, step: step, slot: 1.25)
        XCTAssertEqual(left.translation, CGSize(width: 120, height: 0))
        XCTAssertEqual(right.translation, CGSize(width: -120, height: 0))
        XCTAssertEqual(left.opacity, 1)
        var wrapped = SlotTravel(destination: 3, columns: 4, step: step, slot: 4)
        XCTAssertEqual(wrapped.translation, CGSize(width: -480, height: 135))
        wrapped.animatableData = 3.5
        XCTAssertEqual(wrapped.opacity, 0)
        wrapped.animatableData = 3.25
        XCTAssertEqual(wrapped.translation, CGSize(width: 40, height: 0))
        wrapped.animatableData = 3
        XCTAssertEqual(wrapped.translation, .zero)
        XCTAssertEqual(wrapped.opacity, 1)
    }

    @MainActor
    func testFolderBoundaryDoesNotFlickerAndReleaseUsesExactSlot() throws {
        let controller = try makeController()
        let model = controller.viewModel
        let metrics = panel(2)
        let start = metrics.center(of: 0, scrollOffset: 0)
        let boundary = start.x + metrics.step.width / 2
        func point(_ dx: CGFloat) -> CGPoint { CGPoint(x: boundary + dx, y: start.y) }
        controller.beginFolderDrag(appID: "A", folderID: source.id, from: start, at: point(2),
                                   metrics: metrics, visibleIDs: source.appIDs, scrollOffset: 0)
        XCTAssertNil(model.dragPreviewLayout)
        controller.handleMouseDragged(at: point(9), modifiers: [])
        controller.handleMouseDragged(at: point(-2), modifiers: [])
        XCTAssertEqual(model.dragSession?.folder?.targetIndex, 1)
        controller.handleMouseUp(at: point(-2), modifiers: [])
        XCTAssertEqual(model.displayedFolder(withID: source.id)?.appIDs, ["A", "B"])
        XCTAssertFalse(model.canUndo)
    }
}
