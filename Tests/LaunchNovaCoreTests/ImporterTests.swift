import XCTest
import SQLite3
@testable import LaunchNovaCore

final class ImporterTests: XCTestCase {

    private func makeTempDBURL(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LaunchNovaImportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    private func execSQL(_ db: OpaquePointer?, _ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "rc=\(rc)"
            sqlite3_free(errMsg)
            XCTFail("SQL 执行失败：\(msg)")
        }
    }

    // 模拟系统启动台数据库导入测试（单页 + 文件夹子页 + 补齐新应用）
    func testSystemLaunchpadImporterWithSyntheticDatabase() throws {
        let dbURL = try makeTempDBURL("db")
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        try execSQL(db, """
            CREATE TABLE items (rowid INTEGER PRIMARY KEY, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER, ordering INTEGER);
            CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR);
            CREATE TABLE groups (item_id INTEGER PRIMARY KEY, title VARCHAR);
            INSERT INTO items VALUES (1, 'root', 0, 1, 0, 0);
            INSERT INTO items VALUES (10, 'p1', 0, 3, 1, 0);
            INSERT INTO items VALUES (20, 'a1', 0, 4, 10, 0);
            INSERT INTO items VALUES (21, 'f1', 0, 2, 10, 1);
            INSERT INTO items VALUES (22, 'fp1', 0, 3, 21, 0);
            INSERT INTO items VALUES (23, 'a2', 0, 4, 22, 0);
            INSERT INTO apps VALUES (20, 'Safari', 'com.apple.Safari');
            INSERT INTO apps VALUES (23, 'Notes', 'com.apple.Notes');
            INSERT INTO groups VALUES (21, '其他');
        """)
        sqlite3_close(db)

        let installed = [
            AppRecord(bundleID: "com.apple.Safari", path: "/System/Cryptexes/App/System/Applications/Safari.app", name: "Safari"),
            AppRecord(bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app", name: "Notes"),
            AppRecord(bundleID: "com.test.Extra", path: "/Applications/Extra.app", name: "Extra")
        ]

        let summary = try SystemLaunchpadImporter.importLayout(from: dbURL, installedApps: installed, capacity: 35)
        XCTAssertEqual(summary.importedAppCount, 2)
        XCTAssertEqual(summary.importedFolderCount, 1)
        XCTAssertEqual(summary.folderNames, ["其他"])
        XCTAssertEqual(summary.layout.pages[0][0], .app("/System/Cryptexes/App/System/Applications/Safari.app"))
        XCTAssertEqual(summary.layout.pages[0][1].folderValue?.name, "其他")
        XCTAssertEqual(summary.layout.pages[0][1].folderValue?.appIDs, ["/System/Applications/Notes.app"])
        XCTAssertTrue(summary.layout.allReferencedAppIDs().contains("/Applications/Extra.app"))
    }

    // 模拟系统启动台多页与空路径错误处理
    func testSystemLaunchpadImporterHandlesMultiplePagesAndMissingFile() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("NonExistent-\(UUID().uuidString).db")
        XCTAssertThrowsError(try SystemLaunchpadImporter.importLayout(from: missing, installedApps: [], capacity: 35))

        let dbURL = try makeTempDBURL("multi.db")
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        try execSQL(db, """
            CREATE TABLE items (rowid INTEGER PRIMARY KEY, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER, ordering INTEGER);
            CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR);
            CREATE TABLE groups (item_id INTEGER PRIMARY KEY, title VARCHAR);
            INSERT INTO items VALUES (1, 'root', 0, 1, 0, 0);
            INSERT INTO items VALUES (10, 'p1', 0, 3, 1, 0);
            INSERT INTO items VALUES (11, 'p2', 0, 3, 1, 1);
            INSERT INTO items VALUES (20, 'a1', 0, 4, 10, 0);
            INSERT INTO items VALUES (21, 'a2', 0, 4, 11, 0);
            INSERT INTO apps VALUES (20, 'AppOne', 'com.test.one');
            INSERT INTO apps VALUES (21, 'AppTwo', 'com.test.two');
        """)
        sqlite3_close(db)

        let installed = [
            AppRecord(bundleID: "com.test.one", path: "/Applications/AppOne.app", name: "AppOne"),
            AppRecord(bundleID: "com.test.two", path: "/Applications/AppTwo.app", name: "AppTwo")
        ]
        let summary = try SystemLaunchpadImporter.importLayout(from: dbURL, installedApps: installed, capacity: 35)
        XCTAssertEqual(summary.pageCount, 2)
        XCTAssertEqual(summary.layout.pages[0], [.app("/Applications/AppOne.app")])
        XCTAssertEqual(summary.layout.pages[1], [.app("/Applications/AppTwo.app")])
    }
}
