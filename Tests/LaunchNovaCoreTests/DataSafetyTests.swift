import XCTest
@testable import LaunchNovaCore

final class DataSafetyTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testSnapshotNamesAndOrderingInsideOneMillisecond() throws {
        let store = SnapshotStore(directory: try temporaryDirectory(), maxSnapshots: 2)
        let origin = Date(timeIntervalSince1970: 1_700_000_000)
        for index in 0..<3 {
            try store.createSnapshot(layout: Layout(pages: [[.app("\(index)")]]), reason: "整理",
                                     at: origin.addingTimeInterval(Double(index) * 0.0001))
        }
        let snapshots = store.listSnapshots()
        XCTAssertEqual(snapshots.count, 2)
        XCTAssertEqual(try snapshots.map { try store.loadSnapshot(at: $0.fileURL).pages[0] }, [[.app("2")], [.app("1")]])
    }

    func testLegacySnapshotWithSecondPrecision() throws {
        let store = SnapshotStore(directory: try temporaryDirectory())
        let original = Layout(pages: [[.app("A")]])
        let url = try store.createSnapshot(layout: original, reason: "历史布局").fileURL
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        data.removeValue(forKey: "timestamp")
        try JSONSerialization.data(withJSONObject: data).write(to: url)
        XCTAssertEqual(store.listSnapshots().count, 1)
        XCTAssertEqual(try store.loadSnapshot(at: url).pages, original.pages)
    }

    func testUnreadableFilePreservedBeforeFirstWrite() throws {
        let dir = try temporaryDirectory()
        let store = PersistenceStore(baseDirectory: dir)
        let badData = Data("{broken".utf8)
        try badData.write(to: store.layoutFileURL)
        XCTAssertNil(store.loadLayout())
        try store.saveLayout(Layout())
        try store.saveLayout(Layout(pages: [[.app("A")]]))
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("layout-unreadable-") }
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(files.first)), badData)
        XCTAssertEqual(store.loadLayout()?.pages, [[.app("A")]])
    }

    func testInvalidBackupVersionsAndIconPaths() throws {
        let invalid = [
            LaunchNovaBackup(version: 0, layout: Layout()),
            LaunchNovaBackup(version: -1, layout: Layout()),
            LaunchNovaBackup(layout: Layout(schemaVersion: 99)),
            LaunchNovaBackup(layout: Layout(customizations: ["A": AppCustomization(customIconFile: "../icon.png")]))
        ]
        for backup in invalid {
            let data = try BackupCodec.encode(backup)
            XCTAssertThrowsError(try BackupCodec.decode(data))
        }
    }

    func testSimilarApplicationLeftoversNotPreselected() throws {
        let root = try temporaryDirectory()
        let matches = ["Group Containers/TEAM.com.demo.app", "LaunchAgents/com.demo.app.helper.plist"]
        let unrelated = ["Group Containers/TEAM.com.demo.apple", "LaunchAgents/other.com.demo.app.plist",
                         "LaunchAgents/com.demo.app2.plist", "Application Support/SomeApp", "Logs/SomeApp"]
        for path in matches + unrelated {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Library/\(path)"),
                                                    withIntermediateDirectories: true)
        }
        let app = AppRecord(bundleID: "com.demo.app", path: root.appendingPathComponent("Demo.app").path,
                            name: "../Logs", englishName: "..", isSystemApp: false)
        let result = LeftoverScanner.scan(app: app, homeDirectory: root.path, systemLibraryDirectory: root.path)
        XCTAssertEqual(Set(result.items.map(\.path)), Set(matches.map { root.appendingPathComponent("Library/\($0)").path }))
        XCTAssertFalse(result.items.contains(where: \.selectedByDefault))
    }
}
