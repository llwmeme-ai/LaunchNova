import XCTest
@testable import LaunchNovaCore

final class LeftoverScannerTests: XCTestCase {

    // 39. 在临时目录模拟 ~/Library 结构，验证各类残留精准命中与大小计算
    func testLeftoverScannerDetectsCommonLeftovers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LaunchNovaUninstallTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let fakeHome = root.appendingPathComponent("Home", isDirectory: true)
        let fakeUserLib = fakeHome.appendingPathComponent("Library", isDirectory: true)
        let fakeSysLib = root.appendingPathComponent("SysLibrary", isDirectory: true)
        let fakeApp = root.appendingPathComponent("DemoApp.app", isDirectory: true)

        func writeDummy(_ url: URL, bytes: Int = 1024) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: bytes).write(to: url)
        }

        try writeDummy(fakeApp.appendingPathComponent("Contents/MacOS/DemoApp"), bytes: 2048)
        try writeDummy(fakeUserLib.appendingPathComponent("Application Support/DemoApp/data.bin"), bytes: 1024)
        try writeDummy(fakeUserLib.appendingPathComponent("Caches/com.example.demoapp/cache.db"), bytes: 512)
        try writeDummy(fakeUserLib.appendingPathComponent("Preferences/com.example.demoapp.plist"), bytes: 256)
        try writeDummy(fakeUserLib.appendingPathComponent("Saved Application State/com.example.demoapp.savedState/state"), bytes: 128)
        try writeDummy(fakeUserLib.appendingPathComponent("Group Containers/TEAM123.com.example.demoapp/shared"), bytes: 128)
        try writeDummy(fakeUserLib.appendingPathComponent("LaunchAgents/com.example.demoapp.helper.plist"), bytes: 128)
        // 无关应用不应命中
        try writeDummy(fakeUserLib.appendingPathComponent("Caches/com.other.unrelated/file"), bytes: 1024)

        let app = AppRecord(bundleID: "com.example.demoapp", path: fakeApp.path, name: "DemoApp", englishName: "DemoApp", isSystemApp: false)
        let report = LeftoverScanner.scan(app: app, homeDirectory: fakeHome.path, systemLibraryDirectory: fakeSysLib.path)

        let categories = Set(report.items.map(\.category))
        XCTAssertTrue(categories.contains(.application))
        XCTAssertTrue(categories.contains(.applicationSupport))
        XCTAssertTrue(categories.contains(.caches))
        XCTAssertTrue(categories.contains(.preferences))
        XCTAssertTrue(categories.contains(.savedState))
        XCTAssertTrue(categories.contains(.groupContainers))
        XCTAssertTrue(categories.contains(.launchItems))
        XCTAssertFalse(report.items.contains { $0.path.contains("unrelated") })
        XCTAssertGreaterThan(report.totalSizeBytes, 0)
    }

    // 40. 系统受保护应用拒绝扫描卸载
    func testLeftoverScannerRefusesSystemApps() {
        let sysApp = AppRecord(bundleID: "com.apple.Safari", path: "/System/Applications/Safari.app", name: "Safari", isSystemApp: true)
        let report = LeftoverScanner.scan(app: sysApp)
        XCTAssertTrue(report.items.isEmpty)
    }
}
