import Foundation

/// 卸载残留类别枚举
public enum LeftoverCategory: String, CaseIterable, Codable, Sendable {
    case application = "应用程序"
    case applicationSupport = "支持文件"
    case caches = "缓存"
    case containers = "沙盒容器"
    case groupContainers = "共享容器"
    case preferences = "偏好设置"
    case savedState = "保存状态"
    case webKit = "WebKit 数据"
    case logs = "日志"
    case launchItems = "启动项"
    case scripts = "应用脚本"
}

/// 单个待卸载文件/目录条目
public struct LeftoverItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let path: String
    public let category: LeftoverCategory
    public let sizeBytes: Int64
    public let requiresAdmin: Bool

    public init(path: String, category: LeftoverCategory, sizeBytes: Int64, requiresAdmin: Bool) {
        self.id = path
        self.path = path
        self.category = category
        self.sizeBytes = sizeBytes
        self.requiresAdmin = requiresAdmin
    }
}

/// 卸载扫描完整报告
public struct LeftoverScanReport: Sendable {
    public let app: AppRecord
    public let items: [LeftoverItem]
    public let containersAccessDenied: Bool

    public var totalSizeBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }
}

/// 应用卸载残留扫描器（全部仅扫描并交由卸载器移到废纸篓，绝不执行真删除）
public enum LeftoverScanner {

    /// 扫描指定应用本体及其所有常见残留位置
    public static func scan(
        app: AppRecord,
        homeDirectory: String = NSHomeDirectory(),
        systemLibraryDirectory: String = "/Library"
    ) -> LeftoverScanReport {
        // 拒绝扫描系统受保护应用
        guard !app.isSystemApp else {
            return LeftoverScanReport(app: app, items: [], containersAccessDenied: false)
        }

        let fm = FileManager.default
        let userLib = (homeDirectory as NSString).appendingPathComponent("Library")
        var seen = Set<String>()
        var found: [LeftoverItem] = []

        func appendIfExists(_ rawPath: String, category: LeftoverCategory) {
            let normalized = AppRecord.normalizePath(rawPath)
            guard fm.fileExists(atPath: normalized), seen.insert(normalized).inserted else { return }
            let size = directoryOrFileSize(atPath: normalized)
            let parent = (normalized as NSString).deletingLastPathComponent
            let writable = fm.isWritableFile(atPath: normalized) && fm.isWritableFile(atPath: parent)
            found.append(LeftoverItem(path: normalized, category: category, sizeBytes: size, requiresAdmin: !writable))
        }

        // 1. 应用本体
        appendIfExists(app.path, category: .application)

        // 构建匹配关键词（Bundle ID、应用名、英文名）
        let bid = app.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bidLower = bid.lowercased()
        let appStem = URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent
        let candidateNames = Array(Set([bid, app.name, app.englishName ?? "", appStem].filter { $0.count >= 2 }))

        // 2. 精确子路径匹配
        for name in candidateNames {
            appendIfExists("\(userLib)/Application Support/\(name)", category: .applicationSupport)
            appendIfExists("\(userLib)/Logs/\(name)", category: .logs)
        }

        if !bid.isEmpty {
            appendIfExists("\(userLib)/Caches/\(bid)", category: .caches)
            appendIfExists("\(userLib)/Containers/\(bid)", category: .containers)
            appendIfExists("\(userLib)/Preferences/\(bid).plist", category: .preferences)
            appendIfExists("\(userLib)/Saved Application State/\(bid).savedState", category: .savedState)
            appendIfExists("\(userLib)/WebKit/\(bid)", category: .webKit)
            appendIfExists("\(userLib)/HTTPStorages/\(bid)", category: .caches)
            appendIfExists("\(userLib)/HTTPStorages/\(bid).binarycookies", category: .caches)
            appendIfExists("\(userLib)/Cookies/\(bid).binarycookies", category: .caches)
            appendIfExists("\(userLib)/Application Scripts/\(bid)", category: .scripts)

            // 3. 前缀/包含扫描（ByHost / Group Containers / LaunchAgents / LaunchDaemons）
            scanMatchingChildren(in: "\(userLib)/Preferences/ByHost", category: .preferences) { name in
                name.lowercased().hasPrefix(bidLower + ".")
            }

            // Group Containers：匹配包含 bid 或去掉团队前缀后的子串
            let bidParts = bidLower.split(separator: ".")
            let suffixToken = bidParts.count >= 2 ? bidParts.suffix(2).joined(separator: ".") : bidLower
            scanMatchingChildren(in: "\(userLib)/Group Containers", category: .groupContainers) { name in
                let lower = name.lowercased()
                return lower.contains(bidLower) || (!suffixToken.isEmpty && suffixToken.count >= 5 && lower.contains(suffixToken))
            }

            scanMatchingChildren(in: "\(userLib)/LaunchAgents", category: .launchItems) { name in
                name.lowercased().contains(bidLower)
            }
            scanMatchingChildren(in: "\(systemLibraryDirectory)/LaunchAgents", category: .launchItems) { name in
                name.lowercased().contains(bidLower)
            }
            scanMatchingChildren(in: "\(systemLibraryDirectory)/LaunchDaemons", category: .launchItems) { name in
                name.lowercased().contains(bidLower)
            }
        }

        func scanMatchingChildren(in dir: String, category: LeftoverCategory, predicate: (String) -> Bool) {
            guard let children = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for child in children where predicate(child) {
                appendIfExists((dir as NSString).appendingPathComponent(child), category: category)
            }
        }

        // 检查 ~/Library/Containers 是否因未授完全磁盘访问权限而无法枚举
        let containersDir = "\(userLib)/Containers"
        let containersDenied: Bool
        if fm.fileExists(atPath: containersDir) {
            containersDenied = (try? fm.contentsOfDirectory(atPath: containersDir)) == nil
        } else {
            containersDenied = false
        }

        return LeftoverScanReport(
            app: app,
            items: found,
            containersAccessDenied: containersDenied
        )
    }

    /// 递归计算文件或目录的实际磁盘占用（字节）
    public static func directoryOrFileSize(atPath path: String) -> Int64 {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let values = try? url.resourceValues(forKeys: keys)
            return Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }

        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator {
                if let values = try? fileURL.resourceValues(forKeys: keys), values.isRegularFile == true {
                    total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
                }
            }
        }
        return total
    }
}
