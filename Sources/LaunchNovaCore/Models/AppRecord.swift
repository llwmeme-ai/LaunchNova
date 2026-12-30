import Foundation

/// 一个已安装的 macOS 应用记录（以标准化后的 .app 绝对路径作为稳定 ID）
public struct AppRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var bundleID: String?
    public var path: String
    public var name: String
    public var englishName: String?
    public var category: String?
    public var version: String?
    public var dateAdded: Date?
    public var isSystemApp: Bool
    /// 扫描时采集的图标来源。路径仍是布局、文件夹和使用记录的稳定标识。
    public internal(set) var iconSource: AppIconSource?

    public init(
        id: String? = nil,
        bundleID: String? = nil,
        path: String,
        name: String,
        englishName: String? = nil,
        category: String? = nil,
        version: String? = nil,
        dateAdded: Date? = nil,
        isSystemApp: Bool? = nil
    ) {
        let normalizedPath = Self.normalizePath(path)
        self.id = id ?? normalizedPath
        self.bundleID = bundleID
        self.path = normalizedPath
        self.name = name
        self.englishName = englishName
        self.category = category
        self.version = version
        self.dateAdded = dateAdded
        self.isSystemApp = isSystemApp ?? normalizedPath.hasPrefix("/System/")
    }

    /// 标准化路径（去掉末尾多余斜杠、解析相对段）
    public static func normalizePath(_ rawPath: String) -> String {
        let url = URL(fileURLWithPath: rawPath).standardizedFileURL
        var p = url.path
        while p.count > 1 && p.hasSuffix("/") {
            p.removeLast()
        }
        return p
    }
}

/// 用户对单个应用的个性化覆盖（与扫描结果分离，确保扫描刷新不会覆盖用户设置）
public struct AppCustomization: Codable, Hashable, Sendable {
    public var customName: String?
    public var customIconFile: String?
    public var isHidden: Bool
    public var isNew: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        customName: String? = nil,
        customIconFile: String? = nil,
        isHidden: Bool = false,
        isNew: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.customName = customName
        self.customIconFile = customIconFile
        self.isHidden = isHidden
        self.isNew = isNew
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 是否有任何非默认自定义内容
    public var isEmpty: Bool {
        (customName == nil || customName?.isEmpty == true)
            && customIconFile == nil
            && !isHidden
            && !isNew
    }
}
