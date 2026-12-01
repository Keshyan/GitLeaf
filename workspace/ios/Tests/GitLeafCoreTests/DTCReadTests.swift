import XCTest
@testable import GitLeafCore

final class DTCReadTests: XCTestCase {
    func testPositiveReplyWithNoDTCs() {
        let result = DTCReadResult.interpret([0x59, 0x02, 0xFF])
        XCTAssertEqual(result, .positiveNone)
        XCTAssertEqual(result.caption, "Battery computer: no stored DTCs (other ECUs not read)")
    }

    func testPositiveReplyWithDTCs() {
        let bytes: [UInt8] = [0x59, 0x02, 0xFF, 0x01, 0x23, 0x00, 0x01]
        guard case .positive(let found) = DTCReadResult.interpret(bytes) else {
            return XCTFail("expected a positive list")
        }
        XCTAssertFalse(found.isEmpty)
        XCTAssertEqual(found[0].ecu, "LBC")
    }

    func testNegativeResponseIsNotSupported() {
        let result = DTCReadResult.interpret([0x7F, 0x19, 0x31])
        XCTAssertEqual(result, .notSupported)
        XCTAssertEqual(result.caption, "Not supported by this ECU")
    }

    func testEmptyOrMissingReplyIsNotRead() {
        XCTAssertEqual(DTCReadResult.interpret(nil), .notRead)
        XCTAssertEqual(DTCReadResult.interpret([]), .notRead)
        XCTAssertEqual(DTCReadResult.notRead.caption, "DTCs not read")
    }

    func testReadResetsOnConnectAndOnFailure() {
        let store = TelemetryStore()
        XCTAssertEqual(store.dtcRead, .notRead)
        store.noteDTCRead(.positiveNone)
        XCTAssertEqual(store.dtcRead, .positiveNone)
        store.beginConnect()
        XCTAssertEqual(store.dtcRead, .notRead)
        store.markReady()
        store.noteDTCRead(.positiveNone)
        store.failConnection()
        XCTAssertEqual(store.dtcRead, .notRead)
        XCTAssertEqual(store.state, .failed)
    }
}
