import XCTest
@testable import GitLeafCore

final class ScriptedOBDTransport: OBDTransport {
    var name = "Scripted ELM327"
    var isConnected = false
    var replies: [String: String] = [:]
    var timeoutAll = false

    func connect() async throws { isConnected = true }
    func disconnect() { isConnected = false }
    func sendCommand(_ command: String) async throws -> String {
        if timeoutAll { throw OBDTransportError.timeout }
        return replies[command] ?? "NO DATA\r\n>"
    }
}

final class FakeAdapterSessionTests: XCTestCase {
    func testTimeoutsLeaveNoValues() async throws {
        let transport = ScriptedOBDTransport()
        transport.timeoutAll = true
        let store = TelemetryStore()
        store.beginConnect()
        store.beginInitialize()
        store.markReady()
        for _ in 0..<4 {
            do {
                _ = try await transport.sendCommand("02 21 01")
            } catch {
                store.ingest(result: .failure(error))
            }
        }
        XCTAssertNil(store.battery)
        XCTAssertNotEqual(store.state, .live)
        XCTAssertNotEqual(store.state, .demo)
        let text = store.readout(generation: .ze1_40).renderedLines.joined(separator: " ")
        XCTAssertFalse(text.contains("76.5"))
    }

    func testNoDataWaitsForCar() async throws {
        let transport = ScriptedOBDTransport()
        try await transport.connect()
        let response = try await transport.sendCommand("02 21 01")
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(response))
        XCTAssertEqual(store.state, .waitingForData)
        XCTAssertNil(store.battery)
    }

    func testGarbageIsParseError() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success("?? not a frame\r>"))
        XCTAssertEqual(store.state, .parseError)
        XCTAssertNil(store.battery)
    }

    func testExisting7BBFrameBecomesLiveWithNonDemoNumbers() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success("7BB 06 61 0E A0 A0 A0 A0 00\r>"))
        XCTAssertEqual(store.state, .live)
        XCTAssertNil(store.battery)
        XCTAssertNotEqual(store.tpms?.rrPsi, DemoLeafSnapshot.rrPsi)
        let text = store.readout(generation: .ze1_40).renderedLines.joined(separator: "\n")
        XCTAssertFalse(text.contains("76.5"))
        XCTAssertFalse(text.contains("Low Tire"))
        XCTAssertFalse(text.contains("RR"))
    }
}
