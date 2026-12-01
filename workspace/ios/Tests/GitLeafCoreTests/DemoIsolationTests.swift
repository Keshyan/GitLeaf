import XCTest
@testable import GitLeafCore

final class DemoIsolationTests: XCTestCase {
    func testLaunchIsIdleWithoutDemoOrSeed() {
        let store = TelemetryStore()
        XCTAssertFalse(store.demoEnabled)
        XCTAssertEqual(store.state, .idle)
        XCTAssertNil(store.battery)
        XCTAssertNil(store.tpms)
        XCTAssertNil(AdapterSelectionStore.initialID(saved: nil))
        XCTAssertNil(AdapterSelectionStore.initialID(saved: "virtual_leaf"))
        XCTAssertEqual(AdapterSelectionStore.initialID(saved: "generic_ble"), "generic_ble")
    }

    func testDemoToggleClearsAndDoesNotCountAsLiveHistory() {
        let store = TelemetryStore()
        store.setDemoEnabled(true)
        let snap = VirtualLeafTransport().sampleSnapshot(generation: .ze1_40)
        store.replaceDemo(battery: snap.0, cells: snap.1, temps: snap.2, tpms: snap.3, vcm: snap.4, dtcs: snap.5)
        XCTAssertEqual(store.state, .demo)
        XCTAssertEqual(store.battery?.realSocPct, DemoLeafSnapshot.realSocPct)
        XCTAssertFalse(TelemetryPersistencePolicy.shouldPersistToHistory(sourceIsLiveAdapter: false, realAdapterActive: false))
        store.setDemoEnabled(false)
        XCTAssertEqual(store.state, .idle)
        XCTAssertNil(store.battery)
        XCTAssertFalse(store.demoEnabled)
    }

    func testDisconnectAndFailureClearTelemetry() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success("7BB 06 61 0E 90 91 8E 7C 00\r>"))
        XCTAssertNotEqual(store.state, .live)
        store.ingest(result: .success(LeafCaptures.ze1Spaced))
        XCTAssertEqual(store.state, .live)
        XCTAssertNotEqual(store.battery?.realSocPct, DemoLeafSnapshot.realSocPct)
        store.disconnect()
        XCTAssertEqual(store.state, .idle)
        XCTAssertNil(store.tpms)
        store.beginConnect()
        store.failConnection()
        XCTAssertEqual(store.state, .failed)
        XCTAssertNil(store.battery)
        XCTAssertNil(store.tpms)
    }
}
