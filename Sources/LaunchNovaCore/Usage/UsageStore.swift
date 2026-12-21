import Foundation
import CoreServices

/// 单个应用的运行使用统计记录
public struct AppUsageRecord: Codable, Equatable, Sendable {
    public var appID: String
    public var launchCount: Int
    public var lastUsedDate: Date?
    public var dateAdded: Date?

    public init(
        appID: String,
        launchCount: Int = 0,
        lastUsedDate: Date? = nil,
        dateAdded: Date? = nil
    ) {
        self.appID = appID
        self.launchCount = max(0, launchCount)
        self.lastUsedDate = lastUsedDate
        self.dateAdded = dateAdded
    }
}

/// 无需完全磁盘访问权限的使用频次存储器
/// 通过本机启动/激活事件递增记录，并用 Spotlight 元数据做冷启动种子
public final class UsageStore: @unchecked Sendable {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.llw.LaunchNova.UsageStore", qos: .utility)
    private var records: [String: AppUsageRecord] = [:]
    private var pendingSaveWorkItem: DispatchWorkItem?
    private let saveThrottleInterval: TimeInterval

    public init(storageURL: URL, saveThrottleInterval: TimeInterval = 5.0) {
        self.fileURL = storageURL
        self.saveThrottleInterval = saveThrottleInterval
        loadFromDisk()
    }

    /// 读取所有使用统计快照
    public func allRecords() -> [String: AppUsageRecord] {
        queue.sync { records }
    }

    /// 读取指定应用的统计记录
    public func record(for appID: String) -> AppUsageRecord? {
        queue.sync { records[appID] }
    }

    /// 记录一次应用启动（计数 +1，更新最近使用时间）
    public func recordLaunch(appID: String, at date: Date = Date()) {
        queue.sync {
            var rec = records[appID] ?? AppUsageRecord(appID: appID)
            rec.launchCount += 1
            rec.lastUsedDate = maxDate(rec.lastUsedDate, date)
            records[appID] = rec
            scheduleThrottledSaveLocked()
        }
    }

    /// 记录一次应用激活（仅更新最近使用时间）
    public func recordActivation(appID: String, at date: Date = Date()) {
        queue.sync {
            var rec = records[appID] ?? AppUsageRecord(appID: appID)
            rec.lastUsedDate = maxDate(rec.lastUsedDate, date)
            records[appID] = rec
            scheduleThrottledSaveLocked()
        }
    }

    /// 使用 Spotlight 元数据（kMDItemUseCount / kMDItemLastUsedDate / kMDItemDateAdded）做冷启动种子，
    /// 仅填补尚未记录或更丰富的数据，不会覆盖已累加更高的本机计数
    public func seedFromSpotlight(apps: [AppRecord]) {
        var seeded: [String: (count: Int, lastUsed: Date?, added: Date?)] = [:]
        for app in apps {
            guard let item = MDItemCreate(kCFAllocatorDefault, app.path as CFString) else { continue }
            let useCount = (MDItemCopyAttribute(item, "kMDItemUseCount" as CFString) as? NSNumber)?.intValue ?? 0
            let lastUsed = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
            let dateAdded = (MDItemCopyAttribute(item, kMDItemDateAdded) as? Date) ?? app.dateAdded
            if useCount > 0 || lastUsed != nil || dateAdded != nil {
                seeded[app.id] = (useCount, lastUsed, dateAdded)
            }
        }

        queue.sync {
            var changed = false
            for (appID, info) in seeded {
                var rec = records[appID] ?? AppUsageRecord(appID: appID)
                if info.count > rec.launchCount {
                    rec.launchCount = info.count
                    changed = true
                }
                let mergedLast = maxDate(rec.lastUsedDate, info.lastUsed)
                if mergedLast != rec.lastUsedDate {
                    rec.lastUsedDate = mergedLast
                    changed = true
                }
                if rec.dateAdded == nil, let added = info.added {
                    rec.dateAdded = added
                    changed = true
                }
                records[appID] = rec
            }
            if changed {
                scheduleThrottledSaveLocked()
            }
        }
    }

    /// 返回最常用的前 N 个应用 ID（排除隐藏应用）
    public func topFrequentAppIDs(
        limit: Int,
        availableAppIDs: Set<String>,
        customizations: [String: AppCustomization] = [:]
    ) -> [String] {
        let snapshot = allRecords()
        return snapshot.values
            .filter { rec in
                availableAppIDs.contains(rec.appID)
                    && customizations[rec.appID]?.isHidden != true
                    && (rec.launchCount > 0 || rec.lastUsedDate != nil)
            }
            .sorted { lhs, rhs in
                if lhs.launchCount != rhs.launchCount {
                    return lhs.launchCount > rhs.launchCount
                }
                let lDate = lhs.lastUsedDate ?? .distantPast
                let rDate = rhs.lastUsedDate ?? .distantPast
                return lDate > rDate
            }
            .prefix(max(0, limit))
            .map(\.appID)
    }

    /// 立即落盘（用于测试或应用退出前）
    public func flush() {
        queue.sync {
            pendingSaveWorkItem?.cancel()
            pendingSaveWorkItem = nil
            writeToDiskLocked()
        }
    }

    private func loadFromDisk() {
        queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
            do {
                let data = try Data(contentsOf: fileURL)
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                records = try decoder.decode([String: AppUsageRecord].self, from: data)
            } catch {
                records = [:]
            }
        }
    }

    private func scheduleThrottledSaveLocked() {
        guard pendingSaveWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSaveWorkItem = nil
            self.writeToDiskLocked()
        }
        pendingSaveWorkItem = work
        queue.asyncAfter(deadline: .now() + saveThrottleInterval, execute: work)
    }

    private func writeToDiskLocked() {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(records)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // 写盘失败静默忽略，下次重试
        }
    }

    private func maxDate(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case (nil, nil): return nil
        case (let d?, nil), (nil, let d?): return d
        case (let d1?, let d2?): return max(d1, d2)
        }
    }
}
