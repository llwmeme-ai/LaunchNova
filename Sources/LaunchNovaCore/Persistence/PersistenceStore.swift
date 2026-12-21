import Foundation

/// 布局与目录管理持久化服务（JSON 原子写入，默认存放在 ~/Library/Application Support/LaunchNova/）
public final class PersistenceStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let layoutFileURL: URL
    public let usageFileURL: URL
    public let snapshotsDirectory: URL
    public let customIconsDirectory: URL
    public let iconCacheDirectory: URL

    public init(baseDirectory: URL? = nil) {
        let resolvedBase: URL
        if let custom = baseDirectory {
            resolvedBase = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            resolvedBase = appSupport.appendingPathComponent("LaunchNova", isDirectory: true)
        }

        self.baseDirectory = resolvedBase
        self.layoutFileURL = resolvedBase.appendingPathComponent("layout.json")
        self.usageFileURL = resolvedBase.appendingPathComponent("usage.json")
        self.snapshotsDirectory = resolvedBase.appendingPathComponent("Snapshots", isDirectory: true)
        self.customIconsDirectory = resolvedBase.appendingPathComponent("CustomIcons", isDirectory: true)
        self.iconCacheDirectory = resolvedBase.appendingPathComponent("IconCache", isDirectory: true)

        ensureDirectoriesExist()
    }

    /// 确保所需子目录全部就绪
    public func ensureDirectoriesExist() {
        let fm = FileManager.default
        for dir in [baseDirectory, snapshotsDirectory, customIconsDirectory, iconCacheDirectory] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// 读取已持久化的布局（若不存在或损坏返回 nil）
    public func loadLayout() -> Layout? {
        guard FileManager.default.fileExists(atPath: layoutFileURL.path) else { return nil }
        do {
            let data = try Data(contentsOf: layoutFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(Layout.self, from: data)
        } catch {
            return nil
        }
    }

    private let saveLock = NSLock()
    private var validatedExistingFile = false

    /// 首次写入前保全无法解码的旧文件，复制失败时禁止覆盖原件。
    private func protectExistingLayout() throws {
        guard !validatedExistingFile else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: layoutFileURL.path), loadLayout() == nil {
            let original = baseDirectory.appendingPathComponent("layout-unreadable-\(UUID().uuidString).json")
            try fm.copyItem(at: layoutFileURL, to: original)
        }
        validatedExistingFile = true
    }

    /// 原子保存布局到磁盘
    public func saveLayout(_ layout: Layout) throws {
        ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(layout)
        try saveLock.withLock {
            try protectExistingLayout()
            try data.write(to: layoutFileURL, options: .atomic)
        }
    }

    public static func isValidIconName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    /// 解析自定义图标完整 URL
    public func customIconURL(fileName: String) -> URL {
        customIconsDirectory.appendingPathComponent(fileName)
    }
}
