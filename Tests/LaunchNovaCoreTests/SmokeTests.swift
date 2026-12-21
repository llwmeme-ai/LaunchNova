import XCTest
@testable import LaunchNovaCore

final class SmokeTests: XCTestCase {
    func testEnumsExist() {
        XCTAssertEqual(DisplayMode.allCases.count, 3)
        XCTAssertEqual(SortMode.allCases.count, 6)
        XCTAssertEqual(BackgroundStyle.allCases.count, 5)
    }
}
