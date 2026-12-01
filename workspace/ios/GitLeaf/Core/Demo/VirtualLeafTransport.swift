import Foundation

/// Fixed demo-snapshot figures. A real-car screenshot matched these, including the sine-wave power and latency.
public enum DemoLeafSnapshot {
    public static let realSocPct = 76.5
    public static let dashSocPct = 77.7
    public static let sohPct = 89.4
    public static let hxPct = 84.2
    public static let packVoltageV = 368.4
    public static let packCurrentA = 12.5
    public static let powerKw = 4.61
    public static let ahr = 99.3
    public static let rrPsi = 31.0

    public static func gids(maxGids: Int) -> Int {
        Int(Double(maxGids) * 0.765 * 0.894)
    }

    public static func remainingKwh(gids: Int, whPerGid: Double) -> Double {
        ((Double(gids) * whPerGid) / 1000.0 * 100).rounded() / 100
    }

    public static func wavePowerKw(tick: Int) -> Double {
        (sin(Double(tick) * 0.6) * 2.4 * 100).rounded() / 100
    }

    public static func currentAmps(powerKw: Double, packVoltageV: Double) -> Double {
        guard packVoltageV != 0 else { return 0 }
        return ((powerKw * 1000.0 / packVoltageV) * 100).rounded() / 100
    }

    public static func latencyMs(tick: Int) -> Int {
        12 + (tick % 6)
    }
}

/// The screenshot fingerprint. A connected session must not present these figures as live car data.
public enum DemoFingerprint {
    public static func matches(_ battery: LeafBatterySummary?) -> Bool {
        guard let battery else { return false }
        let gids = DemoLeafSnapshot.gids(maxGids: 502)
        let kwh = DemoLeafSnapshot.remainingKwh(gids: gids, whPerGid: 77.5)
        return battery.realSocPct == DemoLeafSnapshot.realSocPct
            && battery.dashSocPct == DemoLeafSnapshot.dashSocPct
            && (battery.gids == nil || battery.gids == gids)
            && (battery.remainingKwh == nil || battery.remainingKwh == kwh)
            && battery.powerKw == DemoLeafSnapshot.powerKw
            && battery.packVoltageV == DemoLeafSnapshot.packVoltageV
            && battery.packCurrentA == DemoLeafSnapshot.packCurrentA
            && (battery.sohPct == nil || battery.sohPct == DemoLeafSnapshot.sohPct)
            && (battery.hxPct == nil || battery.hxPct == DemoLeafSnapshot.hxPct)
            && battery.ahr == DemoLeafSnapshot.ahr
    }

    public static func matches(_ readings: CockpitReadings) -> Bool {
        let gids = DemoLeafSnapshot.gids(maxGids: 502)
        let kwh = DemoLeafSnapshot.remainingKwh(gids: gids, whPerGid: 77.5)
        return readings.realSocPct == DemoLeafSnapshot.realSocPct
            && readings.dashSocPct == DemoLeafSnapshot.dashSocPct
            && readings.gids == gids
            && readings.remainingKwh == kwh
            && readings.powerKw == DemoLeafSnapshot.powerKw
            && readings.packVoltageV == DemoLeafSnapshot.packVoltageV
            && readings.packCurrentA == DemoLeafSnapshot.packCurrentA
            && readings.sohPct == DemoLeafSnapshot.sohPct
            && readings.hxPct == DemoLeafSnapshot.hxPct
            && readings.ahr == DemoLeafSnapshot.ahr
    }
}

/// Built-in deterministic Virtual Nissan Leaf simulator so users can explore GitLeaf offline.
public final class VirtualLeafTransport: OBDTransport {
    public let name = "Virtual Leaf ZE1 (40 kWh)"
    public private(set) var isConnected = false
    private var txHeader: String = "79B"
    private var clearedDTCs = false

    public init() {}

    public func connect() async throws {
        try await Task.sleep(nanoseconds: 150_000_000)
        isConnected = true
    }

    public func disconnect() {
        isConnected = false
    }

    public func sendCommand(_ command: String) async throws -> String {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cmd == "ATZ" || cmd == "ATI" { return "ELM327 v1.5\r\n>" }
        if cmd == "STI" { return "STN2255 v5.6.5\r\n>" }
        if cmd.hasPrefix("ATSH") {
            txHeader = cmd.replacingOccurrences(of: "ATSH", with: "").trimmingCharacters(in: .whitespaces)
            return "OK\r\n>"
        }
        if cmd.hasPrefix("AT") || cmd.hasPrefix("ST") { return "OK\r\n>" }
        if cmd == "14 FF FF FF" || cmd == "14FFFFFF" {
            clearedDTCs = true
            return "7BB 01 54 00 00 00 00 00 00\r\n>"
        }
        return "OK\r\n>"
    }

    public func sampleSnapshot(generation: LeafGeneration) -> (LeafBatterySummary, LeafCellPack, LeafThermistors, LeafTPMS, LeafVCMState, [DTCEntry]) {
        let gids = DemoLeafSnapshot.gids(maxGids: generation.maxGids)
        let remKwh = DemoLeafSnapshot.remainingKwh(gids: gids, whPerGid: generation.whPerGid)
        let summary = LeafBatterySummary(
            packVoltageV: DemoLeafSnapshot.packVoltageV,
            packCurrentA: DemoLeafSnapshot.packCurrentA,
            powerKw: DemoLeafSnapshot.powerKw,
            hxPct: DemoLeafSnapshot.hxPct,
            realSocPct: DemoLeafSnapshot.realSocPct,
            dashSocPct: DemoLeafSnapshot.dashSocPct,
            ahr: DemoLeafSnapshot.ahr,
            sohPct: DemoLeafSnapshot.sohPct,
            gids: gids,
            remainingKwh: remKwh,
            qcCount: 47,
            l1L2Count: 812
        )
        var voltages: [Int] = []
        var shunts: [Bool] = []
        for i in 0..<96 {
            let base = 3838 + (i % 7) - 3
            voltages.append(i == 41 ? 3796 : base)
            shunts.append(i == 8 || i == 40 || i == 72)
        }
        let minMv = voltages.min() ?? 3796
        let maxMv = voltages.max() ?? 3841
        let avgMv = Double(voltages.reduce(0, +)) / 96.0
        let cells = LeafCellPack(
            voltagesMv: voltages,
            minMv: minMv,
            maxMv: maxMv,
            avgMv: (avgMv * 10).rounded() / 10,
            deltaMv: maxMv - minMv,
            weakCellIndices: [42],
            shuntActive: shunts
        )
        let temps = LeafThermistors(tempsC: [18.0, 19.0, 18.0, 17.0], minC: 17.0, maxC: 19.0, avgC: 18.0, heaterActive: false)
        let tpms = LeafTPMS(flPsi: 36.0, frPsi: 36.25, rlPsi: 35.5, rrPsi: DemoLeafSnapshot.rrPsi)
        let vcm = LeafVCMState(speedKmh: 0.0, gear: "P", ambientTempC: 14.5, odometerKm: 64_210, climateKw: 0.4)
        let dtcs: [DTCEntry] = clearedDTCs ? [] : [
            DTCEntry(ecu: "LBC", code: "P3173", statusByte: 0x09, description: "LBC Battery Cell Voltage Sensor Fault", severity: "CRITICAL"),
            DTCEntry(ecu: "BCM", code: "B26F2", statusByte: 0x08, description: "BCM Keyless Antenna Warning", severity: "INFO")
        ]
        return (summary, cells, temps, tpms, vcm, dtcs)
    }
}
