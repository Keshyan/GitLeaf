import Foundation

/// Fields the car has actually answered. Nil means not decoded, never a placeholder zero.
public struct DecodedVehicle: Equatable, Sendable {
    public var gear: String?
    public var speedKmh: Double?
    public var ambientTempC: Double?
    public var odometerKm: Int?

    public init(gear: String? = nil, speedKmh: Double? = nil, ambientTempC: Double? = nil, odometerKm: Int? = nil) {
        self.gear = gear
        self.speedKmh = speedKmh
        self.ambientTempC = ambientTempC
        self.odometerKm = odometerKm
    }

    public var odometerKnown: Bool { odometerKm != nil }
}

public enum VCMMerge {
    /// Keeps a previous value only when the new reply did not include that field.
    public static func merge(previous: DecodedVehicle, decoded: DecodedVehicle) -> DecodedVehicle {
        DecodedVehicle(
            gear: decoded.gear ?? previous.gear,
            speedKmh: decoded.speedKmh ?? previous.speedKmh,
            ambientTempC: decoded.ambientTempC ?? previous.ambientTempC,
            odometerKm: decoded.odometerKm ?? previous.odometerKm
        )
    }
}

public enum VehicleFieldText {
    public static func ambient(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f °C", value)
    }

    public static func odometer(_ value: Int?) -> String {
        guard let value else { return "—" }
        return "\(value) km"
    }
}

public enum SOHSnapshotPolicy {
    public enum Decision: Equatable {
        case notLive
        case missingFields
        case saved(SOHSnapshot)
    }

    public static let notLiveMessage = "SOH snapshot was not saved: not live"
    public static let missingMessage = "SOH snapshot was not saved: SOH, Hx and Ah are required"
    public static let savedMessage = "SOH snapshot saved."

    /// A live battery with SOH, Hx and Ah is enough. Temperature and odometer stay nil when absent.
    public static func decide(
        isLive: Bool,
        sohPct: Double?,
        hxPct: Double?,
        ahr: Double?,
        packTempC: Double?,
        odometerKm: Int?,
        now: Date = Date()
    ) -> Decision {
        guard isLive else { return .notLive }
        guard let sohPct, let hxPct, let ahr else { return .missingFields }
        return .saved(SOHSnapshot(
            date: now,
            odometerKm: odometerKm,
            sohPct: sohPct,
            hxPct: hxPct,
            ahr: ahr,
            packTempC: packTempC,
            fromLiveAdapter: true
        ))
    }
}
