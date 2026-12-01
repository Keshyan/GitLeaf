import XCTest
@testable import GitLeafCore

enum LeafCaptures {
    /// ZE0 is `0x29` and AZE0 is `0x2B`. Hx is bytes 28–29 on both.
    static func legacyGroup1(length: Int, voltageV: Double, currentA: Double, socPct: Double, ampHours: Double, hxPct: Double) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: length)
        payload[0] = 0x61
        payload[1] = 0x01
        let currentBits = UInt32(bitPattern: Int32((currentA * 1024).rounded()))
        payload[2] = UInt8((currentBits >> 24) & 0xFF)
        payload[3] = UInt8((currentBits >> 16) & 0xFF)
        payload[4] = UInt8((currentBits >> 8) & 0xFF)
        payload[5] = UInt8(currentBits & 0xFF)
        let volts = UInt16((voltageV * 100).rounded())
        payload[20] = UInt8(volts >> 8)
        payload[21] = UInt8(volts & 0xFF)
        let hx = UInt16((hxPct * 100).rounded())
        payload[28] = UInt8(hx >> 8)
        payload[29] = UInt8(hx & 0xFF)
        let soc = UInt32(max(0, (socPct * 10000).rounded()))
        payload[31] = UInt8((soc >> 16) & 0xFF)
        payload[32] = UInt8((soc >> 8) & 0xFF)
        payload[33] = UInt8(soc & 0xFF)
        let ah = UInt32(max(0, (ampHours * 10000).rounded()))
        payload[35] = UInt8((ah >> 16) & 0xFF)
        payload[36] = UInt8((ah >> 8) & 0xFF)
        payload[37] = UInt8(ah & 0xFF)
        return payload
    }

    static func ze1(voltageV: Double, currentA: Double, socPct: Double, ampHours: Double) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 0x35)
        payload[0] = 0x61
        payload[1] = 0x01
        let currentBits = UInt32(bitPattern: Int32((currentA * 1024).rounded()))
        payload[2] = UInt8((currentBits >> 24) & 0xFF)
        payload[3] = UInt8((currentBits >> 16) & 0xFF)
        payload[4] = UInt8((currentBits >> 8) & 0xFF)
        payload[5] = UInt8(currentBits & 0xFF)
        let volts = UInt16((voltageV * 100).rounded())
        payload[20] = UInt8(volts >> 8)
        payload[21] = UInt8(volts & 0xFF)
        let soc = UInt32(max(0, (socPct * 10000).rounded()))
        payload[33] = UInt8((soc >> 16) & 0xFF)
        payload[34] = UInt8((soc >> 8) & 0xFF)
        payload[35] = UInt8(soc & 0xFF)
        let ah = UInt32(max(0, (ampHours * 10000).rounded()))
        payload[37] = UInt8((ah >> 16) & 0xFF)
        payload[38] = UInt8((ah >> 8) & 0xFF)
        payload[39] = UInt8(ah & 0xFF)
        return payload
    }

    static func elm(_ payload: [UInt8]) -> String {
        var lines: [String] = []
        let total = payload.count
        var first = [UInt8(0x10 | UInt8((total >> 8) & 0x0F)), UInt8(total & 0xFF)]
        first.append(contentsOf: payload.prefix(6))
        lines.append("7BB " + first.map { String(format: "%02X", $0) }.joined(separator: " "))
        var offset = 6
        var seq = 1
        while offset < total {
            let end = min(offset + 7, total)
            var frame = [UInt8(0x20 | UInt8(seq & 0x0F))]
            frame.append(contentsOf: payload[offset..<end])
            lines.append("7BB " + frame.map { String(format: "%02X", $0) }.joined(separator: " "))
            offset = end
            seq += 1
        }
        return lines.joined(separator: "\r") + "\r>"
    }

    /// OVMS ZE1 `PollReply_Battery` capture (`vehicle_nissanleaf.cpp`), spaced ATH1 lines.
    static let ze1Spaced = """
    7BB 10 35 61 01 FF FF FC 18
    7BB 21 02 AF FF FF FB 62 FF
    7BB 22 FF F0 DD 0B 1C 30 D4
    7BB 23 95 1D 33 06 03 95 00
    7BB 24 01 70 00 26 9A 00 0C
    7BB 25 44 B5 00 11 0B B8 80
    7BB 26 00 01 FF FF FB 62 FF
    7BB 27 FF FC AA 01 AD FF FF
    >
    """

    /// Same first frame with ATS0 spaces removed.
    static let ze1CompactFirst = "7BB10356101FFFFFC18"

    /// OVMS ZE0 sample 1, reply_data plus the `61 01` header, length 0x29.
    static let ze0Spaced = """
    7BB 10 29 61 01 00 00 02 0D
    7BB 21 02 87 00 00 03 63 FF
    7BB 22 FF FF FF 00 1C 2A F8
    7BB 23 9A 89 2E 4B 03 A4 00
    7BB 24 5C 26 9A 00 0E CF 81
    7BB 25 00 09 D7 B0 80 00 01
    >
    """

    /// OVMS AZE0 sample, reply_data plus the `61 01` header, length 0x2B.
    static let aze0Spaced = """
    7BB 10 2B 61 01 FF FF FC 4E
    7BB 21 02 8A FF FF FF 46 FF
    7BB 22 FF FF FF 12 90 2A F8
    7BB 23 8F CD 32 DE 03 8B 00
    7BB 24 5C 1F 3D 00 08 96 C6
    7BB 25 00 0B 32 90 80 00 01
    7BB 26 00 00
    >
    """

    /// ZE1-length frame whose voltage, current, SoC and Ah are the demo snapshot.
    static let demoFigureZE1 = """
    7BB 10 35 61 01 00 00 32 00
    7BB 21 00 00 00 00 00 00 00
    7BB 22 00 00 00 00 00 00 00
    7BB 23 8F E8 00 00 00 00 00
    7BB 24 00 00 00 00 00 00 0B
    7BB 25 AC 48 00 0F 26 E8 00
    7BB 26 00 00 00 00 00 00 00
    7BB 27 00 00 00 00 00
    >
    """
}

final class LeafCaptureTests: XCTestCase {
    func testCompactHeadedLineParsesLikeThePythonCore() throws {
        let frames = ISOTPAssembler().parseELMLines(LeafCaptures.ze1CompactFirst, expectedRxID: 0x7BB)
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0], [0x10, 0x35, 0x61, 0x01, 0xFF, 0xFF, 0xFC, 0x18])

        let spaced = ISOTPAssembler().parseELMLines("7BB 10 35 61 01 FF FF FC 18", expectedRxID: 0x7BB)
        XCTAssertEqual(spaced, frames)

        let headerless = ISOTPAssembler().parseELMLines("10 35 61 01 FF FF FC 18")
        XCTAssertEqual(headerless.first?.first, 0x10)
    }

    func testOVMSZE1CaptureDecodesPublishedValues() throws {
        let payload = try ISOTPAssembler().assemble(rawELMResponse: LeafCaptures.ze1Spaced, expectedRxID: 0x7BB)
        XCTAssertEqual(payload.count, 0x35)
        XCTAssertNil(LeafCANParser.group1Layout(length: 0x2C))
        let summary = try XCTUnwrap(LeafCANParser.decodeLBCGroup1(payload))
        XCTAssertEqual(summary.packVoltageV, 381.73)
        XCTAssertEqual(summary.packCurrentA, -0.98)
        XCTAssertEqual(summary.realSocPct, 80.4)
        XCTAssertEqual(summary.ahr, 111.71)
        XCTAssertNil(summary.hxPct)
        XCTAssertNil(summary.sohPct)
        XCTAssertNil(summary.gids)
        let described = LeafCANParser.describePollReply(command: "21 01", raw: LeafCaptures.ze1Spaced, expectedRxID: 0x7BB)
        XCTAssertTrue(described.contains("decoded 21 01 OK"))
        XCTAssertTrue(described.contains("V=381.73"))
        XCTAssertTrue(described.contains("SoC=80.40"))
        XCTAssertTrue(described.contains("Ah=111.71"))
        XCTAssertTrue(described.contains("raw="))
    }

    func testAZE0CaptureUsesTheShorterLayout() throws {
        let payload = try ISOTPAssembler().assemble(rawELMResponse: LeafCaptures.aze0Spaced, expectedRxID: 0x7BB)
        XCTAssertEqual(payload.count, 0x2B)
        let summary = try XCTUnwrap(LeafCANParser.decodeLBCGroup1(payload))
        XCTAssertEqual(summary.packVoltageV, 368.13)
        XCTAssertEqual(summary.packCurrentA, -0.92)
        XCTAssertEqual(summary.hxPct, 79.97)
        XCTAssertEqual(summary.realSocPct, 56.29)
        XCTAssertEqual(summary.ahr, 73.38)
    }

    func testWakeupLengthIsNotLive() throws {
        var bytes = [UInt8](repeating: 0, count: 0x2C)
        bytes[0] = 0x61
        bytes[1] = 0x01
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(bytes))
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success("""
        7BB 10 2C 61 01 00 00 00 00
        7BB 21 00 00 00 00 00 00 00
        7BB 22 00 00 00 00 00 00 00
        7BB 23 00 00 00 00 00 00 00
        7BB 24 00 00 00 00 00 00 00
        7BB 25 00 00 00 00 00 00 00
        7BB 26 00 00 00
        >
        """))
        XCTAssertNotEqual(store.state, .live)
        XCTAssertEqual(store.state, .waitingForData)
    }

    func testZE0CaptureDecodesTheFirstOVMSSample() throws {
        let payload = try ISOTPAssembler().assemble(rawELMResponse: LeafCaptures.ze0Spaced, expectedRxID: 0x7BB)
        XCTAssertEqual(payload.count, 0x29)
        let summary = try XCTUnwrap(LeafCANParser.decodeLBCGroup1(payload))
        XCTAssertEqual(summary.packVoltageV, 395.61)
        XCTAssertEqual(summary.packCurrentA, 0.51)
        XCTAssertEqual(summary.realSocPct, 97.06)
        XCTAssertEqual(summary.ahr, 64.5)
        XCTAssertEqual(summary.hxPct, 98.82)
    }

    func testPersistentWakeupLayoutAsksForReady() {
        let store = TelemetryStore()
        store.markReady()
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
        store.ingest(result: .success(frame))
        store.ingest(result: .success(frame))
        XCTAssertNil(store.statusHint)
        store.ingest(result: .success(frame))
        XCTAssertEqual(store.statusHint, "LBC answering wake-up layout (len 0x2C) — turn the car to READY")
        XCTAssertNotEqual(store.state, .live)
    }

    func testFailedGroup61KeepsThePreviousHealth() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(LeafCaptures.ze1Spaced))
        store.mergeGroup61(hxPct: 96.5, sohPct: 91.2)
        store.beginPoll()
        store.ingest(result: .success(LeafCaptures.ze1Spaced))
        XCTAssertEqual(store.battery?.hxPct, 96.5)
        XCTAssertEqual(store.battery?.sohPct, 91.2)
        XCTAssertEqual(store.battery?.packVoltageV, 381.73)
    }

    func testScanAllNeverAutoConnects() {
        XCTAssertEqual(BLESelectionPolicy.decide(matched: true, scanAll: false), .connect)
        XCTAssertEqual(BLESelectionPolicy.decide(matched: false, scanAll: false), .ignore)
        XCTAssertEqual(BLESelectionPolicy.decide(matched: true, scanAll: true), .listOnly)
        XCTAssertEqual(BLESelectionPolicy.decide(matched: false, scanAll: true), .listOnly)
    }

    /// Synthetic 8-byte fixture, not a car capture. OVMS and Battery-Emulator publish the
    /// `21 61` offsets (`PollReply_BMS_SOH`) but not a full 329-byte hex dump.
    func testGroup61OffsetsAreHxThenSOH() {
        let payload: [UInt8] = [0x61, 0x61, 0x25, 0xB2, 0x23, 0xA0, 0x0A, 0x00]
        let health = LeafCANParser.decodeLBCGroup61(payload)
        XCTAssertEqual(health?.hxPct, 96.5, "synthetic fixture, not a field capture")
        XCTAssertEqual(health?.sohPct, 91.2, "synthetic fixture, not a field capture")
        XCTAssertNil(LeafCANParser.decodeTPMS([0x61, 0x02, 0x01, 0x02, 0x03, 0x04]))
    }

    func testImplausibleGroup1IsRefusedAndNotLive() {
        let wild = LeafCaptures.ze1(voltageV: 125, currentA: -0.98, socPct: 0.04, ampHours: 0.99)
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(wild))
        XCTAssertNotNil(LeafCANParser.group1Refusal(wild))
        let text = LeafCaptures.elm(wild)
        let described = LeafCANParser.describePollReply(command: "21 01", raw: text, expectedRxID: 0x7BB)
        XCTAssertTrue(described.hasPrefix("REFUSED:"))
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(text))
        XCTAssertEqual(store.state, .parseError)
        XCTAssertNil(store.battery)
        XCTAssertNotEqual(store.state, .live)
    }

    func testMeasurementBoundaries() {
        XCTAssertNotNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 240, currentA: 0, socPct: 0, ampHours: 15)))
        XCTAssertNotNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 410, currentA: 599, socPct: 100, ampHours: 220)))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 239.99, currentA: 0, socPct: 50, ampHours: 80)))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 410.01, currentA: 0, socPct: 50, ampHours: 80)))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 360, currentA: 600, socPct: 50, ampHours: 80)))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 360, currentA: -600, socPct: 50, ampHours: 80)))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 360, currentA: 0, socPct: 100.01, ampHours: 80)))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 360, currentA: 0, socPct: 150, ampHours: 80)))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 360, currentA: 0, socPct: 50, ampHours: 14.99)))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(LeafCaptures.ze1(voltageV: 360, currentA: 0, socPct: 50, ampHours: 220.01)))
        let droppedHx = LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x4E, 0x21, 0x13, 0x88])
        XCTAssertNil(droppedHx?.hxPct)
        XCTAssertEqual(droppedHx?.sohPct, 50)
        XCTAssertNotNil(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x07, 0xD0, 0x13, 0x88]))
        XCTAssertEqual(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x4E, 0x20, 0x27, 0x10])?.hxPct, 200)
        XCTAssertNil(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x4E, 0x21, 0x27, 0x10])?.hxPct)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x4E, 0x21, 0x27, 0x10])?.sohPct, 100)
        XCTAssertNil(LeafCANParser.decodeLBCGroup61([0x61, 0x61, 0x0B, 0xB8, 0x13, 0x87]))
    }

    func testKeptAgeAppearsOnlyAfterAMissedGroup61() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(LeafCaptures.ze1Spaced))
        store.mergeGroup61(hxPct: 96.5, sohPct: 91.2, now: Date().addingTimeInterval(-10))
        XCTAssertFalse(store.readout(generation: .ze1_40).renderedLines.joined(separator: "\n").contains("kept"))
        store.noteGroup61Missed()
        XCTAssertTrue(store.readout(generation: .ze1_40).renderedLines.joined(separator: "\n").contains("kept"))
    }

    func testExplicitPickIsNotTheSavedAdapter() {
        let picked = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        let saved = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        XCTAssertEqual(BLESessionPlan.target(picked: picked, saved: saved, scanAll: true), .explicitPick(picked))
        XCTAssertEqual(BLESessionPlan.target(picked: nil, saved: saved, scanAll: false), .savedDevice(saved))
        XCTAssertEqual(BLESessionPlan.target(picked: nil, saved: saved, scanAll: true), .scan)
        let withSaved = BLESessionPlan.budgetSeconds(scanningAll: false, includesSavedConnect: true)
        let without = BLESessionPlan.budgetSeconds(scanningAll: false, includesSavedConnect: false)
        XCTAssertEqual(withSaved - without, OBDTiming.bleConnectSeconds)
        XCTAssertFalse(BLESessionPlan.callbackMatches(tracked: saved, event: picked))
        XCTAssertTrue(BLESessionPlan.callbackMatches(tracked: picked, event: picked))
        XCTAssertTrue(BLESessionPlan.ignoresDisconnect(cancelled: saved, event: saved))
        XCTAssertFalse(BLESessionPlan.ignoresDisconnect(cancelled: saved, event: picked))
        XCTAssertFalse(BLESessionPlan.ignoresDisconnect(cancelled: nil, event: saved))
    }

    func testGroup1DropsOutOfRangeHxAndStaysLive() {
        let high = LeafCaptures.legacyGroup1(length: 0x29, voltageV: 360, currentA: 1, socPct: 50, ampHours: 80, hxPct: 201)
        let zero = LeafCaptures.legacyGroup1(length: 0x2B, voltageV: 360, currentA: 1, socPct: 50, ampHours: 80, hxPct: 0)
        let kept = LeafCaptures.legacyGroup1(length: 0x29, voltageV: 360, currentA: 1, socPct: 50, ampHours: 80, hxPct: 200)
        XCTAssertNil(LeafCANParser.group1Refusal(high))
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(high)?.hxPct)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup1(high)?.packVoltageV, 360)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup1(high)?.realSocPct, 50)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup1(high)?.ahr, 80)
        XCTAssertNil(LeafCANParser.decodeLBCGroup1(zero)?.hxPct)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup1(zero)?.ahr, 80)
        XCTAssertEqual(LeafCANParser.decodeLBCGroup1(kept)?.hxPct, 200)
        let described = LeafCANParser.describePollReply(command: "21 01", raw: LeafCaptures.elm(high), expectedRxID: 0x7BB)
        XCTAssertFalse(described.hasPrefix("REFUSED:"))
        XCTAssertTrue(described.contains("Hx=—"))
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(LeafCaptures.elm(high)))
        XCTAssertEqual(store.state, .live)
        XCTAssertNil(store.battery?.hxPct)
        XCTAssertNotNil(store.lastDecodeAt)
        store.ingest(result: .failure(OBDTransportError.timeout))
        store.ingest(result: .failure(OBDTransportError.timeout))
        store.ingest(result: .failure(OBDTransportError.timeout))
        XCTAssertEqual(store.state, .stale)
        XCTAssertNotNil(store.lastDecodeAt)
        XCTAssertFalse(CockpitStateMachine.countsAsLive(store.state))
        XCTAssertTrue(CockpitStateMachine.countsAsLive(.live))
        store.notePollProblem("Poll error: timed out")
        store.tick()
        XCTAssertEqual(store.statusHint, "Poll error: timed out")
        let readout = store.readout(generation: .ze1_40)
        XCTAssertEqual(readout.stateText, "Stale")
        XCTAssertEqual(readout.statusDetail, "Poll error: timed out")
        XCTAssertFalse(readout.stateText.contains("Poll error"))
    }

    func testTripStartedLiveIsSavedAfterGoingStale() {
        let store = TelemetryStore()
        store.markReady()
        store.ingest(result: .success(LeafCaptures.ze1Spaced))
        XCTAssertEqual(store.state, .live)
        XCTAssertFalse(store.demoEnabled)
        let liveSoc = store.battery?.realSocPct ?? -1
        let started = Date(timeIntervalSince1970: 1_000)
        store.ingest(result: .failure(OBDTransportError.timeout))
        store.ingest(result: .failure(OBDTransportError.timeout))
        store.ingest(result: .failure(OBDTransportError.timeout))
        XCTAssertEqual(store.state, .stale)
        let outcome = TripClose.close(
            startedInDemo: false,
            endingInDemo: store.demoEnabled,
            startedAt: started,
            endedAt: Date(timeIntervalSince1970: 1_200),
            startSocPct: liveSoc,
            endSocPct: store.battery?.realSocPct ?? -1,
            startRemainingKwh: store.battery?.remainingKwh,
            endRemainingKwh: store.battery?.remainingKwh,
            startOdometerKm: nil,
            endOdometerKm: store.vcm?.odometerKm,
            ambientTempC: store.vcm?.ambientTempC ?? 0,
            odometerAvailable: false
        )
        guard case .saved(let trip) = outcome else {
            return XCTFail("a trip stopped while stale keeps the last live reading")
        }
        XCTAssertTrue(trip.fromLiveAdapter)
        XCTAssertEqual(trip.endSocPct, liveSoc)
        XCTAssertEqual(trip.startSocPct, liveSoc)
        let mixed = TripClose.close(
            startedInDemo: false,
            endingInDemo: true,
            startedAt: started,
            endedAt: started,
            startSocPct: liveSoc,
            endSocPct: liveSoc,
            startRemainingKwh: nil,
            endRemainingKwh: nil,
            startOdometerKm: nil,
            endOdometerKm: nil,
            ambientTempC: 0,
            odometerAvailable: false
        )
        if case .discardMixedSources = mixed {
        } else {
            XCTFail("mixing a live start with demo data still discards the trip")
        }
    }

    func testMissingVehicleTelemetryIsADash() {
        XCTAssertEqual(CockpitDisplay.vehicleReading(showsValues: true, text: nil), "—")
        XCTAssertEqual(CockpitDisplay.vehicleReading(showsValues: true, text: "64210 km"), "64210 km")
        XCTAssertEqual(CockpitDisplay.vehicleReading(showsValues: false, text: "64210 km"), "—")
    }
}
