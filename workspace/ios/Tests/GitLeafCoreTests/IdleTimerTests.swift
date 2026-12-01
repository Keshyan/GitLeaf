import XCTest
@testable import GitLeafCore

final class IdleTimerTests: XCTestCase {
    func testScreenStaysAwakeOnlyWhileASessionIsUp() {
        let awake: [CockpitConnectionState] = [.initializing, .noResponse, .parseError, .waitingForData, .live, .stale]
        let asleep: [CockpitConnectionState] = [.idle, .scanning, .connecting, .failed, .demo]
        for state in CockpitConnectionState.allCases {
            let disabled = IdleTimerPolicy.shouldDisable(state)
            if awake.contains(state) {
                XCTAssertTrue(disabled, "\(state)")
            } else {
                XCTAssertTrue(asleep.contains(state))
                XCTAssertFalse(disabled, "\(state)")
            }
        }
    }

    func testSceneLineAppearsInTheExport() {
        var log = AdapterLog()
        log.append(kind: .evt, text: SceneLog.line(for: "active"), now: Date(timeIntervalSince1970: 10))
        log.append(kind: .evt, text: SceneLog.line(for: "background"), now: Date(timeIntervalSince1970: 20))
        let info = AppBuildInfo(marketingVersion: "1.1.2", buildNumber: "30", gitCommit: "abc1234")
        let header = AdapterLogExport.header(
            info: info, iosVersion: "17", deviceModel: "iPhone", adapterName: "adapter",
            tier: "clone", state: "live", generation: "ZE1", ati: "", at1: "", capturedAt: Date(timeIntervalSince1970: 30)
        )
        let document = AdapterLogExport.document(header: header, body: log.rendered())
        XCTAssertTrue(document.contains("SCENE active"))
        XCTAssertTrue(document.contains("SCENE background"))
    }
}
