import Foundation

/// 备份文件中携带的偏好快照（使用可编码基本类型，保证跨设备移植稳定）
public struct BackupPreferences: Codable, Equatable, Sendable {
    public var displayMode: DisplayMode
    public var rows: Int
    public var columns: Int
    public var iconSize: Double
    public var labelFontSize: Double
    public var showLabels: Bool
    public var backgroundStyle: BackgroundStyle
    public var blurRadius: Double
    public var dimAmount: Double
    public var showFrequentRow: Bool
    public var sortMode: SortMode
    public var sortDirection: SortDirection
    public var folderPlacement: FolderPlacement
    public var sortInsideFolders: Bool
    public var targetScreen: TargetScreen
    public var idleReturnDelay: IdleReturnDelay
    public var clickEmptyToClose: Bool
    public var showHiddenInSearch: Bool

    public init(
        displayMode: DisplayMode = .fullScreenPaged,
        rows: Int = 5,
        columns: Int = 7,
        iconSize: Double = 96,
        labelFontSize: Double = 13,
        showLabels: Bool = true,
        backgroundStyle: BackgroundStyle = .blurredWallpaper,
        blurRadius: Double = 48,
        dimAmount: Double = 0.25,
        showFrequentRow: Bool = false,
        sortMode: SortMode = .custom,
        sortDirection: SortDirection = .ascending,
        folderPlacement: FolderPlacement = .beforeApps,
        sortInsideFolders: Bool = true,
        targetScreen: TargetScreen = .cursor,
        idleReturnDelay: IdleReturnDelay = .thirtySeconds,
        clickEmptyToClose: Bool = true,
        showHiddenInSearch: Bool = false
    ) {
        self.displayMode = displayMode
        self.rows = rows
        self.columns = columns
        self.iconSize = iconSize
        self.labelFontSize = labelFontSize
        self.showLabels = showLabels
        self.backgroundStyle = backgroundStyle
        self.blurRadius = blurRadius
        self.dimAmount = dimAmount
        self.showFrequentRow = showFrequentRow
        self.sortMode = sortMode
        self.sortDirection = sortDirection
        self.folderPlacement = folderPlacement
        self.sortInsideFolders = sortInsideFolders
        self.targetScreen = targetScreen
        self.idleReturnDelay = idleReturnDelay
        self.clickEmptyToClose = clickEmptyToClose
        self.showHiddenInSearch = showHiddenInSearch
    }
}

/// `.lnova` 备份文件结构
public struct LaunchNovaBackup: Codable, Equatable, Sendable {
    public var format: String
    public var version: Int
    public var exportedAt: Date
    public var layout: Layout
    public var preferences: BackupPreferences?

    public init(
        format: String = "lnova",
        version: Int = 1,
        exportedAt: Date = Date(),
        layout: Layout,
        preferences: BackupPreferences? = nil
    ) {
        self.format = format
        self.version = version
        self.exportedAt = exportedAt
        self.layout = layout
        self.preferences = preferences
    }
}

public enum BackupCodecError: Error, LocalizedError, Equatable {
    case invalidFormat(String)
    case unsupportedVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidFormat(let f):
            return "无效的备份文件格式：\(f)"
        case .unsupportedVersion(let v):
            return "不支持的备份版本：\(v)"
        }
    }
}

/// `.lnova` 备份文件编解码器
public enum BackupCodec {
    public static let currentFormat = "lnova"
    public static let currentVersion = 1

    public static func encode(_ backup: LaunchNovaBackup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(backup)
    }

    public static func decode(_ data: Data) throws -> LaunchNovaBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(LaunchNovaBackup.self, from: data)
        guard backup.format == currentFormat else {
            throw BackupCodecError.invalidFormat(backup.format)
        }
        guard backup.version <= currentVersion else {
            throw BackupCodecError.unsupportedVersion(backup.version)
        }
        return backup
    }
}
