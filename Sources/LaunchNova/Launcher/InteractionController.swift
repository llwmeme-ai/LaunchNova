import AppKit
import SwiftUI
import LaunchNovaCore

/// 拖拽会话状态（供 SwiftUI 渲染跟手图标、原位虚影和目标文件夹高亮）
struct DragSessionState: Equatable {
    let itemIDs: [String]
    let leadItemID: String
    let startPoint: CGPoint
    var currentPoint: CGPoint
    var dropFolderTargetID: String?
    /// 若是从打开的文件夹内部拖出，记录源文件夹 ID
    var sourceFolderID: UUID?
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
    private var mouseDownPoint: CGPoint?
    private var mouseDownItem: LayoutItem?
    private var mouseDownModifiers: NSEvent.ModifierFlags = []
    private var dragOriginalLayout: LaunchNovaCore.Layout?
    private var didStartDrag = false
    private var didStartMarquee = false

    // 悬停定时器：长按进编辑、悬停图标中心建文件夹、贴边自动翻页
    private var longPressTask: Task<Void, Never>?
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

    func handleMouseMoved(at point: CGPoint) {
        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }
        guard viewModel.dragSession == nil, viewModel.marqueeSelection == nil else { return }

        if let hit = currentMetrics.slot(at: point), hit.isOverTile {
            let pageItems = currentPageItems()
            if pageItems.indices.contains(hit.index) {
                viewModel.hoveredItemID = pageItems[hit.index].id
                return
            }
        }
        if viewModel.hoveredItemID != nil {
            viewModel.hoveredItemID = nil
        }
    }

    func handleMouseExited() {
        if viewModel.dragSession == nil {
            viewModel.hoveredItemID = nil
        }
    }

    // MARK: - 鼠标按下

    func handleMouseDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }

        cancelAllTimers()
        mouseDownPoint = point
        mouseDownModifiers = modifiers
        didStartDrag = false
        didStartMarquee = false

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
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, !Task.isCancelled, !self.didStartDrag, self.mouseDownItem?.id == item.id else { return }
                    withAnimation(DesignSystem.Motion.quick) {
                        self.viewModel.isEditMode = true
                    }
                    self.viewModel.pressedItemID = nil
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

    // MARK: - 鼠标拖拽

    func handleMouseDragged(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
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

        // 2. 拖拽条目
        if !didStartDrag && distance > 4 {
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
            didStartDrag = true
            viewModel.pressedItemID = nil
            dragOriginalLayout = viewModel.library.layout

            // 若当前拖动条目在多选集合内，则按页面顺序打包整体拖动
            let draggingIDs: [String]
            if viewModel.selectedItemIDs.contains(leadItem.id), viewModel.selectedItemIDs.count > 1 {
                let ordered = currentPageItems().map(\.id).filter { viewModel.selectedItemIDs.contains($0) }
                draggingIDs = ordered.isEmpty ? [leadItem.id] : ordered
            } else {
                draggingIDs = [leadItem.id]
            }

            viewModel.dragSession = DragSessionState(
                itemIDs: draggingIDs,
                leadItemID: leadItem.id,
                startPoint: start,
                currentPoint: point,
                dropFolderTargetID: nil,
                sourceFolderID: nil
            )
        }

        guard didStartDrag, var session = viewModel.dragSession else { return }
        session.currentPoint = point
        viewModel.dragSession = session

        handleEdgeFlipCheck(at: point)
        handleDragHoverAndLiveReorder(at: point, session: session)
    }

    // MARK: - 鼠标松手

    func handleMouseUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        defer {
            cancelAllTimers()
            mouseDownPoint = nil
            mouseDownItem = nil
            viewModel.pressedItemID = nil
            didStartDrag = false
            didStartMarquee = false
        }

        guard !viewModel.isSearching, viewModel.openFolderID == nil else { return }

        // 1. 结束框选
        if didStartMarquee {
            viewModel.marqueeSelection = nil
            return
        }

        // 2. 结束拖拽
        if didStartDrag, let session = viewModel.dragSession {
            let original = dragOriginalLayout ?? viewModel.library.layout
            dragOriginalLayout = nil

            if let targetID = session.dropFolderTargetID {
                let merged = LayoutEngine.makeFolder(
                    viewModel.library.layout,
                    dragged: session.itemIDs,
                    onto: targetID,
                    name: L("launcher.untitled_folder"),
                    capacity: viewModel.preferences.pageCapacity
                )
                viewModel.commitPrecomputedLayout(original: original, final: merged)
                viewModel.selectedItemIDs.removeAll()
            } else {
                // 已经在拖拽过程中实时重排，只需统一压入一次撤销栈并落盘
                let finalLayout = viewModel.library.layout
                viewModel.commitPrecomputedLayout(original: original, final: finalLayout)
            }
            viewModel.dragSession = nil
            return
        }

        // 3. 普通点击（未拖拽，放宽至 8pt 容差避免触控板轻点轻微滑动导致不关闭）
        guard let start = mouseDownPoint, hypot(point.x - start.x, point.y - start.y) <= 8 else { return }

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

    // MARK: - 从打开的文件夹中拖出到主网格

    /// 当用户从展开的文件夹中把某个应用拖出文件夹面板边界时调用，关闭文件夹并无缝衔接主网格拖拽
    func beginExternalDragFromFolder(appID: String, folderID: UUID, at point: CGPoint) {
        guard viewModel.preferences.sortMode == .custom else {
            viewModel.showToast(L("launcher.drag_only_custom"))
            return
        }
        let original = viewModel.library.layout
        let removed = LayoutEngine.removeFromFolder(
            original,
            appID: appID,
            folderID: folderID,
            toPage: viewModel.currentPage,
            index: currentPageItems().count,
            capacity: viewModel.preferences.pageCapacity,
            isVisibleIndex: true
        )
        viewModel.library.commitLayout(removed, saveToDisk: false)
        viewModel.dismissOpenFolderImmediately()

        dragOriginalLayout = original
        didStartDrag = true
        mouseDownPoint = point
        mouseDownItem = .app(appID)
        viewModel.dragSession = DragSessionState(
            itemIDs: ["app:\(appID)"],
            leadItemID: "app:\(appID)",
            startPoint: point,
            currentPoint: point,
            dropFolderTargetID: nil,
            sourceFolderID: folderID
        )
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

        windowController?.beginModalPresentation()
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        windowController?.endModalPresentation()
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
                            self.viewModel.library.layout,
                            ids: session.itemIDs,
                            toPage: nextPage,
                            index: 0,
                            capacity: self.viewModel.preferences.pageCapacity,
                            isVisibleIndex: true
                        )
                        self.viewModel.library.commitLayout(moved, saveToDisk: false)
                        self.viewModel.goToPage(nextPage)
                    }
                }
            }
            self.edgeFlipDirection = 0
        }
    }

    private func handleDragHoverAndLiveReorder(at point: CGPoint, session: DragSessionState) {
        let pageItems = currentPageItems()
        let draggedSet = Set(session.itemIDs)

        // 检查是否停留在其他图标中心（准备建文件夹或合并进文件夹）
        if let hit = currentMetrics.slot(at: point),
           hit.isOverIconCenter,
           pageItems.indices.contains(hit.index) {
            let targetItem = pageItems[hit.index]
            if !draggedSet.contains(targetItem.id) {
                if folderHoverCandidateID != targetItem.id {
                    folderHoverTask?.cancel()
                    folderHoverCandidateID = targetItem.id
                    folderHoverTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(350))
                        guard let self, !Task.isCancelled, self.didStartDrag else { return }
                        withAnimation(DesignSystem.Motion.quick) {
                            self.viewModel.dragSession?.dropFolderTargetID = targetItem.id
                        }
                    }
                }
                return
            }
        }

        // 离开图标中心：取消建文件夹高亮，执行实时重排预览
        folderHoverTask?.cancel()
        folderHoverCandidateID = nil
        if viewModel.dragSession?.dropFolderTargetID != nil {
            viewModel.dragSession?.dropFolderTargetID = nil
        }

        let targetSlot = currentMetrics.nearestSlotIndex(at: point, maxCount: pageItems.count)
        let currentVisibleLeadIndex = pageItems.firstIndex(where: { $0.id == session.leadItemID })
        if currentVisibleLeadIndex == targetSlot {
            return
        }

        let previewLayout = LayoutEngine.move(
            viewModel.library.layout,
            ids: session.itemIDs,
            toPage: viewModel.currentPage,
            index: targetSlot,
            capacity: viewModel.preferences.pageCapacity,
            isVisibleIndex: true
        )
        if previewLayout.pages != viewModel.library.layout.pages {
            withAnimation(DesignSystem.Motion.standard) {
                viewModel.library.commitLayout(previewLayout, saveToDisk: false)
            }
        }
    }

    private func cancelAllTimers() {
        longPressTask?.cancel()
        longPressTask = nil
        folderHoverTask?.cancel()
        folderHoverTask = nil
        folderHoverCandidateID = nil
        edgeFlipTask?.cancel()
        edgeFlipTask = nil
        edgeFlipDirection = 0
    }
}
