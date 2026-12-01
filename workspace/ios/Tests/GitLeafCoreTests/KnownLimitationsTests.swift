import XCTest
@testable import GitLeafCore

final class KnownLimitationsTests: XCTestCase {
    func testLimitationsListTheUnverifiedItems() {
        let items = KnownLimitations.items
        XCTAssertFalse(items.isEmpty)
        let joined = items.joined(separator: "\n")
        XCTAssertTrue(joined.contains("unverified on a ZE1"))
        XCTAssertTrue(joined.contains("power sign"))
        XCTAssertTrue(joined.contains("heuristic"))
        XCTAssertTrue(joined.contains("12 V is log-only"))
        XCTAssertTrue(joined.contains("battery computer only"))
        XCTAssertTrue(joined.contains("Nothing has been validated on hardware yet"))
    }
}
