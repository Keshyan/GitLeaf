import XCTest
@testable import GitLeafCore

final class LogCaptureTests: XCTestCase {
    func testMarksSurviveEvictionAndAppearInTheHeader() {
        var log = AdapterLog()
        log.finishPreamble()
        log.addMark("READY", now: Date(timeIntervalSince1970: 1))
        let filler = String(repeating: "B", count: 2_000)
        for index in 0..<6_000 {
            log.append(kind: .tx, text: "\(filler) \(index)", now: Date(timeIntervalSince1970: Double(index + 2)))
        }
        XCTAssertLessThanOrEqual(log.entries.count, AdapterLog.maxPreambleLines + AdapterLog.maxLines)
        XCTAssertTrue(log.marks.contains("MARK: READY"))
        let info = AppBuildInfo(marketingVersion: "1.1.2", buildNumber: "30", gitCommit: "abc1234")
        let header = AdapterLogExport.header(
            info: info, iosVersion: "17", deviceModel: "iPhone", adapterName: "a",
            tier: "t", state: "live", generation: "ZE1", ati: "", at1: "",
            capturedAt: Date(timeIntervalSince1970: 10), events: log.marks
        )
        XCTAssertTrue(header.contains("EVENTS"))
        XCTAssertTrue(header.contains("MARK: READY"))
        XCTAssertTrue(header.contains("ATRV = OBD-port voltage as measured by the adapter"))
    }

    func testConsecutiveExportsHaveDistinctNames() {
        let info = AppBuildInfo(marketingVersion: "1.1.2", buildNumber: "30", gitCommit: "abc1234")
        let firstDate = Date(timeIntervalSince1970: 1_700_000_000)
        let secondDate = firstDate.addingTimeInterval(0.01)
        let firstName = AdapterLogExport.fileName(date: firstDate, version: info.marketingVersion, commit: info.gitCommit)
        let secondName = AdapterLogExport.fileName(date: secondDate, version: info.marketingVersion, commit: info.gitCommit)
        XCTAssertNotEqual(firstName, secondName)
        XCTAssertTrue(firstName.hasPrefix("gitleaf-log-"))
        XCTAssertTrue(secondName.hasSuffix("-v1.1.2-abc1234.txt"))
        var log = AdapterLog()
        log.append(kind: .evt, text: "before", now: firstDate)
        let first = log.rendered()
        log.append(kind: .evt, text: "after", now: secondDate)
        let second = log.rendered()
        XCTAssertFalse(first.contains("after"))
        XCTAssertTrue(second.contains("after"))
    }

    func testTimingLineAndATRVFormat() async throws {
        let transport = ScriptedOBDTransport()
        transport.replies = ["ATRV": "12.4V\r>"]
        let reply = try await transport.sendCommand("ATRV")
        let line = try XCTUnwrap(ATRVSchedule.logLine(reply: reply))
        XCTAssertEqual(line, "12V(ATRV)=12.4V")
        XCTAssertNil(ATRVSchedule.logLine(reply: "?\r>"))
        XCTAssertNil(ATRVSchedule.logLine(reply: "ERROR\r>"))
        let started = Date(timeIntervalSince1970: 10)
        XCTAssertTrue(ATRVSchedule.isDue(lastAt: nil, now: started))
        XCTAssertFalse(ATRVSchedule.isDue(lastAt: started, now: started.addingTimeInterval(30)))
        XCTAssertTrue(ATRVSchedule.isDue(lastAt: started, now: started.addingTimeInterval(60)))
        let cycle = PollTimingLog.cycle(milliseconds: 840, commands: 6, timeouts: 1)
        XCTAssertEqual(cycle, "poll 840ms commands=6 timeouts=1")
        var log = AdapterLog()
        log.append(kind: .evt, text: cycle, now: started)
        log.append(kind: .evt, text: PollTimingLog.command(name: "ATRV", milliseconds: 40), now: started)
        log.append(kind: .evt, text: line, now: started)
        XCTAssertTrue(log.rendered().contains("cmd ATRV 40ms"))
        XCTAssertTrue(log.rendered().contains("12V(ATRV)=12.4V"))
    }
}
