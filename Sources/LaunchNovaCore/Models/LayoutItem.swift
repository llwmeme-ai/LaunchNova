import Foundation

/// 启动台文件夹模型
public struct Folder: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var appIDs: [String]
    public var colorHex: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        appIDs: [String],
        colorHex: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.appIDs = appIDs
        self.colorHex = colorHex
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 页面网格中的单个条目（应用或文件夹）
public enum LayoutItem: Codable, Identifiable, Hashable, Sendable {
    case app(String)
    case folder(Folder)

    /// 供 SwiftUI 列表 diff 使用的稳定唯一标识
    public var id: String {
        switch self {
        case .app(let appID):
            return "app:\(appID)"
        case .folder(let folder):
            return "folder:\(folder.id.uuidString)"
        }
    }

    public var appIDValue: String? {
        if case .app(let id) = self { return id }
        return nil
    }

    public var folderValue: Folder? {
        if case .folder(let folder) = self { return folder }
        return nil
    }

    /// 该条目包含的所有应用 ID
    public var containedAppIDs: [String] {
        switch self {
        case .app(let id):
            return [id]
        case .folder(let folder):
            return folder.appIDs
        }
    }
}
