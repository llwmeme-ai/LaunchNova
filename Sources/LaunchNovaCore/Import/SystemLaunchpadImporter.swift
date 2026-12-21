import Foundation
import Darwin

/// 导入结果统计摘要
public struct LayoutImportSummary: Equatable, Sendable {
    public let sourceName: String
    public let importedAppCount: Int
    public let importedFolderCount: Int
    public let pageCount: Int
    public let folderNames: [String]
    public let layout: Layout

    public init(
        sourceName: String,
        importedAppCount: Int,
        importedFolderCount: Int,
        pageCount: Int,
        folderNames: [String],
        layout: Layout
    ) {
        self.sourceName = sourceName
        self.importedAppCount = importedAppCount
        self.importedFolderCount = importedFolderCount
        self.pageCount = pageCount
        self.folderNames = folderNames
        self.layout = layout
    }
}

/// 从 macOS 系统旧启动台数据库（com.apple.dock.launchpad/db/db）只读导入布局
public enum SystemLaunchpadImporter {

    /// 获取系统启动台数据库默认路径（DARWIN_USER_DIR + com.apple.dock.launchpad/db/db）
    public static func defaultDatabaseURL() -> URL? {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let len = confstr(_CS_DARWIN_USER_DIR, &buf, buf.count)
        guard len > 0 else { return nil }
        let userDir = String(cString: buf)
        return URL(fileURLWithPath: userDir).appendingPathComponent("com.apple.dock.launchpad/db/db")
    }

    /// 检测是否存在系统启动台数据库
    public static func isAvailable() -> Bool {
        guard let url = defaultDatabaseURL() else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 执行只读导入
    /// 数据库结构（已核实）：
    /// - items: type 1=根(rowid=1为主启动台), type 3=页面, type 2=文件夹, type 4=应用
    /// - apps: item_id, title, bundleid
    /// - groups: item_id, title
    public static func importLayout(
        from databaseURL: URL? = defaultDatabaseURL(),
        installedApps: [AppRecord],
        capacity: Int,
        now: Date = Date()
    ) throws -> LayoutImportSummary {
        guard let url = databaseURL else {
            throw SQLiteReaderError.fileNotFound("系统启动台数据库路径不可用")
        }

        let reader = try SQLiteReader(copyingDatabaseAt: url)

        struct ItemRow {
            let rowid: Int
            let type: Int
            let parentID: Int
            let ordering: Int
        }

        var items: [ItemRow] = []
        try reader.query("SELECT rowid, type, parent_id, ordering FROM items ORDER BY parent_id ASC, ordering ASC, rowid ASC") { stmt in
            items.append(ItemRow(
                rowid: SQLiteReader.intColumn(stmt, index: 0),
                type: SQLiteReader.intColumn(stmt, index: 1),
                parentID: SQLiteReader.intColumn(stmt, index: 2),
                ordering: SQLiteReader.intColumn(stmt, index: 3)
            ))
        }

        var appInfoByRowID: [Int: (title: String, bundleID: String)] = [:]
        try reader.query("SELECT item_id, IFNULL(title, ''), IFNULL(bundleid, '') FROM apps") { stmt in
            let id = SQLiteReader.intColumn(stmt, index: 0)
            let title = SQLiteReader.stringColumn(stmt, index: 1) ?? ""
            let bid = SQLiteReader.stringColumn(stmt, index: 2) ?? ""
            appInfoByRowID[id] = (title, bid)
        }

        var groupTitleByRowID: [Int: String] = [:]
        try reader.query("SELECT item_id, IFNULL(title, '') FROM groups") { stmt in
            let id = SQLiteReader.intColumn(stmt, index: 0)
            let title = SQLiteReader.stringColumn(stmt, index: 1) ?? ""
            groupTitleByRowID[id] = title
        }

        // 建立本机应用索引
        var byBundleID: [String: AppRecord] = [:]
        var byName: [String: AppRecord] = [:]
        for app in installedApps {
            if let bid = app.bundleID, byBundleID[bid] == nil { byBundleID[bid] = app }
            if byName[app.name] == nil { byName[app.name] = app }
            if let en = app.englishName, byName[en] == nil { byName[en] = app }
        }

        func resolveApp(itemID: Int) -> AppRecord? {
            guard let info = appInfoByRowID[itemID] else { return nil }
            if !info.bundleID.isEmpty, let matched = byBundleID[info.bundleID] {
                return matched
            }
            if !info.title.isEmpty, let matched = byName[info.title] {
                return matched
            }
            return nil
        }

        // 按 parent_id 分组索引
        let childrenByParent = Dictionary(grouping: items, by: \.parentID)

        // 主启动台根通常是 type=1 且 rowid 最小的节点（rowid=1）
        let rootID = items.first(where: { $0.type == 1 })?.rowid ?? 1
        let rootPages = (childrenByParent[rootID] ?? []).filter { $0.type == 3 }

        var pages: [[LayoutItem]] = []
        var matchedAppCount = 0
        var folderNames: [String] = []

        for pageRow in rootPages {
            let pageChildren = childrenByParent[pageRow.rowid] ?? []
            var pageItems: [LayoutItem] = []

            for child in pageChildren {
                if child.type == 4 {
                    if let app = resolveApp(itemID: child.rowid) {
                        pageItems.append(.app(app.id))
                        matchedAppCount += 1
                    }
                } else if child.type == 2 {
                    // 文件夹下面通常挂着若干 type=3 的子页，再挂 type=4 的应用；也兼容直接挂 type=4 的情况
                    var folderAppIDs: [String] = []
                    let folderChildren = childrenByParent[child.rowid] ?? []
                    for fc in folderChildren {
                        if fc.type == 3 {
                            for appRow in (childrenByParent[fc.rowid] ?? []) where appRow.type == 4 {
                                if let app = resolveApp(itemID: appRow.rowid) {
                                    folderAppIDs.append(app.id)
                                    matchedAppCount += 1
                                }
                            }
                        } else if fc.type == 4 {
                            if let app = resolveApp(itemID: fc.rowid) {
                                folderAppIDs.append(app.id)
                                matchedAppCount += 1
                            }
                        }
                    }

                    if !folderAppIDs.isEmpty {
                        let rawTitle = (groupTitleByRowID[child.rowid] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let title = rawTitle.isEmpty ? "未命名文件夹" : rawTitle
                        let folder = Folder(name: title, appIDs: folderAppIDs, createdAt: now, updatedAt: now)
                        pageItems.append(.folder(folder))
                        folderNames.append(title)
                    }
                }
            }

            if !pageItems.isEmpty {
                pages.append(pageItems)
            }
        }

        let initial = Layout(schemaVersion: 1, pages: pages.isEmpty ? [[]] : pages, updatedAt: now)
        let reconciled = LayoutEngine.reconcile(
            initial,
            installed: installedApps,
            capacity: capacity,
            markNewAsBadge: false,
            now: now
        )

        return LayoutImportSummary(
            sourceName: "系统启动台",
            importedAppCount: matchedAppCount,
            importedFolderCount: folderNames.count,
            pageCount: reconciled.pages.count,
            folderNames: folderNames,
            layout: reconciled
        )
    }
}
