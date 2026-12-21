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
    /// 当前屏幕的刘海与程序坞安全避让边距
    var screenInsets: ScreenLayoutInsets = ScreenLayoutInsets()

    /// 搜索词
    var searchQuery: String = "" {
        didSet {
            if searchQuery != oldValue {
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
    var openFolderID: UUID? = nil
    /// 被点击文件夹图标的精确屏幕中心（用于锚点发散展开与原路缩回）
    var openFolderOrigin: CGPoint? = nil
    /// 文件夹面板展开状态（true = 已展开在中央，false = 正在缩回原位）
    var isFolderExpanded: Bool = false
    var dragSession: DragSessionState? = nil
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
            from: library.layout,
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

    /// 常用应用行数据
    var frequentApps: [AppRecord] {
        guard preferences.showFrequentRow, !isSearching else { return [] }
        return library.topFrequentApps(limit: min(preferences.columns, 8))
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    // MARK: - 导航与搜索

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
        let next = (selectedSearchIndex + delta + searchResults.count) % searchResults.count
        selectedSearchIndex = next
    }

    func launchSelectedSearchResult() {
        guard searchResults.indices.contains(selectedSearchIndex) else { return }
        launchApp(searchResults[selectedSearchIndex].app)
    }

    func launchApp(_ app: AppRecord) {
        library.recordAppLaunch(app)
        AppActions.launch(app)
        // 启动目标应用时直接关闭启动台，不再把焦点抢回之前的旧应用
        onRequestDismissWithoutRestore?()
    }

    func requestSearchFocus() {
        searchFocusToken += 1
    }

    /// 从指定图标坐标发散展开文件夹
    func openFolder(_ folderID: UUID, from origin: CGPoint?) {
        folderCloseTask?.cancel()
        folderCloseTask = nil
        openFolderOrigin = origin
        openFolderID = folderID
        isFolderExpanded = false
    }

    /// 将展开的文件夹优雅聚拢缩回原位后再卸载视图
    func closeOpenFolder() {
        guard openFolderID != nil else { return }
        folderCloseTask?.cancel()
        isFolderExpanded = false
        let duration = 0.22 / max(0.5, preferences.animationSpeed)
        folderCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled, !self.isFolderExpanded else { return }
            self.openFolderID = nil
            self.openFolderOrigin = nil
        }
    }

    /// 立即清空文件夹状态（用于关闭整个启动台或外部拖出）
    func dismissOpenFolderImmediately() {
        folderCloseTask?.cancel()
        folderCloseTask = nil
        isFolderExpanded = false
        openFolderID = nil
        openFolderOrigin = nil
    }

    /// 打开启动台前的状态准备（检查是否超过闲置回首页时间）
    func prepareForPresentation(on screen: NSScreen?) {
        activeScreen = screen ?? NSScreen.main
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
        library.commitLayout(newLayout)
        clampCurrentPage()
        recomputeSearchResults()
    }

    /// 拖拽预览结束后统一落盘并记录单次撤销快照
    func commitPrecomputedLayout(original: Layout, final: Layout) {
        if original.pages != final.pages || original.customizations != final.customizations {
            undoStack.append(original)
            if undoStack.count > maxUndoDepth {
                undoStack.removeFirst(undoStack.count - maxUndoDepth)
            }
            redoStack.removeAll()
        }
        library.commitLayout(final, saveToDisk: true)
        clampCurrentPage()
        recomputeSearchResults()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(library.layout)
        library.commitLayout(previous)
        clampCurrentPage()
        recomputeSearchResults()
        showToast(L("common.undo"))
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(library.layout)
        library.commitLayout(next)
        clampCurrentPage()
        recomputeSearchResults()
        showToast(L("common.redo"))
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
