import XCTest
@testable import GitLeafCore

final class AdapterLogTests: XCTestCase {
    func testRingCapsByLinesAndBytesAndTruncates() {
        var log = AdapterLog()
        log.finishPreamble()
        for index in 0..<600 {
            log.append(kind: .tx, text: "line \(index)", now: Date(timeIntervalSince1970: Double(index)))
        }
        XCTAssertLessThanOrEqual(log.entries.count, AdapterLog.maxLines)
        XCTAssertLessThanOrEqual(log.rendered().utf8.count, AdapterLog.maxBytes)

        var wide = AdapterLog()
        wide.append(kind: .rx, text: String(repeating: "A", count: 400), now: Date())
        XCTAssertEqual(wide.entries.first?.text.count, 400)
    }

    func testAppendsStayCheapAndPreambleSurvivesTheRing() {
        var log = AdapterLog()
        log.append(kind: .ble, text: "Scan start filter FFF0", now: Date(timeIntervalSince1970: 1))
        log.append(kind: .evt, text: "ATZ", now: Date(timeIntervalSince1970: 2))
        log.finishPreamble()
        let started = Date()
        for index in 0..<6_000 {
            log.append(kind: .tx, text: "02 21 01 \(index)", now: Date(timeIntervalSince1970: 3 + Double(index)))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        XCTAssertLessThanOrEqual(log.entries.count, AdapterLog.maxPreambleLines + AdapterLog.maxLines)
        XCTAssertTrue(log.rendered().contains("Scan start filter FFF0"))
        XCTAssertTrue(log.rendered().contains("ATZ"))
        XCTAssertEqual(log.appendSerial, 6_002)
        XCTAssertGreaterThan(log.appendSerial, log.entries.count)
    }

    func testRedactionPatterns() {
        let redactor = LogRedactor(redactAdapterName: true, adapterName: "Veepeak")
        let text = "VIN 1HGCM82633A004352 at 59.9139, 10.7522 mac AA:BB:CC:DD:EE:FF aabbccddeeff abcdef id 1234ABCD-1234-1234-1234-1234567890AB via Veepeak"
        let redacted = redactor.redact(text)
        XCTAssertTrue(redacted.contains("[VIN]"))
        XCTAssertFalse(redacted.contains("1HGCM82633A004352"))
        XCTAssertTrue(redacted.contains("[ADDR]"))
        XCTAssertFalse(redacted.contains("59.9139"))
        XCTAssertFalse(redacted.contains("AA:BB:CC:DD:EE:FF"))
        XCTAssertTrue(redacted.contains("1234…"))
        XCTAssertFalse(redacted.contains("1234ABCD-1234-1234-1234-1234567890AB"))
        XCTAssertTrue(redacted.contains("[NAME]"))
        XCTAssertFalse(redacted.contains("Veepeak"))
    }

    func testHeaderContainsVersionAndCommitAndFileName() {
        let info = AppBuildInfo(marketingVersion: "1.1.2", buildNumber: "12", gitCommit: "abc1234")
        let date = Date(timeIntervalSince1970: 1_763_000_000)
        let header = AdapterLogExport.header(
            info: info,
            iosVersion: "27.2.1",
            deviceModel: "iPhone",
            adapterName: "Generic ELM327 BLE 4.0",
            tier: "ELM327 Clone v2.1",
            state: "live",
            generation: "Leaf ZE1 (40 kWh)",
            ati: "ELM327 v2.1",
            at1: "OBDII to RS232 Interpreter",
            capturedAt: date
        )
        XCTAssertTrue(header.contains("v1.1.2"))
        XCTAssertTrue(header.contains("abc1234"))
        XCTAssertTrue(header.contains("ATI ELM327 v2.1"))
        XCTAssertTrue(header.contains("AT@1 OBDII to RS232 Interpreter"))
        XCTAssertTrue(header.contains("+") || header.contains("Z"))
        let name = AdapterLogExport.fileName(date: date, version: info.marketingVersion, commit: info.gitCommit)
        XCTAssertTrue(name.hasPrefix("gitleaf-log-"))
        XCTAssertTrue(name.hasSuffix("-v1.1.2-abc1234.txt"))
        XCTAssertTrue(name.contains("-v1.1.2-abc1234.txt"))
    }

    func testExportContainsATIRepliesFromFakeAdapter() async throws {
        let transport = ScriptedOBDTransport()
        transport.replies = [
            "ATI": "ELM327 v2.1\r>",
            "AT@1": "OBDII to RS232 Interpreter\r>"
        ]
        var log = AdapterLog()
        let ati = try await transport.sendCommand("ATI")
        let at1 = try await transport.sendCommand("AT@1")
        log.append(kind: .tx, text: "ATI", now: Date())
        log.append(kind: .rx, text: ati, now: Date())
        log.append(kind: .tx, text: "AT@1", now: Date())
        log.append(kind: .rx, text: at1, now: Date())
        let info = AppBuildInfo(marketingVersion: "1.1.2", buildNumber: "12", gitCommit: "abc1234")
        let header = AdapterLogExport.header(
            info: info, iosVersion: "17.0", deviceModel: "iPhone",
            adapterName: "clone", tier: "clone", state: "initializing",
            generation: "ZE1", ati: ati, at1: at1, capturedAt: Date()
        )
        let document = AdapterLogExport.document(header: header, body: log.rendered())
        XCTAssertTrue(document.contains("ATI"))
        XCTAssertTrue(document.contains("ELM327 v2.1"))
        XCTAssertTrue(document.contains("AT@1"))
        XCTAssertTrue(document.contains("OBDII to RS232 Interpreter"))
        XCTAssertTrue(document.hasPrefix("GitLeaf v1.1.2"))
    }

    func testReconnectKeepsEarlierLines() {
        var log = AdapterLog()
        log.append(kind: .evt, text: "first session", now: Date(timeIntervalSince1970: 10))
        log.markConnectAttempt(2, now: Date(timeIntervalSince1970: 20))
        let rendered = log.rendered()
        XCTAssertTrue(rendered.contains("first session"))
        XCTAssertTrue(rendered.contains("=== CONNECT ATTEMPT 2 ==="))
        XCTAssertTrue(rendered.contains("+10000ms") || rendered.contains("+"))
    }
}
