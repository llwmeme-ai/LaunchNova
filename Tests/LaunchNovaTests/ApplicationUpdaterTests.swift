import XCTest
@testable import LaunchNova

final class ApplicationUpdaterTests: XCTestCase {
    private func info() throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testLatestFeedsAreArchitectureSpecific() throws {
        let values = try info()
        let base = "https://github.com/llwmeme-ai/LaunchNova/releases/latest/download/"
        XCTAssertEqual(values["SUFeedURL"] as? String, base + "appcast-arm64.xml")
        XCTAssertEqual(values["LaunchNovaIntelFeedURL"] as? String, base + "appcast-x86_64.xml")
    }

    func testRequiresSignedFeedAndUpdateBeforeExtraction() throws {
        let values = try info()
        let key = try XCTUnwrap(values["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: key)?.count, 32)
        for name in ["SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction", "SURequireFeedBundleIdentifier"] {
            XCTAssertEqual(values[name] as? Bool, true, name)
        }
        XCTAssertEqual(values["SUSignedFeedFailureExpirationInterval"] as? Int, 0)
        XCTAssertEqual(values["SUAllowsPackageUpdates"] as? Bool, false)
    }

    func testAutomaticInstallationRequiresOptIn() throws {
        let values = try info()
        XCTAssertEqual(values["SUEnableAutomaticChecks"] as? Bool, true)
        XCTAssertEqual(values["SUScheduledCheckInterval"] as? Int, 86400)
        XCTAssertEqual(values["SUAutomaticallyUpdate"] as? Bool, false)
        XCTAssertEqual(values["SUEnableSystemProfiling"] as? Bool, false)
    }

    @MainActor
    func testUnbundledTestHostDoesNotStartChecks() async {
        let updates = ApplicationUpdater()
        updates.start()
        updates.start()
        updates.check()
        updates.setAutomaticChecks(true)
        updates.setAutomaticInstallation(true)
        XCTAssertFalse(updates.canCheck)
        XCTAssertFalse(updates.checksAutomatically)
        XCTAssertFalse(updates.installsAutomatically)
        XCTAssertNil(updates.lastCheck)
    }
}
