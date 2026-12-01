import XCTest
@testable import GitLeafCore

/// Golden behaviour from build 29 (`c80f9e7`). Later commits must keep these results.
final class FreezeRegressionTests: XCTestCase {
    func testPublicCapturesKeepTheirPublishedValues() throws {
        let ze1 = try ISOTPAssembler().assemble(rawELMResponse: LeafCaptures.ze1Spaced, expectedRxID: 0x7BB)
        let ze1Summary = try XCTUnwrap(LeafCANParser.decodeLBCGroup1(ze1))
        XCTAssertEqual(ze1.count, 0x35)
        XCTAssertEqual(ze1Summary.packVoltageV, 381.73)
        XCTAssertEqual(ze1Summary.packCurrentA, -0.98)
        XCTAssertEqual(ze1Summary.realSocPct, 80.4)
        XCTAssertEqual(ze1Summary.ahr, 111.71)
        XCTAssertNil(ze1Summary.hxPct)
        XCTAssertNil(ze1Summary.sohPct)
        XCTAssertNil(ze1Summary.gids)

        let ze0 = try ISOTPAssembler().assemble(rawELMResponse: LeafCaptures.ze0Spaced, expectedRxID: 0x7BB)
        let ze0Summary = try XCTUnwrap(LeafCANParser.decodeLBCGroup1(ze0))
        XCTAssertEqual(ze0.count, 0x29)
        XCTAssertEqual(ze0Summary.packVoltageV, 395.61)
        XCTAssertEqual(ze0Summary.packCurrentA, 0.51)
        XCTAssertEqual(ze0Summary.realSocPct, 97.06)
        XCTAssertEqual(ze0Summary.ahr, 64.5)
        XCTAssertEqual(ze0Summary.hxPct, 98.82)

        let aze0 = try ISOTPAssembler().assemble(rawELMResponse: LeafCaptures.aze0Spaced, expectedRxID: 0x7BB)
        let aze0Summary = try XCTUnwrap(LeafCANParser.decodeLBCGroup1(aze0))
        XCTAssertEqual(aze0.count, 0x2B)
        XCTAssertEqual(aze0Summary.packVoltageV, 368.13)
        XCTAssertEqual(aze0Summary.packCurrentA, -0.92)
        XCTAssertEqual(aze0Summary.hxPct, 79.97)
        XCTAssertEqual(aze0Summary.realSocPct, 56.29)
        XCTAssertEqual(aze0Summary.ahr, 73.38)

        XCTAssertEqual(LeafCANParser.group1Layout(length: 0x29), .ze0)
        XCTAssertEqual(LeafCANParser.group1Layout(length: 0x2B), .aze0)
        XCTAssertEqual(LeafCANParser.group1Layout(length: 0x35), .ze1)
        XCTAssertNil(LeafCANParser.group1Layout(length: 0x2C))
    }

    func testRangeBoundariesAcceptJustInsideAndRefuseJustOutside() {
        func ze1(_ voltage: Double, _ current: Double, _ soc: Double, _ ah: Double) -> LeafBatterySummary? {
            LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: voltage, currentA: current, socPct: soc, ampHours: ah))
        }
        XCTAssertNotNil(ze1(240, 0, 0, 15))
        XCTAssertNotNil(ze1(410, 599, 100, 220))
        XCTAssertNotNil(ze1(360, -599, 50, 80))
        XCTAssertNil(ze1(239.99, 0, 50, 80))
        XCTAssertNil(ze1(410.01, 0, 50, 80))
        XCTAssertNil(ze1(360, 600, 50, 80))
        XCTAssertNil(ze1(360, -600, 50, 80))
        XCTAssertNil(ze1(360, 0, 100.01, 80))
        XCTAssertNil(ze1(360, 0, 50, 14.99))
        XCTAssertNil(ze1(360, 0, 50, 220.01))

        let refused = LeafCaptures.ze1(voltageV: 125, currentA: 0, socPct: 50, ampHours: 80)
        XCTAssertNotNil(LeafCANParser.group1Refusal(refused))
        let described = LeafCANParser.describePollReply(command: "21 01", raw: LeafCaptures.elm(refused), expectedRxID: 0x7BB)
        XCTAssertTrue(described.hasPrefix("REFUSED:"))

        let lowHx = LeafCaptures.legacyGroup1(length: 0x29, voltageV: 360, currentA: 1, socPct: 50, ampHours: 80, hxPct: 0)
        let highHx = LeafCaptures.legacyGroup1(length: 0x2B, voltageV: 360, currentA: 1, socPct: 50, ampHours: 80, hxPct: 201)
        let keptHx = LeafCaptures.legacyGroup1(length: 0x29, voltageV: 360, currentA: 1, socPct: 50, ampHours: 80, hxPct: 200)
        XCTAssertNil(LeafCANParser.group1Refusal(lowHx))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(lowHx)?.hxPct)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup1(lowHx)?.packVoltageV, 360)
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(highHx)?.hxPct)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup1(highHx)?.realSocPct, 50)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup1(keptHx)?.hxPct, 200)

        XCTAssertEqual(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x07, 0xD0, 0x13, 0x88])?.sohPct, 50)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x4E, 0x20, 0x27, 0x10])?.hxPct, 200)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x4E, 0x20, 0x27, 0x10])?.sohPct, 100)
        XCTAssertNil(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x00, 0x00, 0x27, 0x10])?.hxPct)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x00, 0x00, 0x27, 0x10])?.sohPct, 100)
        XCTAssertNil(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x4E, 0x21, 0x27, 0x10])?.hxPct)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x4E, 0x21, 0x27, 0x10])?.sohPct, 100)
        XCTAssertNil(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x07, 0xD0, 0x13, 0x87]))
        XCTAssertNil(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x07, 0xD0, 0x27, 0x11]))
    }

    func testLiveStaleAndWakeUpSequences() {
        let now = Date(timeIntervalSince1970: 10_000)
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(LeafCaptures.ze1Spaced), now: now)
        XCTAssertEqual(store.state, .live)
        XCTAssertTrue(store.readout(generation: .ze1_40).showsValues)
        XCTAssertEqual(store.battery?.packVoltageV, 381.73)

        store.ingest(result: .failure(OBDTransportError.timeout), now: now.addingTimeInterval(1))
        store.ingest(result: .failure(OBDTransportError.timeout), now: now.addingTimeInterval(2))
        XCTAssertEqual(store.state, .live)
        store.ingest(result: .failure(OBDTransportError.timeout), now: now.addingTimeInterval(3))
        XCTAssertEqual(store.state, .stale)
        let stale = store.readout(generation: .ze1_40)
        XCTAssertFalse(stale.showsValues)
        XCTAssertEqual(stale.soc, "—")

        let aged = TelemetryStore()
        aged.markReady()
        aged.ingest(result: .success(LeafCaptures.ze1Spaced), now: now)
        aged.tick(now: now.addingTimeInterval(15))
        XCTAssertEqual(aged.state, .stale)

        let refused = TelemetryStore()
        refused.markReady()
        refused.ingest(result: .success(LeafCaptures.elm(LeafCaptures.ze1(voltageV: 125, currentA: 0, socPct: 50, ampHours: 80))))
        XCTAssertEqual(refused.state, .parseError)
        XCTAssertNil(refused.battery)
        XCTAssertFalse(refused.readout(generation: .ze1_40).showsValues)

        let waking = TelemetryStore()
        waking.markReady()
        let frame = """
        7BB 10 2C 61 01 00 00 00 00
        7BB 21 00 00 00 00 00 00 00
        7BB 22 00 00 00 00 00 00 00
        7BB 23 00 00 00 00 00 00 00
        7BB 24 00 00 00 00 00 00 00
        7BB 25 00 00 00 00 00 00 00
        7BB 26 00 00 00
        >
        """
        waking.ingest(result: .success(frame))
        waking.ingest(result: .success(frame))
        XCTAssertNil(waking.statusHint)
        XCTAssertNotEqual(waking.state, .live)
        waking.ingest(result: .success(frame))
        XCTAssertEqual(waking.statusHint, "LBC answering wake-up layout (len 0x2C) — turn the car to READY")
        XCTAssertNotEqual(waking.state, .live)
    }
}
