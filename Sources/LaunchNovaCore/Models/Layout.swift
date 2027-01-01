import Foundation

/// 启动台完整布局状态（自定义排序的真相来源）
public struct Layout: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var pages: [[LayoutItem]]
    public var customizations: [String: AppCustomization]
    public var updatedAt: Date

    public init(
        schemaVersion: Int = 1,
        pages: [[LayoutItem]] = [[]],
        customizations: [String: AppCustomization] = [:],
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.pages = pages.isEmpty ? [[]] : pages
        self.customizations = customizations
        self.updatedAt = updatedAt
    }

    /// 判断某个应用是否被隐藏
    public func isAppHidden(_ appID: String) -> Bool {
        customizations[appID]?.isHidden == true
    }

    /// 判断某个应用是否带“新安装”标记
    public func isAppNew(_ appID: String) -> Bool {
        customizations[appID]?.isNew == true
    }

    public func expiredBadgeIDs(at now: Date) -> [String] {
        customizations.compactMap { id, custom in
            guard let expiry = custom.newBadgeExpiresAt, expiry <= now else { return nil }
            return id
        }
    }

    /// 判断某个布局条目是否应当被隐藏
    /// - 单个应用：按应用自身隐藏标记判断
    /// - 文件夹：仅当文件夹内所有应用都被隐藏（且非空）时隐藏
    public func isItemHidden(_ item: LayoutItem) -> Bool {
        switch item {
        case .app(let appID):
            return isAppHidden(appID)
        case .folder(let folder):
            guard !folder.appIDs.isEmpty else { return true }
            return folder.appIDs.allSatisfy { isAppHidden($0) }
        }
    }

    /// 获取文件夹内可见的应用 ID 列表
    public func visibleAppIDs(in folder: Folder) -> [String] {
        folder.appIDs.filter { !isAppHidden($0) }
    }

    /// 获取某一页的可见条目列表（文件夹内部也会过滤掉已隐藏应用，用于展示）
    public func visibleItems(onPage pageIndex: Int) -> [LayoutItem] {
        guard pages.indices.contains(pageIndex) else { return [] }
        return pages[pageIndex].compactMap { item -> LayoutItem? in
            guard !isItemHidden(item) else { return nil }
            switch item {
            case .app:
                return item
            case .folder(var folder):
                folder.appIDs = visibleAppIDs(in: folder)
                return .folder(folder)
            }
        }
    }

    /// 将指定页的“可见索引”映射回底层真实数组的“布局索引”
    /// - 如果 visibleIndex 超出可见条目数量，则返回该页末尾索引（pages[pageIndex].count）
    public func visibleToLayoutIndex(page pageIndex: Int, visibleIndex: Int) -> Int {
        guard pages.indices.contains(pageIndex) else { return 0 }
        let clampedVisible = max(0, visibleIndex)
        var seenVisible = 0
        for (rawIndex, item) in pages[pageIndex].enumerated() {
            if !isItemHidden(item) {
                if seenVisible == clampedVisible {
                    return rawIndex
                }
                seenVisible += 1
            }
        }
        return pages[pageIndex].count
    }

    /// 将指定页的底层真实“布局索引”映射为“可见索引”（若该条目隐藏则返回 nil）
    public func layoutToVisibleIndex(page pageIndex: Int, layoutIndex: Int) -> Int? {
        guard pages.indices.contains(pageIndex),
              pages[pageIndex].indices.contains(layoutIndex) else {
            return nil
        }
        if isItemHidden(pages[pageIndex][layoutIndex]) {
            return nil
        }
        var visibleCount = 0
        for i in 0..<layoutIndex {
            if !isItemHidden(pages[pageIndex][i]) {
                visibleCount += 1
            }
        }
        return visibleCount
    }

    /// 获取应用最终显示名称（优先用户自定义名）
    public func displayName(for app: AppRecord) -> String {
        if let custom = customizations[app.id]?.customName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return app.name
    }

    /// 收集当前布局中引用的所有应用 ID
    public func allReferencedAppIDs() -> Set<String> {
        var result = Set<String>()
        for page in pages {
            for item in page {
                for id in item.containedAppIDs {
                    result.insert(id)
                }
            }
        }
        return result
    }

    /// 查找某个文件夹的当前定义
    public func folder(withID id: UUID) -> Folder? {
        for page in pages {
            for item in page {
                if case .folder(let folder) = item, folder.id == id {
                    return folder
                }
            }
        }
        return nil
    }
}
