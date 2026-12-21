import Foundation

/// 排序计算引擎：非自定义模式仅生成派生的展示分页，不修改底层自定义 Layout
public enum SortEngine {

    /// 生成排序后的展示分页（所有隐藏项均已在渲染层前按需保留或过滤，此处返回仅包含可见项的展示分页）
    public static func sortedPages(
        from layout: Layout,
        apps: [String: AppRecord],
        usage: [String: AppUsageRecord],
        mode: SortMode,
        direction: SortDirection,
        folderPlacement: FolderPlacement,
        sortInsideFolders: Bool,
        capacity: Int
    ) -> [[LayoutItem]] {
        let cap = max(1, capacity)

        // 自定义模式：直接返回每页的可见条目
        if mode == .custom {
            let pages = layout.pages.indices.map { layout.visibleItems(onPage: $0) }
            return pages.isEmpty ? [[]] : pages
        }

        // 收集全部可见条目
        var folders: [Folder] = []
        var standaloneApps: [String] = []

        for pageIndex in layout.pages.indices {
            for item in layout.visibleItems(onPage: pageIndex) {
                switch item {
                case .app(let appID):
                    standaloneApps.append(appID)
                case .folder(var folder):
                    if sortInsideFolders {
                        folder.appIDs = sortAppIDs(
                            folder.appIDs,
                            apps: apps,
                            usage: usage,
                            customizations: layout.customizations,
                            mode: mode,
                            direction: direction
                        )
                    }
                    folders.append(folder)
                }
            }
        }

        let sortedItems: [LayoutItem]
        switch folderPlacement {
        case .beforeApps:
            let sortedFolders = sortFolders(folders, apps: apps, usage: usage, customizations: layout.customizations, mode: mode, direction: direction)
                .map { LayoutItem.folder($0) }
            let sortedApps = sortAppIDs(standaloneApps, apps: apps, usage: usage, customizations: layout.customizations, mode: mode, direction: direction)
                .map { LayoutItem.app($0) }
            sortedItems = sortedFolders + sortedApps

        case .afterApps:
            let sortedApps = sortAppIDs(standaloneApps, apps: apps, usage: usage, customizations: layout.customizations, mode: mode, direction: direction)
                .map { LayoutItem.app($0) }
            let sortedFolders = sortFolders(folders, apps: apps, usage: usage, customizations: layout.customizations, mode: mode, direction: direction)
                .map { LayoutItem.folder($0) }
            sortedItems = sortedApps + sortedFolders

        case .mixed:
            let all = folders.map { LayoutItem.folder($0) } + standaloneApps.map { LayoutItem.app($0) }
            sortedItems = all.sorted { lhs, rhs in
                compareItems(lhs, rhs, apps: apps, usage: usage, customizations: layout.customizations, mode: mode, direction: direction)
            }
        }

        return paginate(sortedItems, capacity: cap)
    }

    /// 供“整理布局”落盘使用：按名称或使用频次把现有布局重排并保存成新的自定义布局
    public static func reorganizeCustomLayout(
        _ layout: Layout,
        apps: [String: AppRecord],
        usage: [String: AppUsageRecord],
        mode: SortMode,
        direction: SortDirection,
        folderPlacement: FolderPlacement,
        sortInsideFolders: Bool,
        capacity: Int,
        now: Date = Date()
    ) -> Layout {
        // 保留隐藏项不丢失
        let hiddenItems: [LayoutItem] = layout.pages.flatMap { $0 }.filter { layout.isItemHidden($0) }
        var visiblePages = sortedPages(
            from: layout,
            apps: apps,
            usage: usage,
            mode: mode == .custom ? .name : mode,
            direction: direction,
            folderPlacement: folderPlacement,
            sortInsideFolders: sortInsideFolders,
            capacity: capacity
        )
        // 对于折叠过滤后的文件夹，恢复其内部被隐藏的 appID，防止整理导致隐藏应用从文件夹里丢失
        let originalFoldersByID: [UUID: Folder] = Dictionary(
            uniqueKeysWithValues: layout.pages.flatMap { $0 }.compactMap { item -> (UUID, Folder)? in
                guard case .folder(let f) = item else { return nil }
                return (f.id, f)
            }
        )
        for p in visiblePages.indices {
            for i in visiblePages[p].indices {
                if case .folder(var f) = visiblePages[p][i], let orig = originalFoldersByID[f.id] {
                    let hiddenInFolder = orig.appIDs.filter { layout.isAppHidden($0) }
                    f.appIDs.append(contentsOf: hiddenInFolder)
                    visiblePages[p][i] = .folder(f)
                }
            }
        }
        if !hiddenItems.isEmpty {
            if visiblePages.isEmpty { visiblePages = [[]] }
            visiblePages[visiblePages.count - 1].append(contentsOf: hiddenItems)
        }
        var result = layout
        result.pages = visiblePages
        return LayoutEngine.normalize(result, capacity: capacity, now: now)
    }

    // MARK: - 内部比较逻辑

    private static func sortAppIDs(
        _ ids: [String],
        apps: [String: AppRecord],
        usage: [String: AppUsageRecord],
        customizations: [String: AppCustomization],
        mode: SortMode,
        direction: SortDirection
    ) -> [String] {
        ids.sorted { lhs, rhs in
            compareItems(.app(lhs), .app(rhs), apps: apps, usage: usage, customizations: customizations, mode: mode, direction: direction)
        }
    }

    private static func sortFolders(
        _ folders: [Folder],
        apps: [String: AppRecord],
        usage: [String: AppUsageRecord],
        customizations: [String: AppCustomization],
        mode: SortMode,
        direction: SortDirection
    ) -> [Folder] {
        folders.sorted { lhs, rhs in
            compareItems(.folder(lhs), .folder(rhs), apps: apps, usage: usage, customizations: customizations, mode: mode, direction: direction)
        }
    }

    private static func compareItems(
        _ lhs: LayoutItem,
        _ rhs: LayoutItem,
        apps: [String: AppRecord],
        usage: [String: AppUsageRecord],
        customizations: [String: AppCustomization],
        mode: SortMode,
        direction: SortDirection
    ) -> Bool {
        let asc = (direction == .ascending)

        let order: ComparisonResult
        switch mode {
        case .custom, .name:
            order = displayName(for: lhs, apps: apps, customizations: customizations)
                .localizedStandardCompare(displayName(for: rhs, apps: apps, customizations: customizations))

        case .dateAdded:
            let lDate = dateAdded(for: lhs, apps: apps, usage: usage)
            let rDate = dateAdded(for: rhs, apps: apps, usage: usage)
            order = compareDates(lDate, rDate)

        case .lastUsed:
            let lDate = lastUsed(for: lhs, usage: usage)
            let rDate = lastUsed(for: rhs, usage: usage)
            order = compareDates(lDate, rDate)

        case .useCount:
            let lCount = useCount(for: lhs, usage: usage)
            let rCount = useCount(for: rhs, usage: usage)
            if lCount < rCount {
                order = .orderedAscending
            } else if lCount > rCount {
                order = .orderedDescending
            } else {
                order = .orderedSame
            }

        case .category:
            let lCat = categoryName(for: lhs, apps: apps)
            let rCat = categoryName(for: rhs, apps: apps)
            order = lCat.localizedStandardCompare(rCat)
        }

        if order != .orderedSame {
            return asc ? (order == .orderedAscending) : (order == .orderedDescending)
        }

        // 平手时统一按名称升序稳定兜底
        let lName = displayName(for: lhs, apps: apps, customizations: customizations)
        let rName = displayName(for: rhs, apps: apps, customizations: customizations)
        let tie = lName.localizedStandardCompare(rName)
        if tie != .orderedSame {
            return tie == .orderedAscending
        }
        return lhs.id < rhs.id
    }

    private static func displayName(
        for item: LayoutItem,
        apps: [String: AppRecord],
        customizations: [String: AppCustomization]
    ) -> String {
        switch item {
        case .folder(let f):
            return f.name
        case .app(let id):
            if let custom = customizations[id]?.customName, !custom.isEmpty {
                return custom
            }
            return apps[id]?.name ?? id
        }
    }

    private static func dateAdded(
        for item: LayoutItem,
        apps: [String: AppRecord],
        usage: [String: AppUsageRecord]
    ) -> Date {
        switch item {
        case .app(let id):
            return usage[id]?.dateAdded ?? apps[id]?.dateAdded ?? .distantPast
        case .folder(let f):
            return f.appIDs
                .compactMap { usage[$0]?.dateAdded ?? apps[$0]?.dateAdded }
                .max() ?? f.createdAt
        }
    }

    private static func lastUsed(for item: LayoutItem, usage: [String: AppUsageRecord]) -> Date {
        switch item {
        case .app(let id):
            return usage[id]?.lastUsedDate ?? .distantPast
        case .folder(let f):
            return f.appIDs.compactMap { usage[$0]?.lastUsedDate }.max() ?? .distantPast
        }
    }

    private static func useCount(for item: LayoutItem, usage: [String: AppUsageRecord]) -> Int {
        switch item {
        case .app(let id):
            return usage[id]?.launchCount ?? 0
        case .folder(let f):
            return f.appIDs.reduce(0) { $0 + (usage[$1]?.launchCount ?? 0) }
        }
    }

    private static func categoryName(for item: LayoutItem, apps: [String: AppRecord]) -> String {
        switch item {
        case .app(let id):
            guard let app = apps[id] else { return "其他" }
            return CategoryMapper.chineseName(for: app.category, isSystemApp: app.isSystemApp)
        case .folder(let f):
            return f.name
        }
    }

    private static func compareDates(_ lhs: Date, _ rhs: Date) -> ComparisonResult {
        if lhs < rhs { return .orderedAscending }
        if lhs > rhs { return .orderedDescending }
        return .orderedSame
    }

    private static func paginate(_ items: [LayoutItem], capacity: Int) -> [[LayoutItem]] {
        guard !items.isEmpty else { return [[]] }
        var pages: [[LayoutItem]] = []
        var idx = 0
        while idx < items.count {
            let end = min(idx + capacity, items.count)
            pages.append(Array(items[idx..<end]))
            idx = end
        }
        return pages
    }
}
