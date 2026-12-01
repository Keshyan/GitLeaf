import XCTest
@testable import GitLeafCore

final class CockpitActionTests: XCTestCase {
    func testPrimaryButtonIsConnectOnlyWhenIdleOrFailed() {
        XCTAssertEqual(CockpitPrimaryAction.resolve(state: .idle, demo: false), .connect)
        XCTAssertEqual(CockpitPrimaryAction.resolve(state: .failed, demo: false), .connect)
        for state in CockpitConnectionState.allCases where state != .idle && state != .failed && state != .demo {
            XCTAssertEqual(CockpitPrimaryAction.resolve(state: state, demo: false), .disconnect, "\(state)")
        }
        XCTAssertNil(CockpitPrimaryAction.resolve(state: .demo, demo: true))
        XCTAssertNil(CockpitPrimaryAction.resolve(state: .idle, demo: true))
    }
}
