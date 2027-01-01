import AppKit
import Observation
import LaunchNovaCore

/// 目标屏幕上的硬件与系统避让边距（刘海/菜单栏 + 程序坞）
struct ScreenLayoutInsets: Equatable {
    var topNotchAndMenuBar: CGFloat = 38
    var dockBottom: CGFloat = 0
    var dockLeft: CGFloat = 0
    var dockRight: CGFloat = 0
}

/// 启动台主界面状态机（由 SwiftUI 渲染并由交互控制器驱动）
@MainActor
@Observable
final class LauncherViewModel {
    let library: AppLibrary
    let preferences: PreferencesStore

    /// 当前页码（0 开始）
    var currentPage: Int = 0
    /// 触控板跟手水平偏移量
    var pageDragOffset: CGFloat = 0
    /// 是否正在展示启动台（语义布尔态）
    var isPresented: Bool = false
    /// 连续展示进度（0.0 = 完全收起，1.0 = 完全展开）：支持多指触控板实时跟手渐进展开/收起
    var presentationProgress: CGFloat = 0.0
    /// 是否正在进行交互式多指跟手过渡（为 true 时禁用隐式动画，实现 1:1 零延迟跟手）
    var isInteractiveGestureActive: Bool = false
    /// 当前目标屏幕（用于壁纸读取与多屏切换）
    var activeScreen: NSScreen? = NSScreen.main
    private(set) var wallpaper: RenderedWallpaper?

    func refreshWallpaper() {
        let style = preferences.backgroundStyle
        guard preferences.displayMode != .window, style == .blurredWallpaper || style == .customImage else {
            wallpaper = nil
            return
        }
        wallpaper = WallpaperBlurCache.shared.blurredWallpaper(
            for: activeScreen,
            customPath: style == .customImage ? preferences.customBackgroundPath : nil,
            blurRadius: preferences.blurRadius
        )
    }
    /// 当前屏幕的刘海与程序坞安全避让边距
    var screenInsets: ScreenLayoutInsets = ScreenLayoutInsets()

    /// 搜索词
    var searchQuery: String = "" {
        didSet {
            if searchQuery != oldValue {
                isEditMode = false
                recomputeSearchResults()
            }
        }
    }
    /// 当前搜索命中列表
    private(set) var searchResults: [SearchResult] = []
    /// 搜索结果中的键盘选中索引
    var selectedSearchIndex: Int = 0
    /// 递增时通知搜索输入框获取焦点
    var searchFocusToken: Int = 0

    /// 指针交互状态
    var hoveredItemID: String? = nil
    var pressedItemID: String? = nil
    var selectedItemIDs: Set<String> = []
    var isEditMode: Bool = false
    /// 同一启动台窗口内只展示一个对话框，避免被高层级的全屏面板挡住。
    enum Dialog: Equatable {
        case rename(LayoutItem, String)
        case reorganize
    }
    var dialog: Dialog?
    private(set) var openFolderID: UUID? = nil
    /// 预备面板不参与编辑、搜索与拖拽，也不改动打开状态。
    var folderForPresentation: UUID? {
        if let openFolderID { return openFolderID }
        guard let pressedItemID, !isSearching, !isEditMode, dragSession == nil,
              preferences.displayMode == .fullScreenPaged else { return nil }
        let pages = displayPages
        guard pages.indices.contains(currentPage) else { return nil }
        return pages[currentPage].first { $0.id == pressedItemID }?.folderValue?.id
    }

    private var folderTitleDraft: String?
    /// 被点击文件夹图标的精确屏幕中心（用于锚点发散展开与原路缩回）
    var openFolderOrigin: CGPoint? = nil
    /// 文件夹面板展开状态（true = 已展开在中央，false = 正在缩回原位）
    private(set) var isFolderExpanded: Bool = false
    var dragSession: DragSessionState? = nil
    /// 拖动期间只更新展示布局，避免未松手的变更进入持久化、搜索索引和撤销栈。
    var dragPreviewLayout: Layout? {
        didSet { cachedDisplayPagesKey = nil }
    }
    var marqueeSelection: MarqueeSelectionState? = nil
    private var folderCloseTask: Task<Void, Never>?

    /// 悬浮提示文案
    var toastMessage: String? = nil
    private var toastDismissTask: Task<Void, Never>?

    /// 多级撤销 / 重做栈（上限 50）
    private(set) var undoStack: [Layout] = []
    private(set) var redoStack: [Layout] = []
    private let maxUndoDepth = 50

    /// 记录上次关闭时间（用于闲置 N 秒后回到首页）
    var lastHiddenAt: Date? = nil

    /// 离屏快照模式标志（避免离屏渲染时触发动画或系统级材质缺失）
    var isSnapshotMode: Bool = false

    /// 回调钩子：由 WindowController / AppDelegate 注入
    var onRequestDismiss: (() -> Void)?
    var onRequestDismissWithoutRestore: (() -> Void)?
    var onRequestOpenSettings: (() -> Void)?
    var onRequestOpenSettingsTab: ((String) -> Void)?
    var onRequestOpenReorganize: (() -> Void)?
    var onRequestUninstall: ((AppRecord) -> Void)?
    var onRequestOpenPermissions: ((PermissionKind?) -> Void)?

    init(library: AppLibrary, preferences: PreferencesStore) {
        self.library = library
        self.preferences = preferences
    }

    // MARK: - 派生计算属性

    var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - 分页结果缓存（消除悬停、文件夹动画与手势跟手期间的重复全量排序）
    private struct DisplayPagesCacheKey: Equatable {
        let layoutRevision: Int
        let usageRevision: Int
        let sortMode: SortMode
        let sortDirection: SortDirection
        let folderPlacement: FolderPlacement
        let sortInsideFolders: Bool
        let pageCapacity: Int
    }

    @ObservationIgnored private var cachedDisplayPagesKey: DisplayPagesCacheKey?
    @ObservationIgnored private var cachedDisplayPagesValue: [[LayoutItem]] = [[]]

    /// 当前模式下用于展示的分页数组（带 O(1) 缓存校验）
    var displayPages: [[LayoutItem]] {
        let preview = dragPreviewLayout
        let mode = preferences.sortMode
        let relevantUsageRev = (mode == .lastUsed || mode == .useCount) ? library.usageRevision : 0
        let key = DisplayPagesCacheKey(
            layoutRevision: library.layoutRevision,
            usageRevision: relevantUsageRev,
            sortMode: mode,
            sortDirection: preferences.sortDirection,
            folderPlacement: preferences.folderPlacement,
            sortInsideFolders: preferences.sortInsideFolders,
            pageCapacity: preferences.pageCapacity
        )
        if key == cachedDisplayPagesKey {
            return cachedDisplayPagesValue
        }
        let computed = SortEngine.sortedPages(
            from: preview ?? library.layout,
            apps: library.appsByID,
            usage: library.usageSnapshot,
            mode: mode,
            direction: preferences.sortDirection,
            folderPlacement: preferences.folderPlacement,
            sortInsideFolders: preferences.sortInsideFolders,
            capacity: preferences.pageCapacity
        )
        cachedDisplayPagesKey = key
        cachedDisplayPagesValue = computed
        return computed
    }

    var pageCount: Int {
        max(1, displayPages.count)
    }

    /// 设置预览与启动台共用可见布局，避免显示被隐藏的应用。
    var appearancePreviewItems: [LayoutItem] {
        let pages = displayPages
        if preferences.displayMode == .fullScreenPaged {
            return pages.indices.contains(currentPage) ? pages[currentPage] : (pages.first ?? [])
        }
        return Array(pages.joined().prefix(preferences.pageCapacity))
    }

    /// 常用应用行数据
    var frequentApps: [AppRecord] {
        guard preferences.showFrequentRow, !isSearching else { return [] }
        return library.topFrequentApps(limit: min(preferences.columns, 8))
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    // MARK: - 导航与搜索

    func displayedFolder(withID id: UUID) -> Folder? {
        for page in displayPages {
            for case .folder(let folder) in page where folder.id == id {
                return folder
            }
        }
        return nil
    }

    func updateGrid(rows: Int? = nil, columns: Int? = nil) {
        let oldCapacity = preferences.pageCapacity
        if let rows { preferences.rows = rows }
        if let columns { preferences.columns = columns }
        guard oldCapacity != preferences.pageCapacity else { return }
        let layout = library.layout
        var resized = layout
        // 扩容时只接续原本排满的页，保留用户有意留空的分页边界。
        if preferences.pageCapacity > oldCapacity {
            var pages = [[LayoutItem]]()
            var continues = false
            for (index, page) in layout.pages.enumerated() {
                if continues { pages[pages.count - 1] += page }
                else { pages.append(page) }
                continues = layout.visibleItems(onPage: index).count == oldCapacity
            }
            resized.pages = pages
        }
        resized = LayoutEngine.normalize(resized, capacity: preferences.pageCapacity)
        if resized.pages != layout.pages { library.commitLayout(resized) }
        clampCurrentPage()
    }

    func refreshAfterLibraryChange() {
        if let id = openFolderID, displayedFolder(withID: id) == nil {
            dismissOpenFolderImmediately()
        }
        clampCurrentPage()
        if isSearching { recomputeSearchResults() }
    }

    func clampCurrentPage() {
        let maxPage = max(0, pageCount - 1)
        if currentPage > maxPage {
            currentPage = maxPage
        } else if currentPage < 0 {
            currentPage = 0
        }
    }

    func goToPage(_ page: Int) {
        let clamped = min(max(0, page), max(0, pageCount - 1))
        currentPage = clamped
        pageDragOffset = 0
    }

    func nextPage() {
        goToPage(currentPage + 1)
    }

    func previousPage() {
        goToPage(currentPage - 1)
    }

    func recomputeSearchResults() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            selectedSearchIndex = 0
            return
        }
        searchResults = library.searchIndex.search(
            query: q,
            usage: library.usageSnapshot,
            includeHidden: preferences.showHiddenInSearch,
            customizations: library.layout.customizations
        )
        selectedSearchIndex = 0
    }

    func moveSearchSelection(delta: Int) {
        guard !searchResults.isEmpty else { return }
        let count = searchResults.count
        let next = (selectedSearchIndex + delta % count) % count
        selectedSearchIndex = next < 0 ? next + count : next
    }

    func launchSelectedSearchResult() {
        guard searchResults.indices.contains(selectedSearchIndex) else { return }
        launchApp(searchResults[selectedSearchIndex].app)
    }

    func launchApp(_ app: AppRecord) {
        guard !isEditMode else { return }
        library.recordAppLaunch(app)
        AppActions.launch(app)
        // 启动目标应用时直接关闭启动台，不再把焦点抢回之前的旧应用
        onRequestDismissWithoutRestore?()
    }

    func requestSearchFocus() {
        searchFocusToken += 1
    }

    func confirmRename(_ name: String) {
        guard case let .rename(item, _) = dialog else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let layout = library.layout
        switch item {
        case .folder(let folder):
            guard !trimmed.isEmpty else { return }
            dialog = nil
            guard let current = layout.folder(withID: folder.id), current.name != trimmed else { return }
            applyLayoutChange(LayoutEngine.renameFolder(layout, folderID: folder.id, name: trimmed))
        case .app(let id):
            dialog = nil
            guard let app = library.appsByID[id] else { return }
            let custom = trimmed.isEmpty || trimmed == app.name ? nil : trimmed
            guard layout.customizations[id]?.customName != custom else { return }
            applyLayoutChange(LayoutEngine.setCustomName(layout, appID: id, customName: custom))
        }
    }

    /// 搜索结果可能已经在其他文件夹中。转移时只提交最终布局，撤销一次即可还原。
    func moveApp(_ appID: String, toFolder folderID: UUID) {
        let original = library.layout
        guard let target = original.folder(withID: folderID), !target.appIDs.contains(appID),
              !original.isAppHidden(appID), !original.visibleAppIDs(in: target).isEmpty else { return }
        let capacity = preferences.pageCapacity
        var layout = original
        if let source = original.pages.joined().compactMap(\.folderValue).first(where: { $0.appIDs.contains(appID) }) {
            layout = LayoutEngine.removeFromFolder(original, appID: appID, folderID: source.id,
                                                   toPage: original.pages.count, index: 0, capacity: capacity)
        }
        let result = LayoutEngine.addToFolder(layout, ids: [LayoutItem.app(appID).id],
                                             folderID: folderID, capacity: capacity)
        guard result.folder(withID: folderID)?.appIDs.contains(appID) == true else { return }
        selectedItemIDs.removeAll()
        applyLayoutChange(result)
        showToast(L("context.moved_to_folder", target.name))
    }

    /// 从指定图标坐标发散展开文件夹
    func openFolder(_ folderID: UUID, from origin: CGPoint?) {
        folderCloseTask?.cancel()
        folderCloseTask = nil
        folderTitleDraft = nil
        // 分页点击在按下期间已经请求准备面板，松手时可以直接启动合成。
        let prepared = openFolderID == nil && folderForPresentation == folderID
        openFolderOrigin = origin
        openFolderID = folderID
        isFolderExpanded = prepared
    }

    func expandFolderIfCurrent(_ folderID: UUID) {
        guard openFolderID == folderID, folderCloseTask == nil else { return }
        isFolderExpanded = true
    }

    func title(for folder: Folder) -> String {
        guard openFolderID == folder.id else { return folder.name }
        return folderTitleDraft ?? folder.name
    }

    func editFolderTitle(_ title: String, for folderID: UUID) {
        guard openFolderID == folderID, folderCloseTask == nil else { return }
        folderTitleDraft = title
    }

    /// 只提交当前文件夹主动编辑过的标题，视图卸载时不回写旧值。
    func commitFolderTitle(for folderID: UUID) {
        guard openFolderID == folderID, let draft = folderTitleDraft else { return }
        folderTitleDraft = nil
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let folder = library.layout.folder(withID: folderID),
              folder.name != title else { return }
        applyLayoutChange(LayoutEngine.renameFolder(library.layout, folderID: folderID, name: title))
    }

    /// 将展开的文件夹优雅聚拢缩回原位后再卸载视图
    func closeOpenFolder() {
        guard let folderID = openFolderID else { return }
        commitFolderTitle(for: folderID)
        folderCloseTask?.cancel()
        isFolderExpanded = false
        let duration = 0.22 / max(0.5, preferences.animationSpeed)
        folderCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled, self.openFolderID == folderID else { return }
            self.dismissOpenFolderImmediately()
        }
    }

    /// 立即清空文件夹状态（用于关闭整个启动台或外部拖出）
    func dismissOpenFolderImmediately() {
        folderCloseTask?.cancel()
        folderCloseTask = nil
        folderTitleDraft = nil
        isFolderExpanded = false
        openFolderID = nil
        openFolderOrigin = nil
    }

    /// 打开启动台前的状态准备（检查是否超过闲置回首页时间）
    func prepareForPresentation(on screen: NSScreen?) {
        activeScreen = screen ?? NSScreen.main
        refreshWallpaper()
        clampCurrentPage()

        if let lastHidden = lastHiddenAt, preferences.idleReturnDelay != .off {
            let elapsed = Date().timeIntervalSince(lastHidden)
            if elapsed >= TimeInterval(preferences.idleReturnDelay.rawValue) {
                currentPage = 0
                searchQuery = ""
                dismissOpenFolderImmediately()
                isEditMode = false
                selectedItemIDs.removeAll()
            }
        }
        recomputeSearchResults()
    }

    func didHide() {
        lastHiddenAt = Date()
        hoveredItemID = nil
        pressedItemID = nil
        pageDragOffset = 0
    }

    // MARK: - 布局提交与多级撤销

    func applyLayoutChange(_ newLayout: Layout, recordUndo: Bool = true) {
        if recordUndo {
            undoStack.append(library.layout)
            if undoStack.count > maxUndoDepth {
                undoStack.removeFirst(undoStack.count - maxUndoDepth)
            }
            redoStack.removeAll()
        }
        commitLayout(newLayout)
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(library.layout)
        commitLayout(previous, restoringHistory: true)
        showToast(L("common.undo"))
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(library.layout)
        commitLayout(next, restoringHistory: true)
        showToast(L("common.redo"))
    }

    private func commitLayout(_ incoming: Layout, restoringHistory: Bool = false) {
        var layout = incoming
        // 旧的撤销记录和拖动预览可能早于蓝点清除，不能把已读标记带回来。
        if restoringHistory || dragSession != nil {
            let cleared = incoming.customizations.compactMap { id, custom in
                custom.isNew && !library.layout.isAppNew(id) ? id : nil
            }
            layout = LayoutEngine.clearNewBadges(incoming, appIDs: cleared)
        }
        // 历史布局可能来自容量更大的网格。
        let capacity = preferences.pageCapacity
        let overflow = layout.pages.indices.contains { layout.visibleItems(onPage: $0).count > capacity }
        library.commitLayout(overflow ? LayoutEngine.normalize(layout, capacity: capacity) : layout)
        // 移出最后一项或重做可能移除仍展开的文件夹，必须同时释放主网格的输入。
        if let id = openFolderID,
           layout.folder(withID: id).map({ layout.visibleAppIDs(in: $0).isEmpty }) ?? true {
            dismissOpenFolderImmediately()
        }
        clampCurrentPage()
        recomputeSearchResults()
    }

    // MARK: - Toast 轻提示

    func showToast(_ message: String, duration: Double = 2.0) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
