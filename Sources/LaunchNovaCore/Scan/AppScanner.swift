import Foundation

/// macOS 已安装应用扫描器（仅读取标准应用目录，无需完全磁盘访问权限）
public enum AppScanner {

    /// 默认扫描的应用目录列表
    public static func defaultScanDirectories(homeDirectory: String = NSHomeDirectory()) -> [String] {
        [
            "/Applications",
            "/Applications/Utilities",
            "/System/Applications",
            "/System/Applications/Utilities",
            "/System/Cryptexes/App/System/Applications",
            (homeDirectory as NSString).appendingPathComponent("Applications")
        ]
    }

    /// 后台线程异步扫描所有已安装应用
    public static func scanAsync(
        customDirectories: [String] = [],
        excludedBundleIDs: Set<String> = ["com.llw.LaunchNova"]
    ) async -> [AppRecord] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let dirs = defaultScanDirectories() + customDirectories
                let apps = scan(directories: dirs, excludedBundleIDs: excludedBundleIDs)
                continuation.resume(returning: apps)
            }
        }
    }

    /// 同步扫描给定目录列表：
    /// - 对目录中的 `.app` 直接解析
    /// - 对非 `.app` 的普通子文件夹最多向下递归 1 层（例如 `/Applications/Adobe xxx/`）
    /// - 绝不进入 `.app` 包内部
    /// - 排除 `LSBackgroundOnly=true` 与自身
    /// - 按标准化路径去重
    public static func scan(
        directories: [String],
        excludedBundleIDs: Set<String> = ["com.llw.LaunchNova"]
    ) -> [AppRecord] {
        let fm = FileManager.default
        var seenPaths = Set<String>()
        var results: [AppRecord] = []

        for rawDir in directories {
            let expanded = (rawDir as NSString).expandingTildeInPath
            let dirURL = URL(fileURLWithPath: expanded).standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            scanDirectory(
                dirURL,
                remainingDepth: 1,
                fm: fm,
                excludedBundleIDs: excludedBundleIDs,
                seenPaths: &seenPaths,
                results: &results
            )
        }

        return results.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func scanDirectory(
        _ dirURL: URL,
        remainingDepth: Int,
        fm: FileManager,
        excludedBundleIDs: Set<String>,
        seenPaths: inout Set<String>,
        results: inout [AppRecord]
    ) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .addedToDirectoryDateKey, .creationDateKey]
        guard let children = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for child in children {
            let ext = child.pathExtension.lowercased()
            if ext == "app" {
                let normalized = AppRecord.normalizePath(child.path)
                guard seenPaths.insert(normalized).inserted else { continue }
                if let record = parseAppBundle(at: child, normalizedPath: normalized, fm: fm, excludedBundleIDs: excludedBundleIDs) {
                    results.append(record)
                }
            } else if remainingDepth > 0 {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                if values?.isDirectory == true && values?.isPackage != true {
                    scanDirectory(
                        child,
                        remainingDepth: remainingDepth - 1,
                        fm: fm,
                        excludedBundleIDs: excludedBundleIDs,
                        seenPaths: &seenPaths,
                        results: &results
                    )
                }
            }
        }
    }

    /// 解析单个 .app 包的 Info.plist 与文件系统元数据
    public static func parseAppBundle(
        at url: URL,
        normalizedPath: String? = nil,
        fm: FileManager = .default,
        excludedBundleIDs: Set<String> = ["com.llw.LaunchNova"]
    ) -> AppRecord? {
        let resolvedPath = normalizedPath ?? AppRecord.normalizePath(url.path)
        let infoPlistURL = url.appendingPathComponent("Contents/Info.plist")

        var plist: [String: Any] = [:]
        if let data = try? Data(contentsOf: infoPlistURL),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            plist = dict
        }

        // 排除纯后台应用
        if let bgOnly = plist["LSBackgroundOnly"] as? Bool, bgOnly {
            return nil
        }
        if let bgStr = plist["LSBackgroundOnly"] as? String, bgStr == "1" || bgStr.lowercased() == "true" {
            return nil
        }

        let bundleID = plist["CFBundleIdentifier"] as? String
        if let bid = bundleID, excludedBundleIDs.contains(bid) {
            return nil
        }

        // 本地化显示名（优先 FileManager.displayName，会自动处理 .app 后缀与中文 InfoPlist.strings）
        var displayName = fm.displayName(atPath: resolvedPath)
        if displayName.lowercased().hasSuffix(".app") {
            displayName = String(displayName.dropLast(4))
        }
        if displayName.isEmpty {
            displayName = (plist["CFBundleDisplayName"] as? String)
                ?? (plist["CFBundleName"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
        }

        let englishName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent

        let category = plist["LSApplicationCategoryType"] as? String
        let version = (plist["CFBundleShortVersionString"] as? String)
            ?? (plist["CFBundleVersion"] as? String)

        let resourceValues = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
        let dateAdded = resourceValues?.addedToDirectoryDate ?? resourceValues?.creationDate

        var record = AppRecord(
            id: resolvedPath,
            bundleID: bundleID,
            path: resolvedPath,
            name: displayName,
            englishName: englishName,
            category: category,
            version: version,
            dateAdded: dateAdded,
            isSystemApp: resolvedPath.hasPrefix("/System/")
        )
        record.iconSource = AppIconSource(bundle: url, info: plist, fm: fm)
        return record
    }
}
