import XCTest
@testable import GitLeafCore

enum LeafCaptures {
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
        XCTAssertEqual(LeafCANParser.describePollReply(command: "21 01", raw: LeafCaptures.ze1Spaced, expectedRxID: 0x7BB), "decoded 21 01 OK len=53 layout=ZE1")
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

    func testGroup61OffsetsAreHxThenSOH() {
        let payload: [UInt8] = [0x61, 0x61, 0x25, 0xB2, 0x23, 0xA0, 0x0A, 0x00]
        let health = LeafCANParser.decodeLBCGroup61(payload)
        XCTAssertEqual(health?.hxPct, 96.5)
        XCTAssertEqual(health?.sohPct, 91.2)
        XCTAssertNil(LeafCANParser.decodeTPMS([0x61, 0x02, 0x01, 0x02, 0x03, 0x04]))
    }
}
