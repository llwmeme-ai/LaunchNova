import AppKit
import Observation
import LaunchNovaCore

/// 应用库与状态协调服务：负责扫描、FSEvents 增量同步、运行状态跟踪、使用统计与持久化
@MainActor
@Observable
final class AppLibrary {
    let persistence: PersistenceStore
    let snapshotStore: SnapshotStore
    let usageStore: UsageStore
    let iconProvider: IconProvider
    let preferences: PreferencesStore

    /// 所有已安装应用字典（key = AppRecord.id）
    private(set) var appsByID: [String: AppRecord] = [:]
    /// 已排序的全部应用列表
    private(set) var allApps: [AppRecord] = []
    /// 当前自定义布局（真相来源）
    private(set) var layout: Layout
    /// 正在运行的应用路径集合（用于显示运行状态小圆点）
    private(set) var runningAppPaths: Set<String> = []
    /// 预构建的搜索引擎索引
    private(set) var searchIndex: SearchIndex = SearchIndex(apps: [])
    /// 布局与使用统计单调递增版本号（供 ViewModel 极速 O(1) 判断分页缓存是否失效）
    private(set) var layoutRevision: Int = 0
    private(set) var usageRevision: Int = 0

    /// 使用统计内存镜像（供视图刷新）
    private(set) var usageSnapshot: [String: AppUsageRecord] = [:] {
        didSet { usageRevision += 1 }
    }

    private let directoryWatcher = DirectoryWatcher()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var rescanTask: Task<Void, Never>?
    @ObservationIgnored private var badgeExpiryTask: Task<Void, Never>?

    init(preferences: PreferencesStore, persistence: PersistenceStore = PersistenceStore()) {
        self.preferences = preferences
        self.persistence = persistence
        self.snapshotStore = SnapshotStore(directory: persistence.snapshotsDirectory)
        self.usageStore = UsageStore(storageURL: persistence.usageFileURL)
        self.iconProvider = IconProvider(persistence: persistence)
        self.layout = persistence.loadLayout() ?? Layout()
        self.usageSnapshot = usageStore.allRecords()

        refreshRunningApps()
        observeWorkspaceNotifications()
    }

    /// 先开始监听，避免在首次扫描和使用统计初始化期间错过安装完成事件。
    func bootstrap() async {
        restartDirectoryWatcher()
        await rescanApps(seedSpotlight: true)
        iconProvider.prewarm(apps: allApps, customizations: layout.customizations)
    }

    /// 同步快速加载（仅供 `--render-snapshot` 离屏渲染模式使用）
    func loadSynchronouslyForSnapshot() {
        let dirs = AppScanner.defaultScanDirectories() + preferences.customScanPaths
        let scanned = AppScanner.scan(directories: dirs)
        applyScannedApps(scanned, markNewAsBadge: false, persist: false)
        usageSnapshot = usageStore.allRecords()
    }

    /// 异步重新扫描应用目录并对账布局
    func rescanApps(seedSpotlight: Bool = false) async {
        let customDirs = preferences.customScanPaths
        let scanned = await AppScanner.scanAsync(customDirectories: customDirs)
        guard !Task.isCancelled else { return }
        let hadPersisted = !layout.allReferencedAppIDs().isEmpty
        applyScannedApps(scanned, markNewAsBadge: hadPersisted)

        if seedSpotlight {
            let store = usageStore
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    store.seedFromSpotlight(apps: scanned)
                    continuation.resume()
                }
            }
            usageSnapshot = usageStore.allRecords()
        }
    }

    /// 更新布局并原子持久化
    func commitLayout(_ newLayout: Layout) {
        let customizationsChanged = layout.customizations != newLayout.customizations
        layout = newLayout
        layoutRevision += 1
        // 网格重排与文件夹移动不改变应用搜索词。
        if customizationsChanged {
            rebuildSearchIndex()
            scheduleBadgeExpiry()
        }
        try? persistence.saveLayout(newLayout)
    }

    /// 在高影响操作前留存自动快照
    func createAutoSnapshot(reason: String) throws {
        _ = try snapshotStore.createSnapshot(layout: layout, reason: reason)
    }

    /// 记录一次由启动台发起的启动，同时清除该应用的“新安装”标记
    func recordAppLaunch(_ app: AppRecord) {
        // 冷启动由工作区的启动通知计数，这里只记录切换回已运行的应用。
        if isRunning(app) {
            usageStore.recordLaunch(appID: app.id)
            usageSnapshot = usageStore.allRecords()
        }
        if layout.isAppNew(app.id) { clearNewBadges([app.id]) }
    }

    func showsNewBadge(_ id: String) -> Bool {
        preferences.showNewAppBadges && layout.isAppNew(id)
    }

    /// 蓝点不影响布局顺序和搜索结果，不重建索引或重置搜索选中项。
    func clearNewBadges(_ ids: [String]) {
        guard ids.contains(where: layout.isAppNew) else { return }
        layout = LayoutEngine.clearNewBadges(layout, appIDs: ids)
        try? persistence.saveLayout(layout)
        scheduleBadgeExpiry()
    }

    func clearAllNewBadges() {
        clearNewBadges(Array(layout.customizations.keys))
    }

    func clearFolderBadges(_ folderID: UUID) {
        if let folder = layout.folder(withID: folderID) { clearNewBadges(folder.appIDs) }
    }

    /// 只为最近的到期时间安排一次唤醒。窗口持续打开或电脑休眠再唤醒时也会过期。
    private func scheduleBadgeExpiry() {
        badgeExpiryTask?.cancel()
        guard let next = layout.customizations.values.compactMap(\.newBadgeExpiresAt).min() else {
            badgeExpiryTask = nil
            return
        }
        let delay = max(0.1, min(next.timeIntervalSinceNow, 7 * 24 * 60 * 60))
        badgeExpiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            let expired = self.layout.expiredBadgeIDs(at: Date())
            if expired.isEmpty { self.scheduleBadgeExpiry() }
            else { self.clearNewBadges(expired) }
        }
    }

    /// 获取最常用的前 N 个应用
    func topFrequentApps(limit: Int = 7) -> [AppRecord] {
        let ids = usageStore.topFrequentAppIDs(
            limit: limit,
            availableAppIDs: Set(appsByID.keys),
            customizations: layout.customizations
        )
        return ids.compactMap { appsByID[$0] }
    }

    /// 判断应用是否正在运行
    func isRunning(_ app: AppRecord) -> Bool {
        runningAppPaths.contains(app.path)
    }

    /// 根据当前自定义目录重启 FSEvents 监听
    func restartDirectoryWatcher() {
        let dirs = AppScanner.defaultScanDirectories() + preferences.customScanPaths
        directoryWatcher.start(directories: dirs, latency: 1.0) { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedRescan()
            }
        }
    }

    func flushOnTerminate() {
        badgeExpiryTask?.cancel()
        directoryWatcher.stop()
        usageStore.flush()
        try? persistence.saveLayout(layout)
    }

    // MARK: - 内部实现

    func applyScannedApps(_ scanned: [AppRecord], markNewAsBadge: Bool, persist: Bool = true) {
        let categorize = preferences.autoCategorizeNewApps && markNewAsBadge && persist
        // 复制开始时目录可能先于 Info.plist 出现。等元数据就绪再把新路径加入布局。
        if categorize {
            let known = layout.allReferencedAppIDs()
            allApps = scanned.filter {
                known.contains($0.id) || $0.iconSource?.isReady != false || $0.bundleID != nil || $0.category != nil
            }
        } else {
            allApps = scanned
        }
        appsByID = Dictionary(uniqueKeysWithValues: allApps.map { ($0.id, $0) })

        let reconciled = LayoutEngine.reconcile(
            layout,
            installed: allApps,
            capacity: preferences.pageCapacity,
            markNewAsBadge: markNewAsBadge,
            autoCategorizeNewApps: categorize
        )
        if reconciled.pages != layout.pages || reconciled.customizations != layout.customizations {
            layout = reconciled
            if persist { try? persistence.saveLayout(reconciled) }
        }
        layoutRevision += 1
        if persist { scheduleBadgeExpiry() }
        rebuildSearchIndex()
    }

    private func rebuildSearchIndex() {
        searchIndex = SearchIndex(apps: allApps, customizations: layout.customizations)
    }

    private func scheduleDebouncedRescan() {
        rescanTask?.cancel()
        rescanTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.rescanApps(seedSpotlight: false)
        }
    }

    private func refreshRunningApps() {
        let paths = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard let url = app.bundleURL else { return nil }
            return AppRecord.normalizePath(url.path)
        }
        runningAppPaths = Set(paths)
    }

    private func observeWorkspaceNotifications() {
        let nc = NSWorkspace.shared.notificationCenter

        let launchObs = nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let running = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let url = running.bundleURL else { return }
            let path = AppRecord.normalizePath(url.path)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.runningAppPaths.insert(path)
                if self.appsByID[path] != nil {
                    self.usageStore.recordLaunch(appID: path)
                    self.usageSnapshot = self.usageStore.allRecords()
                }
            }
        }

        let termObs = nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let running = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let url = running.bundleURL else { return }
            let path = AppRecord.normalizePath(url.path)
            Task { @MainActor [weak self] in
                self?.runningAppPaths.remove(path)
            }
        }

        let actObs = nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let running = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let url = running.bundleURL else { return }
            let path = AppRecord.normalizePath(url.path)
            Task { @MainActor [weak self] in
                guard let self, self.appsByID[path] != nil else { return }
                self.usageStore.recordActivation(appID: path)
                self.usageSnapshot = self.usageStore.allRecords()
            }
        }

        workspaceObservers = [launchObs, termObs, actObs]
    }
}
