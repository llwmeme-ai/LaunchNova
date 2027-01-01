import AppKit
import SwiftUI
import LaunchNovaCore

/// 进入主网格后继续使用提起时的图标尺寸和抓取位置，避免在面板边缘跳动。
struct FolderDrag: Equatable {
    let id: UUID
    let appID: String
    let metrics: FolderPanelMetrics
    let grabOffset: CGSize
    let visibleIDs: Set<String>
    let sourceIndex: Int
    var targetIndex: Int
    var scrollOffset: CGFloat
    var inside = true
}

/// 拖拽会话状态（供 SwiftUI 渲染跟手图标、空白落点和目标文件夹高亮）
struct DragSessionState: Equatable {
    let itemIDs: [String]
    let leadItemID: String
    let startPoint: CGPoint
    var currentPoint: CGPoint
    var dropFolderTargetID: String?
    var folder: FolderDrag?
    var grabOffset: CGSize = .zero
    var previewCenter: CGPoint {
        let offset = folder?.grabOffset ?? grabOffset
        return CGPoint(x: currentPoint.x + offset.width, y: currentPoint.y + offset.height)
    }
    var folderTileOffset: CGSize? {
        guard let folder, folder.inside else { return nil }
        let slot = folder.metrics.center(of: folder.targetIndex, scrollOffset: folder.scrollOffset)
        return CGSize(width: previewCenter.x - slot.x, height: previewCenter.y - slot.y)
    }
    let sourcePage: Int
    let layoutRevision: Int
}

/// 框选会话状态（⌘ + 拖拽空白处）
struct MarqueeSelectionState: Equatable {
    let startPoint: CGPoint
    var currentPoint: CGPoint

    var rect: CGRect {
        CGRect(
            x: min(startPoint.x, currentPoint.x),
            y: min(startPoint.y, currentPoint.y),
            width: abs(currentPoint.x - startPoint.x),
            height: abs(currentPoint.y - startPoint.y)
        )
    }
}

/// 主网格 AppKit 指针交互状态机：统一处理点击、长按进编辑模式、⌘多选、框选、拖拽重排/跨页/建文件夹、触控板翻页与右键菜单
@MainActor
final class InteractionController {
    let viewModel: LauncherViewModel
    weak var windowController: LauncherWindowController?

    /// 当前容器尺寸与度量（每次布局变化时由根视图同步）
    var currentMetrics: GridMetrics = GridMetrics(containerSize: CGSize(width: 1440, height: 900), rows: 5, columns: 7)

    // 按下追踪状态
    static let clickTolerance: CGFloat = 8
    static let editHoldDuration = 0.5
    private var mouseDownPoint: CGPoint?
    private var mouseDownItem: LayoutItem?
    private var mouseDownModifiers: NSEvent.ModifierFlags = []
    private var didStartDrag: Bool { viewModel.dragSession != nil }
    var isDraggingFromFolder: Bool { viewModel.dragSession?.folder != nil }
    var needsPanelDragEvents: Bool {
        isDraggingFromFolder || (didStartDrag && viewModel.preferences.displayMode != .fullScreenPaged)
    }
    var scrollGrid: ScrollGridMetrics?
    var scrollFolderFrames: [String: CGRect] = [:]
    private var didStartMarquee = false

    // 悬停定时器：长按进编辑、悬停图标中心建文件夹、贴边自动翻页
    private var badgeHoverTask: Task<Void, Never>?
    private var badgeHoverID: String?
    private var longPressTask: Task<Void, Never>?
    private var reorderTask: Task<Void, Never>?
    private var pendingSlot: Int?
    private var folderHoverTask: Task<Void, Never>?
    private var folderHoverCandidateID: String?
    private var edgeFlipTask: Task<Void, Never>?
    private var edgeFlipDirection: Int = 0 // -1 左翻，+1 右翻

    // 滚轮 / 触控板翻页状态
    private var isTrackpadSwiping = false
    private var lastWheelFlipDate: Date = .distantPast
    private var lastScrollDeltaX: CGFloat = 0

    init(viewModel: LauncherViewModel) {
        self.viewModel = viewModel
    }

    // MARK: - 悬停

    /// 一次只跟踪一个真实可见的蓝点。图标内的小幅移动不重置计时。
    func trackBadgeHover(_ appID: String?, folderID: UUID? = nil, searching: Bool = false) {
        guard badgeHoverID != appID else { return }
        cancelBadgeHover()
        guard let appID, viewModel.openFolderID == folderID, viewModel.isSearching == searching,
              canReadBadge(appID) else { return }
        badgeHoverID = appID
        let page = viewModel.currentPage
        let query = viewModel.searchQuery
        let revision = viewModel.library.layoutRevision
        badgeHoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self, self.badgeHoverID == appID else { return }
            self.badgeHoverID = nil
            guard self.canReadBadge(appID), self.viewModel.currentPage == page,
                  self.viewModel.openFolderID == folderID, self.viewModel.searchQuery == query,
                  self.viewModel.library.layoutRevision == revision else { return }
            self.viewModel.library.clearNewBadges([appID])
        }
    }

    private func canReadBadge(_ id: String) -> Bool {
        viewModel.isPresented && !viewModel.isSnapshotMode && !viewModel.isInteractiveGestureActive
            && viewModel.pageDragOffset == 0 && !primaryButtonDown && !didStartDrag
            && !viewModel.isEditMode && viewModel.dialog == nil && viewModel.marqueeSelection == nil
            && viewModel.preferences.showLabels && viewModel.library.showsNewBadge(id)
    }

    func cancelBadgeHover(for id: String? = nil) {
        guard id == nil || id == badgeHoverID else { return }
        badgeHoverTask?.cancel()
        badgeHoverTask = nil
        badgeHoverID = nil
    }

    func handleMouseMoved(at point: CGPoint) {
        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }
        guard viewModel.dragSession == nil, viewModel.marqueeSelection == nil else { return }

        if let hit = currentMetrics.slot(at: point), hit.isOverTile {
            let pageItems = currentPageItems()
            if pageItems.indices.contains(hit.index) {
                viewModel.hoveredItemID = pageItems[hit.index].id
                trackBadgeHover(pageItems[hit.index].appIDValue)
                return
            }
        }
        cancelBadgeHover()
        if viewModel.hoveredItemID != nil {
            viewModel.hoveredItemID = nil
        }
    }

    func handleMouseExited() {
        cancelBadgeHover()
        if viewModel.dragSession == nil {
            viewModel.hoveredItemID = nil
        }
    }

    // SwiftUI 单元格自行命中，面板只跟踪按下的生命周期，不抢占滚动和拖动手势。
    private var primaryButtonDown = false
    private var suppressTileActivation = false

    func beginPrimaryPress(modifiers: NSEvent.ModifierFlags) {
        cancelBadgeHover()
        primaryButtonDown = true
        suppressTileActivation = !modifiers.isDisjoint(with: [.command, .control])
    }

    func endPrimaryPress() {
        primaryButtonDown = false
    }

    /// 滚动使指针下的应用发生变化。取消待定点击和长按，但不打断已经开始的拖动。
    func interruptPress() {
        cancelBadgeHover()
        if primaryButtonDown { suppressTileActivation = true }
        guard mouseDownPoint != nil, !didStartDrag, !didStartMarquee else { return }
        resetPointerInteraction()
    }

    func recognizeTileHold() {
        guard primaryButtonDown, !suppressTileActivation, !didStartDrag,
              viewModel.dialog == nil, !viewModel.isEditMode else { return }
        suppressTileActivation = true
        enterEditMode()
    }

    func activateTile(_ app: AppRecord) {
        guard !suppressTileActivation, !didStartDrag else { return }
        viewModel.launchApp(app)
    }

    private func enterEditMode() {
        withAnimation(DesignSystem.Motion.quick) {
            viewModel.isEditMode = true
        }
        viewModel.pressedItemID = nil
    }

    // MARK: - 鼠标按下

    func handleMouseDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        cancelPointerInteraction()
        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }

        mouseDownPoint = point
        mouseDownModifiers = modifiers

        let pageItems = currentPageItems()
        if let hit = currentMetrics.slot(at: point), hit.isOverTile, pageItems.indices.contains(hit.index) {
            let item = pageItems[hit.index]
            mouseDownItem = item
            viewModel.pressedItemID = item.id

            if modifiers.contains(.command) {
                // ⌘ + 点击：切换多选集合
                if viewModel.selectedItemIDs.contains(item.id) {
                    viewModel.selectedItemIDs.remove(item.id)
                } else {
                    viewModel.selectedItemIDs.insert(item.id)
                }
            } else {
                if !viewModel.selectedItemIDs.contains(item.id) {
                    viewModel.selectedItemIDs.removeAll()
                }
                // 原地长按 0.5 秒进入抖动编辑模式
                longPressTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(Self.editHoldDuration))
                    guard let self, !Task.isCancelled, !self.didStartDrag, self.mouseDownItem?.id == item.id else { return }
                    self.enterEditMode()
                }
            }
        } else {
            mouseDownItem = nil
            viewModel.pressedItemID = nil
            if !modifiers.contains(.command) {
                viewModel.selectedItemIDs.removeAll()
            }
        }
    }

    /// 滚动网格由 SwiftUI 提供按下的条目，不能按分页网格反推索引。
    func beginScrollableAppDrag(appID: String, from start: CGPoint, at point: CGPoint) {
        guard viewModel.preferences.displayMode != .fullScreenPaged, !didStartDrag,
              !viewModel.isSearching, viewModel.openFolderID == nil else { return }
        suppressTileActivation = true
        mouseDownPoint = start
        mouseDownItem = .app(appID)
        mouseDownModifiers = []
        handleMouseDragged(at: point, modifiers: [])
        if !didStartDrag { resetPointerInteraction() }
    }

    /// 滚动后按屏幕中的实际文件夹位置命中，排除被搜索栏或底部裁切的区域。
    private func updateScrollableTarget(at point: CGPoint, releasing: Bool = false) {
        let inViewport = point.y >= currentMetrics.gridRect.minY && point.y < currentMetrics.gridRect.maxY
        let target = inViewport ? scrollFolderFrames.first { $0.value.contains(point) }?.key : nil
        if target != viewModel.dragSession?.dropFolderTargetID {
            viewModel.dragSession?.dropFolderTargetID = target
        }
        guard inViewport, target == nil, let grid = scrollGrid, let drag = viewModel.dragSession else {
            cancelReorder()
            return
        }
        let items = viewModel.displayPages.flatMap { $0 }
        guard let slot = grid.index(at: point, count: items.count) else {
            cancelReorder()
            return
        }
        reorder(drag, items: items, slot: slot, point: point, center: grid.center(of: slot),
                columns: grid.columns, releasing: releasing)
    }

    // MARK: - 鼠标拖拽

    func handleMouseDragged(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if updateFolderDrag(at: point) { return }
        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }
        guard let start = mouseDownPoint else { return }

        let distance = hypot(point.x - start.x, point.y - start.y)

        // 1. 空白处 ⌘ + 拖拽 -> 框选
        if mouseDownItem == nil {
            if mouseDownModifiers.contains(.command) || modifiers.contains(.command) {
                if !didStartMarquee && distance > 4 {
                    didStartMarquee = true
                    viewModel.marqueeSelection = MarqueeSelectionState(startPoint: start, currentPoint: point)
                }
                if didStartMarquee {
                    viewModel.marqueeSelection?.currentPoint = point
                    updateMarqueeSelection()
                }
            }
            return
        }

        // 分页应用长按与点击共用容差。滚动网格已由 SwiftUI 判定起拖，不能再拦截首个拖动事件。
        let isAppLongPress = longPressTask != nil && mouseDownItem?.appIDValue != nil
        let dragThreshold: CGFloat = isAppLongPress ? Self.clickTolerance : 4
        if !didStartDrag && distance > dragThreshold {
            longPressTask?.cancel()
            longPressTask = nil

            // 非自定义排序禁止拖拽重排
            if viewModel.preferences.sortMode != .custom {
                viewModel.showToast(L("launcher.drag_only_custom"))
                mouseDownItem = nil
                viewModel.pressedItemID = nil
                return
            }

            guard let leadItem = mouseDownItem else { return }
            viewModel.pressedItemID = nil

            // 若当前拖动条目在多选集合内，则按页面顺序打包整体拖动
            let draggingIDs: [String]
            if viewModel.preferences.displayMode == .fullScreenPaged,
               viewModel.selectedItemIDs.contains(leadItem.id), viewModel.selectedItemIDs.count > 1 {
                let ordered = currentPageItems().map(\.id).filter { viewModel.selectedItemIDs.contains($0) }
                draggingIDs = ordered.isEmpty ? [leadItem.id] : ordered
            } else {
                draggingIDs = [leadItem.id]
            }

            let center: CGPoint
            if viewModel.preferences.displayMode == .fullScreenPaged,
               let index = currentPageItems().firstIndex(where: { $0.id == leadItem.id }) {
                center = currentMetrics.center(forIndex: index)
            } else if let grid = scrollGrid,
                      let index = viewModel.displayPages.flatMap({ $0 }).firstIndex(where: { $0.id == leadItem.id }) {
                center = grid.center(of: index)
            } else {
                center = start
            }
            viewModel.hoveredItemID = nil
            viewModel.dragSession = DragSessionState(
                itemIDs: draggingIDs,
                leadItemID: leadItem.id,
                startPoint: start,
                currentPoint: point,
                dropFolderTargetID: nil,
                folder: nil,
                grabOffset: CGSize(width: center.x - start.x, height: center.y - start.y),
                sourcePage: viewModel.currentPage,
                layoutRevision: viewModel.library.layoutRevision
            )
        }

        guard didStartDrag, var session = viewModel.dragSession else { return }
        session.currentPoint = point
        viewModel.dragSession = session

        if viewModel.preferences.displayMode == .fullScreenPaged {
            handleEdgeFlipCheck(at: point)
            handleDragHoverAndLiveReorder(at: point, session: session)
        } else {
            updateScrollableTarget(at: point)
        }
    }

    // MARK: - 鼠标松手

    func handleMouseUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        defer { resetPointerInteraction() }

        // 松手前再命中一次，快速跨格或恰好越过面板时，落点以松手事件为准。
        if updateFolderDrag(at: point, releasing: true) {
            if let preview = viewModel.dragPreviewLayout, viewModel.dragSession?.folder?.inside == true {
                viewModel.applyLayoutChange(preview)
            }
            return
        }

        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }

        // 1. 结束框选
        if didStartMarquee { return }

        // 2. 结束拖拽
        if let drag = viewModel.dragSession {
            // 松手位置可能与最后一次拖动事件不同，提交前按实际落点重算。
            guard drag.layoutRevision == viewModel.library.layoutRevision,
                  viewModel.preferences.sortMode == .custom else { return }
            if viewModel.preferences.displayMode == .fullScreenPaged {
                handleDragHoverAndLiveReorder(at: point, session: drag, releasing: true)
            } else {
                updateScrollableTarget(at: point, releasing: true)
            }
            guard let session = viewModel.dragSession else { return }
            let original = viewModel.library.layout
            var final = viewModel.dragPreviewLayout ?? original
            if let targetID = session.dropFolderTargetID {
                // 拖回原文件夹相当于取消；丢弃经过其他格子时的临时重排。
                final = original
                if let source = session.folder {
                    guard targetID != "folder:\(source.id.uuidString)" else { return }
                    // 临时放在末页之后，合并时移除，避免挤走原有满页中的其他条目。
                    final = LayoutEngine.removeFromFolder(
                        original, appID: source.appID, folderID: source.id,
                        toPage: original.pages.count, index: 0, capacity: viewModel.preferences.pageCapacity
                    )
                }
                final = LayoutEngine.makeFolder(
                    final,
                    dragged: session.itemIDs,
                    onto: targetID,
                    name: L("launcher.untitled_folder"),
                    capacity: viewModel.preferences.pageCapacity
                )
                viewModel.selectedItemIDs.removeAll()
            }
            viewModel.dragPreviewLayout = nil
            if final.pages != original.pages {
                viewModel.applyLayoutChange(final)
            }
            return
        }

        // 3. 普通点击，允许按住期间有轻微移动。
        guard let start = mouseDownPoint, hypot(point.x - start.x, point.y - start.y) <= Self.clickTolerance else { return }

        if let item = mouseDownItem {
            if modifiers.contains(.command) {
                return // ⌘ 点击已在 mouseDown 处理选中切换
            }
            let originCenter: CGPoint = {
                if let hit = currentMetrics.slot(at: start) {
                    return currentMetrics.iconCenter(forIndex: hit.index)
                }
                return start
            }()
            if viewModel.isEditMode {
                // 编辑模式下点击文件夹可进入查看，点击应用无误触启动
                if case .folder(let f) = item {
                    viewModel.openFolder(f.id, from: originCenter)
                }
                return
            }

            switch item {
            case .app(let appID):
                if let app = viewModel.library.appsByID[appID] {
                    viewModel.launchApp(app)
                }
            case .folder(let folder):
                viewModel.openFolder(folder.id, from: originCenter)
            }
        } else {
            // 点击空白处
            if viewModel.isEditMode {
                withAnimation(DesignSystem.Motion.quick) {
                    viewModel.isEditMode = false
                }
            } else if viewModel.preferences.clickEmptyToClose && !modifiers.contains(.command) {
                viewModel.onRequestDismiss?()
            }
        }
    }

    // MARK: - 文件夹内排序与拖出

    func beginFolderDrag(appID: String, folderID: UUID, from start: CGPoint, at point: CGPoint,
                         metrics: FolderPanelMetrics, visibleIDs: [String], scrollOffset: CGFloat) {
        guard !didStartDrag, viewModel.openFolderID == folderID, !viewModel.isSearching,
              let index = visibleIDs.firstIndex(of: appID),
              viewModel.library.layout.folder(withID: folderID)?.appIDs.contains(appID) == true else { return }
        suppressTileActivation = true
        guard viewModel.preferences.sortMode == .custom else {
            viewModel.showToast(L("launcher.drag_only_custom"))
            return
        }
        viewModel.commitFolderTitle(for: folderID)
        cancelAllTimers()
        let center = metrics.center(of: index, scrollOffset: scrollOffset)
        let origin = FolderDrag(
            id: folderID, appID: appID, metrics: metrics,
            grabOffset: CGSize(width: center.x - start.x, height: center.y - start.y),
            visibleIDs: Set(visibleIDs), sourceIndex: index, targetIndex: index, scrollOffset: scrollOffset
        )
        mouseDownPoint = start
        mouseDownItem = .app(appID)
        mouseDownModifiers = []
        let itemID = LayoutItem.app(appID).id
        viewModel.dragSession = DragSessionState(
            itemIDs: [itemID], leadItemID: itemID, startPoint: start, currentPoint: point,
            dropFolderTargetID: nil, folder: origin, sourcePage: viewModel.currentPage,
            layoutRevision: viewModel.library.layoutRevision
        )
        handleMouseDragged(at: point, modifiers: [])
    }

    func folderDidScroll(_ folderID: UUID, to offset: CGFloat) {
        guard let session = viewModel.dragSession, let folder = session.folder, folder.inside,
              folder.id == folderID, folder.scrollOffset != offset else { return }
        _ = updateFolderDrag(at: session.currentPoint, scrollOffset: offset)
    }

    /// 文件夹内只预览，每次从原顺序计算，避免反复经过相同格位时累积偏移。
    /// 返回 false 表示本次事件应由主网格继续处理。
    private func updateFolderDrag(at point: CGPoint, scrollOffset: CGFloat? = nil, releasing: Bool = false) -> Bool {
        guard var session = viewModel.dragSession, var folder = session.folder, folder.inside else { return false }
        guard session.layoutRevision == viewModel.library.layoutRevision,
              viewModel.preferences.sortMode == .custom, viewModel.openFolderID == folder.id else {
            cancelPointerInteraction()
            return true
        }
        session.currentPoint = point
        let original = viewModel.library.layout
        if !folder.metrics.panelRect.insetBy(dx: -10, dy: -10).contains(point) {
            folder.inside = false
            session.folder = folder
            viewModel.dragSession = session
            viewModel.dragPreviewLayout = LayoutEngine.removeFromFolder(
                original, appID: folder.appID, folderID: folder.id, toPage: viewModel.currentPage,
                index: currentPageItems().count, capacity: viewModel.preferences.pageCapacity, isVisibleIndex: true
            )
            viewModel.dismissOpenFolderImmediately()
            return false
        }
        if let scrollOffset { folder.scrollOffset = scrollOffset }
        // 指针在分界线附近轻微晃动时保留当前空位，松手仍以实际落点为准。
        let center = folder.metrics.center(of: folder.targetIndex, scrollOffset: folder.scrollOffset)
        let step = folder.metrics.step
        let nearSlot = abs(point.x - center.x) <= step.width / 2 + 5
            && abs(point.y - center.y) <= step.height / 2 + 5
        let index = nearSlot && !releasing ? folder.targetIndex
            : folder.metrics.index(at: point, scrollOffset: folder.scrollOffset)
        let changed = index != folder.targetIndex
        folder.targetIndex = index
        session.folder = folder
        viewModel.dragSession = session
        if changed {
            viewModel.dragPreviewLayout = index == folder.sourceIndex ? nil : LayoutEngine.reorderInsideFolder(
                original, folderID: folder.id, appID: folder.appID, toIndex: index, visibleIDs: folder.visibleIDs
            )
        }
        return true
    }

    /// Esc、窗口失焦或异常中断时放弃拖拽预览，不污染磁盘布局和撤销历史。
    func cancelPointerInteraction() {
        cancelBadgeHover()
        endPrimaryPress()
        let sourcePage = viewModel.dragSession?.sourcePage
        resetPointerInteraction()
        if let sourcePage { viewModel.goToPage(sourcePage) }
    }

    private func resetPointerInteraction() {
        cancelAllTimers()
        mouseDownPoint = nil
        mouseDownItem = nil
        viewModel.pressedItemID = nil
        didStartMarquee = false
        viewModel.marqueeSelection = nil
        viewModel.dragSession = nil
        if viewModel.dragPreviewLayout != nil {
            viewModel.dragPreviewLayout = nil
            viewModel.clampCurrentPage()
        }
    }

    // MARK: - 右键菜单

    func handleRightMouseDown(event: NSEvent, in view: NSView, at point: CGPoint) {
        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }
        cancelAllTimers()

        let pageItems = currentPageItems()
        var targetItem: LayoutItem? = nil
        if let hit = currentMetrics.slot(at: point), hit.isOverTile, pageItems.indices.contains(hit.index) {
            targetItem = pageItems[hit.index]
        }

        let menu: NSMenu
        if let item = targetItem {
            if viewModel.selectedItemIDs.count > 1 && viewModel.selectedItemIDs.contains(item.id) {
                let ordered = pageItems.map(\.id).filter { viewModel.selectedItemIDs.contains($0) }
                menu = ContextMenuBuilder.buildMultiSelectionMenu(
                    itemIDs: ordered,
                    viewModel: viewModel,
                    windowController: windowController
                )
            } else {
                menu = ContextMenuBuilder.buildItemMenu(
                    item: item,
                    viewModel: viewModel,
                    windowController: windowController
                )
            }
        } else {
            menu = ContextMenuBuilder.buildEmptyAreaMenu(
                viewModel: viewModel,
                windowController: windowController
            )
        }

        presentContextMenu(menu, event: event, in: view)
    }

    func presentContextMenu(_ menu: NSMenu, event: NSEvent, in view: NSView) {
        windowController?.beginModalPresentation()
        defer { windowController?.endModalPresentation() }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    // MARK: - 滚轮与触控板翻页

    func handleScrollWheel(_ event: NSEvent) {
        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }
        guard viewModel.preferences.displayMode == .fullScreenPaged else { return }

        let width = max(1, currentMetrics.containerSize.width)

        // 触控板手势（带 phase）
        if event.phase != [] || event.momentumPhase != [] {
            if event.phase == .began {
                isTrackpadSwiping = true
                lastScrollDeltaX = 0
            }
            if isTrackpadSwiping && event.phase == .changed {
                let dx = event.scrollingDeltaX
                lastScrollDeltaX = dx
                var nextOffset = viewModel.pageDragOffset + dx * 1.15
                // 首尾页加阻尼橡皮筋
                if (viewModel.currentPage == 0 && nextOffset > 0)
                    || (viewModel.currentPage >= viewModel.pageCount - 1 && nextOffset < 0) {
                    nextOffset *= 0.35
                }
                viewModel.pageDragOffset = nextOffset
            }
            if event.phase == .ended || event.phase == .cancelled {
                isTrackpadSwiping = false
                let threshold = width * 0.22
                let offset = viewModel.pageDragOffset
                withAnimation(DesignSystem.Motion.standard) {
                    if (offset < -threshold || lastScrollDeltaX < -18) && viewModel.currentPage < viewModel.pageCount - 1 {
                        viewModel.currentPage += 1
                    } else if (offset > threshold || lastScrollDeltaX > 18) && viewModel.currentPage > 0 {
                        viewModel.currentPage -= 1
                    }
                    viewModel.pageDragOffset = 0
                }
            }
            return
        }

        // 传统鼠标滚轮（0.35 秒防抖）
        let now = Date()
        guard now.timeIntervalSince(lastWheelFlipDate) >= 0.35 else { return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            ? event.scrollingDeltaX
            : event.scrollingDeltaY
        guard abs(delta) > 1.5 else { return }

        lastWheelFlipDate = now
        withAnimation(DesignSystem.Motion.standard) {
            if delta < 0 {
                viewModel.nextPage()
            } else {
                viewModel.previousPage()
            }
        }
    }

    // MARK: - 内部拖拽辅助

    private func currentPageItems() -> [LayoutItem] {
        let pages = viewModel.displayPages
        guard pages.indices.contains(viewModel.currentPage) else { return [] }
        return pages[viewModel.currentPage]
    }

    private func updateMarqueeSelection() {
        guard let marquee = viewModel.marqueeSelection else { return }
        let selectionRect = marquee.rect
        let items = currentPageItems()
        var matched = Set<String>()
        let halfW = currentMetrics.effectiveIconSize * 0.55
        let halfH = currentMetrics.effectiveIconSize * 0.65

        for (idx, item) in items.enumerated() {
            let center = currentMetrics.center(forIndex: idx)
            let tileRect = CGRect(x: center.x - halfW, y: center.y - halfH, width: halfW * 2, height: halfH * 2)
            if selectionRect.intersects(tileRect) {
                matched.insert(item.id)
            }
        }
        viewModel.selectedItemIDs = matched
    }

    private func handleEdgeFlipCheck(at point: CGPoint) {
        let width = currentMetrics.containerSize.width
        let edgeMargin: CGFloat = 44

        let desiredDir: Int
        if point.x < edgeMargin && viewModel.currentPage > 0 {
            desiredDir = -1
        } else if point.x > width - edgeMargin && viewModel.currentPage < viewModel.pageCount {
            // 允许向右翻到新开一页（最多比当前最大页多 1 页）
            desiredDir = 1
        } else {
            desiredDir = 0
        }

        guard desiredDir != edgeFlipDirection else { return }
        edgeFlipTask?.cancel()
        edgeFlipDirection = desiredDir

        guard desiredDir != 0 else { return }
        edgeFlipTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled, self.didStartDrag else { return }
            self.cancelReorder()
            self.clearFolderHover()
            withAnimation(DesignSystem.Motion.standard) {
                if desiredDir < 0 {
                    self.viewModel.previousPage()
                } else {
                    if self.viewModel.currentPage + 1 < self.viewModel.pageCount {
                        self.viewModel.nextPage()
                    } else if let session = self.viewModel.dragSession {
                        // 拖到最后一页右侧：自动新建一页并把被拖项移过去
                        let nextPage = self.viewModel.pageCount
                        let moved = LayoutEngine.move(
                            self.viewModel.dragPreviewLayout ?? self.viewModel.library.layout,
                            ids: session.itemIDs,
                            toPage: nextPage,
                            index: 0,
                            capacity: self.viewModel.preferences.pageCapacity,
                            isVisibleIndex: true
                        )
                        self.viewModel.dragPreviewLayout = moved
                        self.viewModel.goToPage(nextPage)
                    }
                }
            }
            self.edgeFlipDirection = 0
        }
    }

    private func handleDragHoverAndLiveReorder(at point: CGPoint, session: DragSessionState, releasing: Bool = false) {
        let pageItems = currentPageItems()

        if let hit = currentMetrics.slot(at: point), pageItems.indices.contains(hit.index) {
            let target = pageItems[hit.index]
            if !session.itemIDs.contains(target.id) {
                // 已有文件夹可直接接收应用，不要求在中心停留。文件夹之间的合并仍需悬停。
                if case .folder = target, session.itemIDs.allSatisfy({ $0.hasPrefix("app:") }),
                   currentMetrics.isOverFolderIcon(at: point, index: hit.index) {
                    cancelReorder()
                    clearFolderHover()
                    if session.dropFolderTargetID != target.id {
                        viewModel.dragSession?.dropFolderTargetID = target.id
                    }
                    return
                }

                if hit.isOverIconCenter {
                    cancelReorder()
                    // 快速跨过多个图标时，让经过的条目先挪开，中心的应用仍留在原位等候合并。
                    if let source = pageItems.firstIndex(where: { $0.id == session.leadItemID }),
                       session.itemIDs.count == 1, abs(source - hit.index) > 1 {
                        previewMove(session, to: hit.index + (source < hit.index ? -1 : 1))
                    }
                    if folderHoverCandidateID != target.id {
                        clearFolderHover()
                        viewModel.dragSession?.dropFolderTargetID = nil
                        folderHoverCandidateID = target.id
                        let page = viewModel.currentPage
                        folderHoverTask = Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .milliseconds(350))
                            guard let self, !Task.isCancelled, self.didStartDrag,
                                  self.viewModel.currentPage == page, self.folderHoverCandidateID == target.id else { return }
                            withAnimation(DesignSystem.Motion.quick) {
                                self.viewModel.dragSession?.dropFolderTargetID = target.id
                            }
                        }
                    }
                    return
                }
            }
        }

        clearFolderHover()
        if session.dropFolderTargetID != nil { viewModel.dragSession?.dropFolderTargetID = nil }

        let targetSlot = currentMetrics.nearestSlotIndex(at: point, maxCount: pageItems.count)
        reorder(session, items: pageItems, slot: targetSlot, point: point,
                center: currentMetrics.iconCenter(forIndex: targetSlot), columns: currentMetrics.columns,
                releasing: releasing)
    }

    /// 越过图标中心就让位。接近图标的前半格留出短暂窗口，方便直接拖进文件夹。
    /// 按格位计时，同一空隙内的连续鼠标事件不重置等待时间。
    private func reorder(_ session: DragSessionState, items: [LayoutItem], slot: Int,
                         point: CGPoint, center: CGPoint, columns: Int, releasing: Bool) {
        let source = items.firstIndex { $0.id == session.leadItemID }
        guard source != slot else {
            cancelReorder()
            return
        }
        let folder = items.indices.contains(slot) && items[slot].folderValue != nil
        let passed = source.map { from in
            if from / columns != slot / columns {
                return from < slot ? point.y >= center.y : point.y <= center.y
            }
            return from < slot ? point.x >= center.x : point.x <= center.x
        } ?? false
        if releasing || !items.indices.contains(slot) || passed {
            cancelReorder()
            previewMove(session, to: slot)
            return
        }
        guard pendingSlot != slot else { return }
        cancelReorder()
        let page = viewModel.currentPage
        pendingSlot = slot
        reorderTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(folder ? 150 : 75))
            guard let self, !Task.isCancelled else { return }
            self.pendingSlot = nil
            guard let current = self.viewModel.dragSession, self.viewModel.currentPage == page,
                  current.dropFolderTargetID == nil, self.viewModel.preferences.sortMode == .custom,
                  self.viewModel.library.layoutRevision == current.layoutRevision else { return }
            self.previewMove(current, to: slot)
        }
    }

    private func cancelReorder() {
        reorderTask?.cancel()
        reorderTask = nil
        pendingSlot = nil
    }

    private func clearFolderHover() {
        folderHoverTask?.cancel()
        folderHoverTask = nil
        folderHoverCandidateID = nil
    }

    private func previewMove(_ session: DragSessionState, to targetSlot: Int) {
        let currentLayout = viewModel.dragPreviewLayout ?? viewModel.library.layout
        let previewLayout: LaunchNovaCore.Layout
        if viewModel.preferences.displayMode == .fullScreenPaged {
            previewLayout = LayoutEngine.move(
                currentLayout, ids: session.itemIDs, toPage: viewModel.currentPage,
                index: targetSlot, capacity: viewModel.preferences.pageCapacity, isVisibleIndex: true
            )
        } else {
            previewLayout = LayoutEngine.moveInContinuousGrid(currentLayout, id: session.leadItemID, toIndex: targetSlot)
        }
        if previewLayout.pages != currentLayout.pages {
            // 动效局限在发生位移的单元格，浮层、滚动视口和命中矩形均保持跟手。
            viewModel.dragPreviewLayout = previewLayout
            viewModel.clampCurrentPage()
        }
    }

    private func cancelAllTimers() {
        longPressTask?.cancel()
        longPressTask = nil
        clearFolderHover()
        cancelReorder()
        edgeFlipTask?.cancel()
        edgeFlipTask = nil
        edgeFlipDirection = 0
    }
}
