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
            (CockpitStateMachine.Input(link: .ready, hasDecodedSample: true, lastDecodeAt: now, now: now, readingsMatchDemoSeed: true), .waitingForData),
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
            let text = CockpitDisplay.readout(state: state, readings: demoSeed).renderedLines.joined(separator: "\n")
            for literal in forbidden {
                XCTAssertFalse(text.contains(literal), "\(state) rendered \(literal)")
            }
        }
        let live = CockpitDisplay.readout(state: .live, readings: liveReadings).renderedLines.joined(separator: "\n")
        XCTAssertTrue(live.contains("54.2"))
        let demo = CockpitDisplay.readout(state: .demo, readings: demoSeed).renderedLines.joined(separator: "\n")
        XCTAssertTrue(demo.contains("76.5"))
        XCTAssertTrue(demo.contains("Low Tire"))
    }

    func testLiveWithSeedValues() {
        let now = Date(timeIntervalSince1970: 1_000)
        let seeded = CockpitStateMachine.state(for: CockpitStateMachine.Input(
            link: .ready,
            hasDecodedSample: true,
            lastDecodeAt: now,
            now: now,
            readingsMatchDemoSeed: true
        ))
        XCTAssertNotEqual(seeded, .live)
        XCTAssertNotEqual(seeded, .demo)

        let store = TelemetryStore()
        store.beginConnect()
        store.beginInitialize()
        store.markReady()
        let snap = VirtualLeafTransport().sampleSnapshot(generation: .ze1_40)
        store.updateBattery(snap.0)
        store.applyTemps(snap.2)
        store.applyVCM(snap.4)
        store.ingest(result: .success("7BB 06 61 0E 7C 7D 7E 7C 00\r>"))
        XCTAssertNotEqual(store.state, .live)
        XCTAssertNil(store.battery)
        let text = store.readout(generation: .ze1_40).renderedLines.joined(separator: "\n")
        for literal in ["76.5", "77.7", "343", "26.58", "4.61", "368.4", "12.5", "89.4", "84.2", "99.3", "162", "Low Tire", "RR"] {
            XCTAssertFalse(text.contains(literal), text)
        }
        let liveText = CockpitDisplay.readout(state: .live, readings: CockpitReadings(
            realSocPct: snap.0.realSocPct, dashSocPct: snap.0.dashSocPct, gids: snap.0.gids,
            remainingKwh: snap.0.remainingKwh, powerKw: snap.0.powerKw, packVoltageV: snap.0.packVoltageV,
            packCurrentA: snap.0.packCurrentA, sohPct: snap.0.sohPct, hxPct: snap.0.hxPct, ahr: snap.0.ahr,
            tempAvgC: snap.2.avgC, rrPsi: snap.3.rrPsi, rangeKm: 162
        )).renderedLines.joined(separator: "\n")
        XCTAssertFalse(liveText.contains("76.5"))
        XCTAssertFalse(liveText.contains("Low Tire"))
    }
}
