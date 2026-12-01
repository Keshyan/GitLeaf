import XCTest
@testable import GitLeafCore

final class CockpitStateMachineTests: XCTestCase {
    func testIdleWhenNothingIsConnected() {
        let state = CockpitStateMachine.state(for: CockpitStateMachine.Input())
        XCTAssertEqual(state, .idle)
        XCTAssertEqual(
            LiveDisplayPolicy.phase(realAdapterConnected: false, hasDecodedLiveBattery: false, demoTransportActive: false),
            .idle
        )
    }

    func testStateTable() {
        let now = Date(timeIntervalSince1970: 1_000)
        let rows: [(CockpitStateMachine.Input, CockpitConnectionState)] = [
            (CockpitStateMachine.Input(demoEnabled: true), .demo),
            (CockpitStateMachine.Input(link: .scanning), .scanning),
            (CockpitStateMachine.Input(link: .connecting), .connecting),
            (CockpitStateMachine.Input(link: .initializing), .initializing),
            (CockpitStateMachine.Input(link: .failed), .failed),
            (CockpitStateMachine.Input(link: .ready, sawNoData: true), .waitingForData),
            (CockpitStateMachine.Input(link: .ready, consecutiveFailures: 1), .noResponse),
            (CockpitStateMachine.Input(link: .ready, sawParseError: true), .parseError),
            (CockpitStateMachine.Input(link: .ready, hasDecodedSample: true, lastDecodeAt: now, now: now), .live),
            (CockpitStateMachine.Input(link: .ready, hasDecodedSample: true, consecutiveFailures: 3, lastDecodeAt: now, now: now), .stale),
            (CockpitStateMachine.Input(link: .ready, hasDecodedSample: true, lastDecodeAt: now.addingTimeInterval(-16), now: now), .stale)
        ]
        for (input, expected) in rows {
            XCTAssertEqual(CockpitStateMachine.state(for: input), expected)
        }
    }

    func testNonDemoStatesHideSeedLiterals() {
        let forbidden = ["76.5", "77.7", "343", "26.58", "4.61", "368.4", "12.5", "89.4", "84.2", "99.3", "162", "Low Tire", "RR"]
        let demoSeed = CockpitReadings(
            realSocPct: 76.5, dashSocPct: 77.7, gids: 343, remainingKwh: 26.58,
            powerKw: 4.61, packVoltageV: 368.4, packCurrentA: 12.5,
            sohPct: 89.4, hxPct: 84.2, ahr: 99.3,
            tempAvgC: 18, tempMinC: 17, tempMaxC: 19,
            flPsi: 36, frPsi: 36.25, rlPsi: 35.5, rrPsi: 31, rangeKm: 162
        )
        let liveReadings = CockpitReadings(
            realSocPct: 54.2, dashSocPct: 53.5, gids: 210, remainingKwh: 16.28,
            powerKw: 1.2, packVoltageV: 360, packCurrentA: 3.3,
            sohPct: 80, hxPct: 75, ahr: 90,
            tempAvgC: 22, tempMinC: 20, tempMaxC: 24,
            flPsi: 38, frPsi: 38, rlPsi: 37, rrPsi: 37, rangeKm: 100
        )
        for state in CockpitConnectionState.allCases where state != .demo {
            let readings = state == .live ? liveReadings : demoSeed
            let text = CockpitDisplay.readout(state: state, readings: readings).renderedLines.joined(separator: "\n")
            for literal in forbidden {
                XCTAssertFalse(text.contains(literal), "\(state) rendered \(literal)")
            }
        }
        let demo = CockpitDisplay.readout(state: .demo, readings: demoSeed).renderedLines.joined(separator: "\n")
        XCTAssertTrue(demo.contains("76.5"))
        XCTAssertTrue(demo.contains("Low Tire"))
    }
}
