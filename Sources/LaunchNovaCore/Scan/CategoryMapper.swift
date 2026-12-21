import Foundation

/// 智能分类预览中的单个建议文件夹
public struct SmartFolderPreview: Equatable, Identifiable, Sendable {
    public let name: String
    public let appIDs: [String]
    public var id: String { name }

    public init(name: String, appIDs: [String]) {
        self.name = name
        self.appIDs = appIDs
    }
}

/// 将 macOS LSApplicationCategoryType 映射为优雅统一的中文分类名，并支持一键智能分类
public enum CategoryMapper {

    /// 分类中文展示排序（用于让智能整理后的文件夹排列符合常见直觉）
    public static let preferredCategoryOrder: [String] = [
        "开发工具",
        "效率",
        "社交",
        "实用工具",
        "图形与设计",
        "摄影",
        "视频",
        "音乐",
        "娱乐",
        "游戏",
        "商务",
        "教育",
        "财务",
        "生活",
        "新闻",
        "参考",
        "旅行",
        "天气",
        "健康与健身",
        "系统应用",
        "其他"
    ]

    /// 将 Apple 分类标识映射为中文名称
    public static func chineseName(for categoryType: String?, isSystemApp: Bool = false, groupAppleApps: Bool = false) -> String {
        if groupAppleApps && isSystemApp {
            return "系统应用"
        }

        guard let raw = categoryType?.lowercased(), !raw.isEmpty else {
            return isSystemApp ? "系统应用" : "其他"
        }

        if raw.contains("games") {
            return "游戏"
        }

        switch raw {
        case "public.app-category.developer-tools":
            return "开发工具"
        case "public.app-category.productivity":
            return "效率"
        case "public.app-category.social-networking":
            return "社交"
        case "public.app-category.utilities":
            return "实用工具"
        case "public.app-category.graphics-design":
            return "图形与设计"
        case "public.app-category.photography":
            return "摄影"
        case "public.app-category.video":
            return "视频"
        case "public.app-category.music":
            return "音乐"
        case "public.app-category.entertainment":
            return "娱乐"
        case "public.app-category.business":
            return "商务"
        case "public.app-category.education":
            return "教育"
        case "public.app-category.finance":
            return "财务"
        case "public.app-category.lifestyle", "public.app-category.food-and-drink":
            return "生活"
        case "public.app-category.news":
            return "新闻"
        case "public.app-category.reference", "public.app-category.books", "public.app-category.dictionaries":
            return "参考"
        case "public.app-category.travel":
            return "旅行"
        case "public.app-category.weather":
            return "天气"
        case "public.app-category.healthcare-fitness", "public.app-category.medical", "public.app-category.sports":
            return "健康与健身"
        default:
            return isSystemApp ? "系统应用" : "其他"
        }
    }

    /// 生成智能分类预览：将应用按中文分类聚合成文件夹
    public static func previewSmartFolders(
        apps: [AppRecord],
        customizations: [String: AppCustomization] = [:],
        groupAppleApps: Bool = true
    ) -> [SmartFolderPreview] {
        var buckets: [String: [AppRecord]] = [:]
        for app in apps {
            let categoryName = chineseName(
                for: app.category,
                isSystemApp: app.isSystemApp,
                groupAppleApps: groupAppleApps
            )
            buckets[categoryName, default: []].append(app)
        }

        let orderIndex = Dictionary(uniqueKeysWithValues: preferredCategoryOrder.enumerated().map { ($1, $0) })

        return buckets
            .sorted { lhs, rhs in
                let li = orderIndex[lhs.key] ?? Int.max
                let ri = orderIndex[rhs.key] ?? Int.max
                if li != ri { return li < ri }
                return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
            }
            .map { (name, items) in
                let sortedIDs = items
                    .sorted { a, b in
                        let nameA = customizations[a.id]?.customName ?? a.name
                        let nameB = customizations[b.id]?.customName ?? b.name
                        return nameA.localizedStandardCompare(nameB) == .orderedAscending
                    }
                    .map(\.id)
                return SmartFolderPreview(name: name, appIDs: sortedIDs)
            }
    }

    /// 基于智能分类预览构造新的 Layout（保留原有用户自定义名、图标与隐藏状态）
    public static func applySmartFolders(
        previews: [SmartFolderPreview],
        existingLayout: Layout,
        capacity: Int,
        now: Date = Date()
    ) -> Layout {
        let items: [LayoutItem] = previews.compactMap { preview in
            guard !preview.appIDs.isEmpty else { return nil }
            let folder = Folder(name: preview.name, appIDs: preview.appIDs, createdAt: now, updatedAt: now)
            return .folder(folder)
        }

        let newLayout = Layout(
            schemaVersion: existingLayout.schemaVersion,
            pages: [items],
            customizations: existingLayout.customizations,
            updatedAt: now
        )
        return LayoutEngine.normalize(newLayout, capacity: capacity, now: now)
    }
}
