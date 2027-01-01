import Foundation

/// 纯函数布局引擎：所有网格变更均在此计算并返回新的 Layout，便于多级撤销与单元测试
public enum LayoutEngine {

    /// 规范化布局：
    /// 1. 清理空文件夹并全局去重 appID（保留首次出现位置）
    /// 2. 每页可见条目超过 capacity 时，将尾部溢出条目级联压入下一页头部
    /// 3. 将完全空白的页删除；将仅包含隐藏条目的页并入相邻页，避免用户翻到“看起来空白”的页
    /// 4. 至少保留 1 页
    public static func normalize(_ layout: Layout, capacity: Int, now: Date = Date()) -> Layout {
        let cap = max(1, capacity)
        var result = layout
        var seenApps = Set<String>()
        var seenFolders = Set<UUID>()

        // 第一步：全局去重与清除空文件夹
        var cleanedPages: [[LayoutItem]] = []
        for page in result.pages {
            var newPage: [LayoutItem] = []
            for item in page {
                switch item {
                case .app(let appID):
                    if seenApps.insert(appID).inserted {
                        newPage.append(.app(appID))
                    }
                case .folder(var folder):
                    guard seenFolders.insert(folder.id).inserted else { continue }
                    var uniqueAppIDs: [String] = []
                    for id in folder.appIDs where seenApps.insert(id).inserted {
                        uniqueAppIDs.append(id)
                    }
                    if !uniqueAppIDs.isEmpty {
                        folder.appIDs = uniqueAppIDs
                        newPage.append(.folder(folder))
                    }
                }
            }
            cleanedPages.append(newPage)
        }

        if cleanedPages.isEmpty {
            cleanedPages = [[]]
        }

        // 第二步：溢出级联（以每页可见条目数 <= cap 为准）
        var pageIndex = 0
        while pageIndex < cleanedPages.count {
            var visibleCount = 0
            var splitIndex: Int? = nil
            for (idx, item) in cleanedPages[pageIndex].enumerated() {
                if !result.isItemHidden(item) {
                    visibleCount += 1
                    if visibleCount > cap {
                        splitIndex = idx
                        break
                    }
                }
            }

            if let split = splitIndex {
                let overflow = Array(cleanedPages[pageIndex][split...])
                cleanedPages[pageIndex].removeSubrange(split...)
                if pageIndex + 1 < cleanedPages.count {
                    cleanedPages[pageIndex + 1].insert(contentsOf: overflow, at: 0)
                } else {
                    cleanedPages.append(overflow)
                }
            }
            pageIndex += 1
        }

        // 第三步：移除完全空页，以及合并仅含隐藏条目的页（避免出现空白视觉页）
        var hiddenOrphans: [LayoutItem] = []
        var nonEmptyPages: [[LayoutItem]] = []
        for page in cleanedPages {
            guard !page.isEmpty else { continue }
            let hasVisible = page.contains { !result.isItemHidden($0) }
            if hasVisible {
                nonEmptyPages.append(page)
            } else {
                hiddenOrphans.append(contentsOf: page)
            }
        }

        if nonEmptyPages.isEmpty {
            nonEmptyPages = [hiddenOrphans]
        } else if !hiddenOrphans.isEmpty {
            nonEmptyPages[nonEmptyPages.count - 1].append(contentsOf: hiddenOrphans)
        }

        result.pages = nonEmptyPages
        result.updatedAt = now
        return result
    }

    /// 移动一个或多个条目到指定页面的指定位置（支持多选、跨页、以及可见索引自动映射）
    public static func move(
        _ layout: Layout,
        ids: [String],
        toPage targetPage: Int,
        index targetIndex: Int,
        capacity: Int,
        isVisibleIndex: Bool = false,
        now: Date = Date()
    ) -> Layout {
        guard !ids.isEmpty else { return layout }
        let idSet = Set(ids)
        var result = layout
        let safePage = max(0, targetPage)

        // 先确保目标页存在，以便计算插入索引
        while result.pages.count <= safePage {
            result.pages.append([])
        }

        // 如果按可见索引传入，先把目标位置换算成移除前的底层真实索引，
        // 同时统计该真实索引之前有多少个被移动项（用于扣除偏移）
        let rawTargetBeforeRemoval: Int
        if isVisibleIndex {
            // 在目标页剔除被移动项后的可见列表里定位插入点更直观：
            let remainingPage = result.pages[safePage].filter { !idSet.contains($0.id) }
            var tempLayout = result
            tempLayout.pages[safePage] = remainingPage
            rawTargetBeforeRemoval = tempLayout.visibleToLayoutIndex(page: safePage, visibleIndex: targetIndex)
        } else {
            let clamped = min(max(0, targetIndex), result.pages[safePage].count)
            var removedBefore = 0
            for i in 0..<clamped {
                if idSet.contains(result.pages[safePage][i].id) {
                    removedBefore += 1
                }
            }
            rawTargetBeforeRemoval = max(0, clamped - removedBefore)
        }

        // 收集所有要移动的条目（按照 ids 传入顺序，若传入有缺失则跳过）
        var foundByID: [String: LayoutItem] = [:]
        for p in result.pages.indices {
            result.pages[p].removeAll { item in
                if idSet.contains(item.id) {
                    foundByID[item.id] = item
                    return true
                }
                return false
            }
        }

        let movingItems = ids.compactMap { foundByID[$0] }
        guard !movingItems.isEmpty else { return layout }

        while result.pages.count <= safePage {
            result.pages.append([])
        }
        let insertIdx = min(max(0, rawTargetBeforeRemoval), result.pages[safePage].count)
        result.pages[safePage].insert(contentsOf: movingItems, at: insertIdx)

        return normalize(result, capacity: capacity, now: now)
    }

    /// 连续网格只交换可见格位，保留分页边界、隐藏项和文件夹内的原始数据。
    public static func moveInContinuousGrid(
        _ layout: Layout, id: String, toIndex target: Int, now: Date = Date()
    ) -> Layout {
        var slots: [(Int, Int)] = []
        var items: [LayoutItem] = []
        for (page, entries) in layout.pages.enumerated() {
            for (index, item) in entries.enumerated() where !layout.isItemHidden(item) {
                slots.append((page, index))
                items.append(item)
            }
        }
        guard let source = items.firstIndex(where: { $0.id == id }),
              items.indices.contains(target), source != target else { return layout }
        let moved = items.remove(at: source)
        items.insert(moved, at: target)
        var result = layout
        for i in min(source, target)...max(source, target) {
            let (page, index) = slots[i]
            result.pages[page][index] = items[i]
        }
        result.updatedAt = now
        return result
    }

    /// 将拖拽项（应用或文件夹）放到目标条目上：
    /// - 目标是应用：在目标原位创建新文件夹，包含目标应用 + 拖拽项的所有应用
    /// - 目标是文件夹：把拖拽项的所有应用合并进该文件夹
    public static func makeFolder(
        _ layout: Layout,
        dragged draggedItemIDs: [String],
        onto targetItemID: String,
        name: String,
        capacity: Int = 35,
        now: Date = Date()
    ) -> Layout {
        let filteredDragged = draggedItemIDs.filter { $0 != targetItemID }
        guard !filteredDragged.isEmpty else { return layout }
        let draggedSet = Set(filteredDragged)

        // 先确认目标存在
        var targetLocation: (page: Int, index: Int, item: LayoutItem)? = nil
        for (pIdx, page) in layout.pages.enumerated() {
            if let iIdx = page.firstIndex(where: { $0.id == targetItemID }) {
                targetLocation = (pIdx, iIdx, page[iIdx])
                break
            }
        }
        guard let target = targetLocation else { return layout }

        // 收集被拖拽项的所有 appID（按传入顺序）
        var itemLookup: [String: LayoutItem] = [:]
        for page in layout.pages {
            for item in page where draggedSet.contains(item.id) {
                itemLookup[item.id] = item
            }
        }
        var incomingAppIDs: [String] = []
        for id in filteredDragged {
            if let item = itemLookup[id] {
                incomingAppIDs.append(contentsOf: item.containedAppIDs)
            }
        }
        guard !incomingAppIDs.isEmpty else { return layout }

        var result = layout
        // 替换或更新目标
        switch target.item {
        case .app(let targetAppID):
            var combined = [targetAppID]
            for aid in incomingAppIDs where !combined.contains(aid) {
                combined.append(aid)
            }
            let folder = Folder(name: name, appIDs: combined, createdAt: now, updatedAt: now)
            result.pages[target.page][target.index] = .folder(folder)

        case .folder(var folder):
            for aid in incomingAppIDs where !folder.appIDs.contains(aid) {
                folder.appIDs.append(aid)
            }
            folder.updatedAt = now
            result.pages[target.page][target.index] = .folder(folder)
        }

        // 从所有页移除被拖拽项（注意不要误删刚更新的目标）
        let updatedTargetID = result.pages[target.page][target.index].id
        for p in result.pages.indices {
            result.pages[p].removeAll { item in
                item.id != updatedTargetID && draggedSet.contains(item.id)
            }
        }

        return normalize(result, capacity: capacity, now: now)
    }

    /// 将多个选中的条目直接合并到一个新建文件夹（放在第一个选中项的原位）
    public static func mergeIntoNewFolder(
        _ layout: Layout,
        itemIDs: [String],
        name: String,
        capacity: Int,
        now: Date = Date()
    ) -> Layout {
        guard itemIDs.count >= 2 else { return layout }
        let first = itemIDs[0]
        let rest = Array(itemIDs.dropFirst())
        return makeFolder(layout, dragged: rest, onto: first, name: name, capacity: capacity, now: now)
    }

    /// 将指定条目追加到已存在的文件夹
    public static func addToFolder(
        _ layout: Layout,
        ids: [String],
        folderID: UUID,
        capacity: Int = 35,
        now: Date = Date()
    ) -> Layout {
        makeFolder(layout, dragged: ids, onto: "folder:\(folderID.uuidString)", name: "", capacity: capacity, now: now)
    }

    /// 将应用从文件夹中移出并放到指定页面的指定位置
    public static func removeFromFolder(
        _ layout: Layout,
        appID: String,
        folderID: UUID,
        toPage targetPage: Int,
        index targetIndex: Int,
        capacity: Int,
        isVisibleIndex: Bool = false,
        now: Date = Date()
    ) -> Layout {
        var result = layout
        var removed = false

        for p in result.pages.indices {
            for i in result.pages[p].indices {
                if case .folder(var folder) = result.pages[p][i], folder.id == folderID {
                    if let pos = folder.appIDs.firstIndex(of: appID) {
                        folder.appIDs.remove(at: pos)
                        folder.updatedAt = now
                        if folder.appIDs.isEmpty {
                            result.pages[p].remove(at: i)
                        } else {
                            result.pages[p][i] = .folder(folder)
                        }
                        removed = true
                    }
                    break
                }
            }
            if removed { break }
        }
        guard removed else { return layout }

        let safePage = max(0, targetPage)
        while result.pages.count <= safePage {
            result.pages.append([])
        }

        let insertIdx: Int
        if isVisibleIndex {
            insertIdx = result.visibleToLayoutIndex(page: safePage, visibleIndex: targetIndex)
        } else {
            insertIdx = min(max(0, targetIndex), result.pages[safePage].count)
        }
        result.pages[safePage].insert(.app(appID), at: insertIdx)

        return normalize(result, capacity: capacity, now: now)
    }

    /// 文件夹内部调整应用顺序
    public static func reorderInsideFolder(
        _ layout: Layout,
        folderID: UUID,
        appID: String,
        toIndex targetIndex: Int,
        visibleIDs: Set<String>? = nil,
        now: Date = Date()
    ) -> Layout {
        var result = layout
        for p in result.pages.indices {
            for i in result.pages[p].indices {
                if case .folder(var folder) = result.pages[p][i], folder.id == folderID {
                    // 隐藏和暂时未加载的应用保留原位，只在可见格位间移动。
                    let slots = folder.appIDs.indices.filter { visibleIDs?.contains(folder.appIDs[$0]) ?? true }
                    var ordered = slots.map { folder.appIDs[$0] }
                    guard let from = ordered.firstIndex(of: appID) else { return layout }
                    let to = min(max(0, targetIndex), ordered.count - 1)
                    guard from != to else { return layout }
                    ordered.remove(at: from)
                    ordered.insert(appID, at: to)
                    for (slot, id) in zip(slots, ordered) { folder.appIDs[slot] = id }
                    folder.updatedAt = now
                    result.pages[p][i] = .folder(folder)
                    result.updatedAt = now
                    return result
                }
            }
        }
        return layout
    }

    /// 重命名文件夹
    public static func renameFolder(
        _ layout: Layout,
        folderID: UUID,
        name: String,
        now: Date = Date()
    ) -> Layout {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return layout }
        var result = layout
        for p in result.pages.indices {
            for i in result.pages[p].indices {
                if case .folder(var folder) = result.pages[p][i], folder.id == folderID {
                    folder.name = trimmed
                    folder.updatedAt = now
                    result.pages[p][i] = .folder(folder)
                    result.updatedAt = now
                    return result
                }
            }
        }
        return layout
    }

    /// 设置文件夹色调
    public static func setFolderColor(
        _ layout: Layout,
        folderID: UUID,
        colorHex: String?,
        now: Date = Date()
    ) -> Layout {
        var result = layout
        for p in result.pages.indices {
            for i in result.pages[p].indices {
                if case .folder(var folder) = result.pages[p][i], folder.id == folderID {
                    folder.colorHex = colorHex
                    folder.updatedAt = now
                    result.pages[p][i] = .folder(folder)
                    result.updatedAt = now
                    return result
                }
            }
        }
        return layout
    }

    /// 解散文件夹：将其中的应用按原顺序插回文件夹原本所在的位置，再进行规范化
    public static func ungroup(
        _ layout: Layout,
        folderID: UUID,
        capacity: Int,
        now: Date = Date()
    ) -> Layout {
        var result = layout
        var found = false
        for p in result.pages.indices {
            if let idx = result.pages[p].firstIndex(where: { $0.folderValue?.id == folderID }),
               case .folder(let folder) = result.pages[p][idx] {
                let replacement = folder.appIDs.map { LayoutItem.app($0) }
                result.pages[p].replaceSubrange(idx...idx, with: replacement)
                found = true
                break
            }
        }
        guard found else { return layout }
        return normalize(result, capacity: capacity, now: now)
    }

    /// 与已安装应用列表对账：
    /// - 移除已卸载/不存在的应用（并清理空文件夹）
    /// - 新应用默认追加到末页，可在已有布局上按系统类别增量归类
    /// - 若非初次建库且 markNewAsBadge 为 true，给新应用打上 isNew 蓝点标记
    public static func reconcile(
        _ layout: Layout,
        installed: [AppRecord],
        capacity: Int,
        markNewAsBadge: Bool = true,
        autoCategorizeNewApps: Bool = false,
        now: Date = Date()
    ) -> Layout {
        let cap = max(1, capacity)
        let installedSet = Set(installed.map(\.id))
        let existingIDs = layout.allReferencedAppIDs()
        let wasEmpty = existingIDs.isEmpty

        var result = layout

        // 移除已卸载应用
        for p in result.pages.indices {
            var nextPage: [LayoutItem] = []
            for item in result.pages[p] {
                switch item {
                case .app(let appID):
                    if installedSet.contains(appID) {
                        nextPage.append(.app(appID))
                    }
                case .folder(var folder):
                    let kept = folder.appIDs.filter { installedSet.contains($0) }
                    if !kept.isEmpty {
                        if kept.count != folder.appIDs.count {
                            folder.appIDs = kept
                            folder.updatedAt = now
                        }
                        nextPage.append(.folder(folder))
                    }
                }
            }
            result.pages[p] = nextPage
        }

        // 只比较本轮新增的路径，避免重复扫描时把用户手动移出的应用再次归类。
        let newApps = installed
            .filter { !existingIDs.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        if !newApps.isEmpty {
            if result.pages.isEmpty {
                result.pages = [[]]
            }
            let categorize = autoCategorizeNewApps && !wasEmpty
            var targets: [String: [(page: Int, slot: Int)]] = [:]
            if categorize {
                for (page, items) in result.pages.enumerated() {
                    for (slot, item) in items.enumerated() {
                        guard case .folder(let folder) = item else { continue }
                        targets[folder.name, default: []].append((page, slot))
                    }
                }
            }
            let lastPage = result.pages.count - 1
            for app in newApps {
                if markNewAsBadge && !wasEmpty {
                    var custom = result.customizations[app.id] ?? AppCustomization(createdAt: now, updatedAt: now)
                    custom.isNew = true
                    custom.newBadgeAddedAt = now
                    custom.updatedAt = now
                    result.customizations[app.id] = custom
                }

                guard categorize, !result.isAppHidden(app.id) else {
                    result.pages[lastPage].append(.app(app.id))
                    continue
                }
                let name = CategoryMapper.chineseName(for: app.category, isSystemApp: app.isSystemApp, groupAppleApps: true)
                let matches = targets[name] ?? []
                if matches.count == 1, let target = matches.first,
                   case .folder(var folder) = result.pages[target.page][target.slot],
                   !result.isItemHidden(.folder(folder)) {
                    folder.appIDs.append(app.id)
                    folder.updatedAt = now
                    result.pages[target.page][target.slot] = .folder(folder)
                } else if matches.isEmpty && name != "其他" {
                    // 同批次的同类应用共用新文件夹。最后统一分页，已有格位不动。
                    let folder = Folder(name: name, appIDs: [app.id], createdAt: now, updatedAt: now)
                    targets[name] = [(lastPage, result.pages[lastPage].count)]
                    result.pages[lastPage].append(.folder(folder))
                } else {
                    // 不猜测重名目标，不让隐藏文件夹重新出现，也不主动新建“其他”。
                    result.pages[lastPage].append(.app(app.id))
                }
            }
        }

        // 已安装的卸载程序也可能带有旧版蓝点。只清标记，保留图标、分类和自定义内容。
        let uninstallers = installed.compactMap { result.isAppNew($0.id) && $0.isUninstaller ? $0.id : nil }
        result = clearNewBadges(result, appIDs: uninstallers + result.expiredBadgeIDs(at: now), now: now)
        return normalize(result, capacity: cap, now: now)
    }

    /// 跨页紧凑整理：按当前整体顺序填补前面页面留下的空位
    public static func compact(_ layout: Layout, capacity: Int, now: Date = Date()) -> Layout {
        let cap = max(1, capacity)
        let normalized = normalize(layout, capacity: cap, now: now)
        let allItems = normalized.pages.flatMap { $0 }

        var newPages: [[LayoutItem]] = [[]]
        var currentVisibleCount = 0

        for item in allItems {
            let isHidden = normalized.isItemHidden(item)
            if !isHidden && currentVisibleCount >= cap {
                newPages.append([])
                currentVisibleCount = 0
            }
            newPages[newPages.count - 1].append(item)
            if !isHidden {
                currentVisibleCount += 1
            }
        }

        var result = normalized
        result.pages = newPages
        return normalize(result, capacity: cap, now: now)
    }

    /// 批量设置应用的隐藏状态
    public static func setHidden(
        _ layout: Layout,
        appIDs: [String],
        hidden: Bool,
        capacity: Int,
        now: Date = Date()
    ) -> Layout {
        var result = layout
        for appID in appIDs {
            var custom = result.customizations[appID] ?? AppCustomization(createdAt: now, updatedAt: now)
            custom.isHidden = hidden
            custom.updatedAt = now
            if custom.isEmpty {
                result.customizations.removeValue(forKey: appID)
            } else {
                result.customizations[appID] = custom
            }
        }
        return normalize(result, capacity: capacity, now: now)
    }

    /// 批量清除新应用标记，保留改名、隐藏状态及自定义图标。
    public static func clearNewBadges(_ layout: Layout, appIDs: [String], now: Date = Date()) -> Layout {
        var result = layout
        for id in appIDs {
            guard var custom = result.customizations[id], custom.isNew else { continue }
            custom.isNew = false
            custom.newBadgeAddedAt = nil
            custom.updatedAt = now
            result.customizations[id] = custom.isEmpty ? nil : custom
            result.updatedAt = now
        }
        return result
    }

    public static func clearNewBadge(_ layout: Layout, appID: String, now: Date = Date()) -> Layout {
        clearNewBadges(layout, appIDs: [appID], now: now)
    }

    /// 设置应用的自定义显示名称
    public static func setCustomName(
        _ layout: Layout,
        appID: String,
        customName: String?,
        now: Date = Date()
    ) -> Layout {
        var result = layout
        let trimmed = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = (trimmed?.isEmpty == true) ? nil : trimmed
        var custom = result.customizations[appID] ?? AppCustomization(createdAt: now, updatedAt: now)
        custom.customName = effective
        custom.updatedAt = now
        if custom.isEmpty {
            result.customizations.removeValue(forKey: appID)
        } else {
            result.customizations[appID] = custom
        }
        result.updatedAt = now
        return result
    }

    /// 设置应用的自定义图标文件名
    public static func setCustomIcon(
        _ layout: Layout,
        appID: String,
        iconFile: String?,
        now: Date = Date()
    ) -> Layout {
        var result = layout
        var custom = result.customizations[appID] ?? AppCustomization(createdAt: now, updatedAt: now)
        custom.customIconFile = iconFile
        custom.updatedAt = now
        if custom.isEmpty {
            result.customizations.removeValue(forKey: appID)
        } else {
            result.customizations[appID] = custom
        }
        result.updatedAt = now
        return result
    }
}
