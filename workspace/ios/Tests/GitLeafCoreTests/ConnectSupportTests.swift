import XCTest
@testable import GitLeafCore

final class ConnectSupportTests: XCTestCase {
    func testGenericSpecWhenNothingIsSelected() {
        let chosen = ConnectSelection.adapter(selected: nil)
        XCTAssertEqual(chosen.id, "generic_ble")
        XCTAssertEqual(chosen.displayName, "Generic ELM327 BLE 4.0")
        let virtual = AdapterCatalog.all.first { $0.id == "virtual_leaf" }
        XCTAssertEqual(ConnectSelection.adapter(selected: virtual).id, "generic_ble")
        let named = AdapterCatalog.all.first { $0.id == "lelink2" }
        XCTAssertEqual(ConnectSelection.adapter(selected: named).id, "lelink2")
    }

    func testFailureReasonsCoverEveryNamedStep() {
        let rows: [(String, String, Bool)] = [
            ("Bluetooth is powered off.", "Turn Bluetooth on", false),
            ("Bluetooth is unauthorized.", "Allow Bluetooth for GitLeaf in Settings", true),
            ("No compatible OBD2 adapter found nearby.", "No adapter found. Plug it in, turn the car on, and tap your adapter in the list", false),
            ("Timed out connecting to the Bluetooth adapter.", "Timed out connecting to the adapter.", false),
            ("Timed out discovering Bluetooth services.", "Timed out discovering Bluetooth services.", false),
            ("Timed out discovering Bluetooth characteristics.", "Timed out discovering Bluetooth characteristics.", false),
            ("Timed out enabling Bluetooth notifications.", "Timed out enabling Bluetooth notifications.", false),
            ("Timed out waiting for the first ATZ.", "Timed out waiting for the first ATZ.", false)
        ]
        for (message, hint, settings) in rows {
            let reason = ConnectFailureReason.from(message: message)
            XCTAssertEqual(reason.caption, "Connection failed")
            XCTAssertTrue(reason.hint.contains(hint), reason.hint)
            XCTAssertEqual(reason.opensSettings, settings)
        }
        XCTAssertTrue(ConnectFailureReason.from(message: "adapter not found").hint.contains(ConnectFailureReason.classicBluetoothNote))
    }

    func testFailureHintSurvivesFailConnection() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(LeafCaptures.ze1Spaced))
        XCTAssertEqual(store.state, .live)
        store.failConnection(keeping: "Turn Bluetooth on")
        XCTAssertEqual(store.state, .failed)
        XCTAssertEqual(store.statusHint, "Turn Bluetooth on")
        let readout = store.readout(generation: .ze1_40)
        XCTAssertEqual(readout.stateText, "Connection failed")
        XCTAssertEqual(readout.statusDetail, "Turn Bluetooth on")
    }
}
