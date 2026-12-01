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

    func testTireFrameAloneDoesNotBecomeLive() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success("7BB 06 61 0E A0 A0 A0 A0 00\r>"))
        XCTAssertNotEqual(store.state, .live)
        XCTAssertNil(store.battery)
        XCTAssertNotEqual(store.tpms?.rrPsi, DemoLeafSnapshot.rrPsi)
        let text = store.readout(generation: .ze1_40).renderedLines.joined(separator: "\n")
        XCTAssertFalse(text.contains("76.5"))
        XCTAssertFalse(text.contains("Low Tire"))
        XCTAssertFalse(text.contains("RR"))
    }

    func testExisting7BBGroup1BecomesLiveWithNonDemoNumbers() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(LeafCaptures.ze1Spaced))
        XCTAssertEqual(store.state, .live)
        XCTAssertEqual(store.battery?.realSocPct, 80.4)
        XCTAssertEqual(store.battery?.packVoltageV, 381.73)
        XCTAssertEqual(store.battery?.ahr, 111.71)
        XCTAssertNotEqual(store.battery?.realSocPct, DemoLeafSnapshot.realSocPct)
        let text = store.readout(generation: .ze1_40).renderedLines.joined(separator: "\n")
        XCTAssertTrue(text.contains("80.4"))
        XCTAssertFalse(text.contains("76.5"))
        XCTAssertFalse(text.contains("26.58"))
        XCTAssertNil(store.battery?.gids)
    }

    func testDemoFigureGroup1IsRefusedOnTheRealDecodePath() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(LeafCaptures.demoFigureZE1))
        XCTAssertNotEqual(store.state, .live)
        XCTAssertNil(store.battery)
        let text = store.readout(generation: .ze1_40).renderedLines.joined(separator: "\n")
        XCTAssertFalse(text.contains("76.5"))
        XCTAssertFalse(text.contains("368.4"))
    }

    func testGroup61MergeDoesNotRefreshFreshness() {
        let store = TelemetryStore()
        store.markReady()
        let decodedAt = Date(timeIntervalSince1970: 5_000)
        store.ingest(result: .success(LeafCaptures.ze1Spaced), now: decodedAt)
        XCTAssertEqual(store.lastDecodeAt, decodedAt)
        store.mergeGroup61(hxPct: 96.5, sohPct: 91.2)
        XCTAssertEqual(store.lastDecodeAt, decodedAt)
        XCTAssertEqual(store.battery?.hxPct, 96.5)
        XCTAssertEqual(store.battery?.sohPct, 91.2)
        XCTAssertEqual(store.battery?.packVoltageV, 381.73)
        store.beginPoll()
        store.mergeGroup61(hxPct: 1, sohPct: 1)
        XCTAssertEqual(store.battery?.hxPct, 96.5)
        store.tick(now: decodedAt.addingTimeInterval(16))
        XCTAssertEqual(store.state, .stale)
    }
}
