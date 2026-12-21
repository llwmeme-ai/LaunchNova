import XCTest
@testable import LaunchNovaCore

final class BackupCodecTests: XCTestCase {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LaunchNovaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // 29. BackupCodec 编码与解码完整往返
    func testBackupCodecRoundTrip() throws {
        let fixedDate = Date(timeIntervalSince1970: 1_735_000_000)
        let folder = Folder(name: "效率", appIDs: ["/Applications/Notes.app", "/Applications/Mail.app"], colorHex: "#2563EB", createdAt: fixedDate, updatedAt: fixedDate)
        let layout = Layout(
            schemaVersion: 1,
            pages: [[.folder(folder), .app("/Applications/Safari.app")]],
            customizations: [
                "/Applications/Safari.app": AppCustomization(customName: "冲浪", isHidden: false, isNew: false, createdAt: fixedDate, updatedAt: fixedDate)
            ],
            updatedAt: fixedDate
        )
        let prefs = BackupPreferences(displayMode: .window, rows: 6, columns: 8, iconSize: 88, backgroundStyle: .liquidGlass, showFrequentRow: true)
        let backup = LaunchNovaBackup(exportedAt: fixedDate, layout: layout, preferences: prefs)

        let data = try BackupCodec.encode(backup)
        let decoded = try BackupCodec.decode(data)

        XCTAssertEqual(decoded.format, "lnova")
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.layout, layout)
        XCTAssertEqual(decoded.preferences, prefs)
    }

    // 30. BackupCodec 校验非法格式与过高版本
    func testBackupCodecRejectsInvalidFormatAndVersion() throws {
        let badFormat = LaunchNovaBackup(format: "wrong", version: 1, layout: Layout())
        let badData = try BackupCodec.encode(badFormat)
        XCTAssertThrowsError(try BackupCodec.decode(badData)) { error in
            XCTAssertEqual(error as? BackupCodecError, .invalidFormat("wrong"))
        }

        let futureVersion = LaunchNovaBackup(format: "lnova", version: 99, layout: Layout())
        let futureData = try BackupCodec.encode(futureVersion)
        XCTAssertThrowsError(try BackupCodec.decode(futureData)) { error in
            XCTAssertEqual(error as? BackupCodecError, .unsupportedVersion(99))
        }
    }

    // 31. PersistenceStore 原子持久化往返
    func testPersistenceStoreSaveAndLoad() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = PersistenceStore(baseDirectory: dir)
        let layout = Layout(pages: [[.app("/Applications/A.app"), .app("/Applications/B.app")]])
        try store.saveLayout(layout)

        let loaded = store.loadLayout()
        XCTAssertEqual(loaded?.pages, layout.pages)
    }

    // 32. SnapshotStore 创建、排序与上限裁剪
    func testSnapshotStoreCreationAndPruning() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SnapshotStore(directory: dir, maxSnapshots: 3)
        let base = Date(timeIntervalSince1970: 1_735_000_000)

        for i in 1...5 {
            let layout = Layout(pages: [[.app("/Applications/App\(i).app")]])
            try store.createSnapshot(layout: layout, reason: "测试\(i)", at: base.addingTimeInterval(Double(i * 10)))
        }

        let list = store.listSnapshots()
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0].reason, "测试5")
        XCTAssertEqual(list[2].reason, "测试3")

        let restored = try store.loadSnapshot(at: list[0].fileURL)
        XCTAssertEqual(restored.pages[0], [.app("/Applications/App5.app")])
    }

    // 33. UsageStore 记录与持久化重载
    func testUsageStoreRecordAndReload() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("usage.json")
        let store = UsageStore(storageURL: fileURL, saveThrottleInterval: 60)
        store.recordLaunch(appID: "/Applications/A.app")
        store.recordLaunch(appID: "/Applications/A.app")
        store.recordLaunch(appID: "/Applications/B.app")
        store.recordActivation(appID: "/Applications/C.app")
        store.flush()

        let reloaded = UsageStore(storageURL: fileURL)
        XCTAssertEqual(reloaded.record(for: "/Applications/A.app")?.launchCount, 2)
        XCTAssertEqual(reloaded.record(for: "/Applications/B.app")?.launchCount, 1)
        XCTAssertNotNil(reloaded.record(for: "/Applications/C.app")?.lastUsedDate)

        let top = reloaded.topFrequentAppIDs(
            limit: 2,
            availableAppIDs: ["/Applications/A.app", "/Applications/B.app", "/Applications/C.app"],
            customizations: ["/Applications/A.app": AppCustomization(isHidden: true)]
        )
        XCTAssertEqual(top.first, "/Applications/B.app")
    }

    // 34. AppScanner 扫描临时目录、1层子目录并过滤后台应用与自身
    func testAppScannerDirectoryAndFiltering() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        func createFakeApp(at path: URL, bundleID: String, name: String, bgOnly: Bool = false) throws {
            let contents = path.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            var dict: [String: Any] = [
                "CFBundleIdentifier": bundleID,
                "CFBundleName": name,
                "CFBundleShortVersionString": "1.2.3"
            ]
            if bgOnly { dict["LSBackgroundOnly"] = true }
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }

        try createFakeApp(at: dir.appendingPathComponent("Normal.app"), bundleID: "com.test.normal", name: "Normal")
        try createFakeApp(at: dir.appendingPathComponent("Background.app"), bundleID: "com.test.bg", name: "Background", bgOnly: true)
        try createFakeApp(at: dir.appendingPathComponent("LaunchNova.app"), bundleID: "com.llw.LaunchNova", name: "LaunchNova")

        // 一层子文件夹内的应用应当被扫到
        let sub = dir.appendingPathComponent("Suite", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try createFakeApp(at: sub.appendingPathComponent("Nested.app"), bundleID: "com.test.nested", name: "Nested")

        // 二层深度的子文件夹内的应用不应被扫到
        let deep = sub.appendingPathComponent("Deep", isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try createFakeApp(at: deep.appendingPathComponent("TooDeep.app"), bundleID: "com.test.deep", name: "TooDeep")

        let scanned = AppScanner.scan(directories: [dir.path])
        let bids = Set(scanned.compactMap(\.bundleID))
        XCTAssertEqual(bids, ["com.test.normal", "com.test.nested"])
    }
}
