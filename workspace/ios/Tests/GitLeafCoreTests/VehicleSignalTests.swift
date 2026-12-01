import XCTest
@testable import GitLeafCore

final class VehicleSignalTests: XCTestCase {
    func testOnlyGearDecodedLeavesTheRestBlank() {
        let merged = VCMMerge.merge(previous: DecodedVehicle(), decoded: DecodedVehicle(gear: "D"))
        XCTAssertEqual(merged.gear, "D")
        XCTAssertNil(merged.ambientTempC)
        XCTAssertNil(merged.odometerKm)
        XCTAssertFalse(merged.odometerKnown)
        XCTAssertEqual(VehicleFieldText.ambient(merged.ambientTempC), "—")
        XCTAssertEqual(VehicleFieldText.odometer(merged.odometerKm), "—")
    }

    func testDecodedZeroStaysZeroAndOdometerBecomesKnown() {
        let merged = VCMMerge.merge(
            previous: DecodedVehicle(gear: "P"),
            decoded: DecodedVehicle(ambientTempC: 0, odometerKm: 12)
        )
        XCTAssertEqual(merged.gear, "P")
        XCTAssertEqual(merged.ambientTempC, 0)
        XCTAssertEqual(VehicleFieldText.ambient(merged.ambientTempC), "0.0 °C")
        XCTAssertTrue(merged.odometerKnown)
        XCTAssertEqual(VehicleFieldText.odometer(merged.odometerKm), "12 km")
    }

    func testSOHSnapshotSavesWithoutVCMOrTemperature() {
        let now = Date(timeIntervalSince1970: 50)
        guard case .saved(let snap) = SOHSnapshotPolicy.decide(
            isLive: true, sohPct: 91, hxPct: 88, ahr: 100, packTempC: nil, odometerKm: nil, now: now
        ) else { return XCTFail("expected a snapshot") }
        XCTAssertNil(snap.packTempC)
        XCTAssertNil(snap.odometerKm)
        XCTAssertEqual(snap.sohPct, 91)
        XCTAssertEqual(SOHSnapshotPolicy.decide(isLive: false, sohPct: 91, hxPct: 88, ahr: 100, packTempC: 20, odometerKm: 1), .notLive)
    }

    func testTripWithoutOdometerHasNoDistance() {
        guard case .saved(let trip) = TripClose.close(
            startedInDemo: false,
            endingInDemo: false,
            startedAt: Date(timeIntervalSince1970: 1),
            endedAt: Date(timeIntervalSince1970: 2),
            startSocPct: 80,
            endSocPct: 70,
            startRemainingKwh: nil,
            endRemainingKwh: nil,
            startOdometerKm: nil,
            endOdometerKm: nil,
            ambientTempC: nil,
            odometerAvailable: false
        ) else { return XCTFail("expected a saved trip") }
        XCTAssertNil(trip.distanceKm)
        XCTAssertFalse(trip.distanceIsEstimated)
        XCTAssertNil(trip.ambientTempC)
        let csv = TelemetryExporter.tripsToCSV([trip])
        XCTAssertTrue(csv.contains(",80.0,70.0,"))
        XCTAssertFalse(csv.contains("0.00"))
        XCTAssertTrue(csv.hasSuffix(",") || csv.contains(",,"))
    }

    func testBuild29HistoryJSONStillDecodes() throws {
        let soh = """
        [{"id":"00000000-0000-0000-0000-000000000002","date":10,"odometerKm":12000,"sohPct":95,"hxPct":90,"ahr":110,"packTempC":21}]
        """.data(using: .utf8)!
        let snapshots = try JSONDecoder().decode([SOHSnapshot].self, from: soh)
        XCTAssertEqual(snapshots[0].odometerKm, 12_000)
        XCTAssertEqual(snapshots[0].packTempC, 21)
        XCTAssertEqual(snapshots[0].sohPct, 95)

        let trips = """
        [{"id":"00000000-0000-0000-0000-000000000003","startedAt":1,"endedAt":2,"distanceKm":4.5,"startSocPct":80,"endSocPct":70,"energyUsedKwh":1.2,"regenKwh":0.1,"ambientTempC":14,"distanceIsEstimated":false,"fromLiveAdapter":true}]
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode([TripRecord].self, from: trips)
        XCTAssertEqual(decoded[0].distanceKm, 4.5)
        XCTAssertEqual(decoded[0].ambientTempC, 14)
        XCTAssertEqual(decoded[0].endSocPct, 70)
    }
}
