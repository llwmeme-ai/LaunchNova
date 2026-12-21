import Foundation

/// 布局历史快照元信息
public struct LayoutSnapshotInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let fileURL: URL
    public let reason: String
    public let createdAt: Date

    public init(id: String, fileURL: URL, reason: String, createdAt: Date) {
        self.id = id
        self.fileURL = fileURL
        self.reason = reason
        self.createdAt = createdAt
    }
}

/// 布局快照管理器：在导入、智能整理、重置等高影响操作前自动留存快照，最多保留 30 份
public final class SnapshotStore: @unchecked Sendable {
    private let directory: URL
    private let maxSnapshots: Int

    private struct SnapshotEnvelope: Codable {
        let reason: String
        let createdAt: Date
        // 旧快照只记录到秒，新快照补充精确时间以便在同一秒内正确排序。
        let timestamp: TimeInterval?
        let layout: Layout
    }

    public init(directory: URL, maxSnapshots: Int = 30) {
        self.directory = directory
        self.maxSnapshots = max(1, maxSnapshots)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 保存一份带原因的布局快照，并按数量上限清理最旧记录
    @discardableResult
    public func createSnapshot(layout: Layout, reason: String, at date: Date = Date()) throws -> LayoutSnapshotInfo {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = formatter.string(from: date)
        let safeReason = sanitizeFilename(reason)
        let fileName = "\(stamp)-\(UUID().uuidString)-\(safeReason).json"
        let fileURL = directory.appendingPathComponent(fileName)

        let envelope = SnapshotEnvelope(reason: reason, createdAt: date, timestamp: date.timeIntervalSince1970, layout: layout)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(envelope)
        try data.write(to: fileURL, options: .atomic)

        pruneOldSnapshots()

        return LayoutSnapshotInfo(id: fileName, fileURL: fileURL, reason: reason, createdAt: date)
    }

    /// 列出全部快照（按时间降序，最新在前）
    public func listSnapshots() -> [LayoutSnapshotInfo] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var items: [LayoutSnapshotInfo] = []
        for url in files where url.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: url),
               let env = try? decoder.decode(SnapshotEnvelope.self, from: data) {
                items.append(LayoutSnapshotInfo(
                    id: url.lastPathComponent,
                    fileURL: url,
                    reason: env.reason,
                    createdAt: env.timestamp.map(Date.init(timeIntervalSince1970:)) ?? env.createdAt
                ))
            }
        }
        return items.sorted {
            $0.createdAt == $1.createdAt ? $0.id > $1.id : $0.createdAt > $1.createdAt
        }
    }

    /// 加载指定快照内的 Layout
    public func loadSnapshot(at url: URL) throws -> Layout {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let env = try decoder.decode(SnapshotEnvelope.self, from: data)
        return env.layout
    }

    /// 删除指定快照
    public func deleteSnapshot(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    private func pruneOldSnapshots() {
        let all = listSnapshots()
        guard all.count > maxSnapshots else { return }
        for old in all.dropFirst(maxSnapshots) {
            try? FileManager.default.removeItem(at: old.fileURL)
        }
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = raw
            .components(separatedBy: forbidden)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "快照" : cleaned
    }
}
