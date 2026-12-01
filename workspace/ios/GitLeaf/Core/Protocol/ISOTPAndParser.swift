import Foundation

public enum ISOTPError: Error, LocalizedError {
    case emptyFrames
    case invalidPCI(UInt8)
    case sequenceMismatch(expected: UInt8, got: UInt8)
    case incompleteMessage(received: Int, expected: Int)

    public var errorDescription: String? {
        switch self {
        case .emptyFrames: return "No CAN frames received."
        case .invalidPCI(let byte): return String(format: "Unsupported ISO-TP PCI byte 0x%02X", byte)
        case .sequenceMismatch(let exp, let got): return "ISO-TP sequence mismatch (expected \(exp), got \(got))"
        case .incompleteMessage(let r, let e): return "Incomplete ISO-TP payload (\(r)/\(e) bytes)"
        }
    }
}

public struct ISOTPAssembler: Sendable {
    public init() {}

    public func assemble(rawELMResponse: String, expectedRxID: UInt16? = nil) throws -> [UInt8] {
        let frames = parseELMLines(rawELMResponse, expectedRxID: expectedRxID)
        return try assemble(frames: frames)
    }

    public func parseELMLines(_ raw: String, expectedRxID: UInt16? = nil) -> [[UInt8]] {
        let cleaned = raw.replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: ">", with: "")
        var headed: [[UInt8]] = []
        var headerless: [[UInt8]] = []

        for rawLine in cleaned.split(separator: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let upper = line.uppercased()
            if Self.isNoiseLine(upper) { continue }

            if line.count >= 2 && line[line.index(line.startIndex, offsetBy: 1)] == ":" {
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }

            let tokens = line.split(separator: " ").map(String.init)
            var arbID: UInt16?
            var hexPayload = ""

            if tokens.count >= 2, tokens[0].count == 3, let parsedID = UInt16(tokens[0], radix: 16) {
                arbID = parsedID
                hexPayload = tokens.dropFirst().joined()
            } else if tokens.count == 1,
                      tokens[0].count > 3,
                      tokens[0].count % 2 == 1,
                      Self.isHex(tokens[0]) {
                // Compact ATH1+ATS0 line: `7BB10356101FFFFFC18`.
                let token = tokens[0]
                arbID = UInt16(token.prefix(3), radix: 16)
                hexPayload = String(token.dropFirst(3))
            } else {
                hexPayload = tokens.joined()
            }

            if let expected = expectedRxID, let actual = arbID, actual != expected {
                continue
            }

            if let bytes = hexToBytes(hexPayload), !bytes.isEmpty {
                if arbID != nil {
                    headed.append(bytes)
                } else {
                    headerless.append(bytes)
                }
            }
        }
        if expectedRxID != nil && !headed.isEmpty {
            return headed
        }
        return headed + headerless
    }

    /// Clone adapters interleave status text with CAN frames. Those lines are not frames.
    public static func isNoiseLine(_ uppercasedLine: String) -> Bool {
        let upper = uppercasedLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if upper.isEmpty { return true }
        let exact: Set<String> = [
            "NO DATA", "STOPPED", "OK", "?", "BUFFER FULL", "CAN ERROR",
            "UNABLE TO CONNECT", "BUS BUSY", "BUS ERROR", "DATA ERROR",
            "FB ERROR", "ERROR", "ACT ALERT", "LV RESET"
        ]
        if exact.contains(upper) { return true }
        let prefixes = ["SEARCHING", "BUS INIT", "CAN ERROR", "UNABLE TO CONNECT", "BUFFER FULL"]
        return prefixes.contains { upper.hasPrefix($0) }
    }

    public func assemble(frames: [[UInt8]]) throws -> [UInt8] {
        guard let first = frames.first, !first.isEmpty else { throw ISOTPError.emptyFrames }
        let pciType = (first[0] & 0xF0) >> 4

        if pciType == 0x0 {
            let length = Int(first[0] & 0x0F)
            guard length > 0 && length <= first.count - 1 else { throw ISOTPError.invalidPCI(first[0]) }
            return Array(first[1..<(1 + length)])
        }

        if pciType == 0x1 {
            guard first.count >= 3 else { throw ISOTPError.invalidPCI(first[0]) }
            let totalLen = (Int(first[0] & 0x0F) << 8) | Int(first[1])
            var buffer = Array(first.dropFirst(2))
            var expectedSeq: UInt8 = 1

            for frame in frames.dropFirst() {
                if buffer.count >= totalLen { break }
                guard let pci = frame.first else { continue }
                let type = (pci & 0xF0) >> 4
                if type == 0x3 { continue }
                guard type == 0x2 else { throw ISOTPError.invalidPCI(pci) }
                let seq = pci & 0x0F
                guard seq == expectedSeq else {
                    throw ISOTPError.sequenceMismatch(expected: expectedSeq, got: seq)
                }
                buffer.append(contentsOf: frame.dropFirst())
                expectedSeq = (expectedSeq + 1) & 0x0F
            }

            guard buffer.count >= totalLen else {
                throw ISOTPError.incompleteMessage(received: buffer.count, expected: totalLen)
            }
            return Array(buffer.prefix(totalLen))
        }

        throw ISOTPError.invalidPCI(first[0])
    }

    private static func isHex(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isHexDigit }
    }

    private func hexToBytes(_ hex: String) -> [UInt8]? {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let b = UInt8(hex[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        return bytes
    }
}

/// Active Leaf queries for speed, gear, ambient temperature, and odometer.
/// Speed, gear, and ambient are VCM `0x797` / `0x79A`.
/// Odometer is the meter cluster `0x743` / `0x763` (`22 0E 01`); VCM does not serve it.
public enum LeafVehicleQuery {
    public static let vcmTxHeader = "ATSH 797"
    public static let meterTxHeader = "ATSH 743"
    public static let vcmRxID: UInt16 = 0x79A
    public static let meterRxID: UInt16 = 0x763
    public static let gear = "22 11 56"
    public static let speed = "22 12 1A"
    public static let ambient = "22 11 5D"
    public static let odometer = "22 0E 01"
}

public enum LeafCANParser {
    private static let knownDTCs: [String: (String, String)] = [
        "P3173": ("LBC Battery Cell Voltage Sensor Fault", "CRITICAL"),
        "P31E7": ("LBC HV Battery Insulation / Contactor Check", "CRITICAL"),
        "P312F": ("VCM Quick Charge Communication Error", "WARNING"),
        "C118C": ("ABS / Regenerative Braking Pressure Sensor", "WARNING"),
        "B26F2": ("BCM Keyless Antenna Warning", "INFO"),
        "U1000": ("CAN Communication Bus Timeout", "WARNING")
    ]

    public enum LBCGroup1Layout: String, Sendable {
        case ze0 = "ZE0"
        case aze0 = "AZE0"
        case ze1 = "ZE1"
    }

    /// `0x29` ZE0, `0x2B` AZE0, `0x35` ZE1. `0x2C` and every other length are not a live layout.
    public static func group1Layout(length: Int) -> LBCGroup1Layout? {
        switch length {
        case 0x29: return .ze0
        case 0x2B: return .aze0
        case 0x35: return .ze1
        default: return nil
        }
    }

    /// Pack figures a real Leaf can produce. Anything outside is a bad decode, not a live reading.
    /// Ah spans a worn 24 kWh pack through a 62 kWh pack.
    public enum MeasurementLimits {
        public static let minPackVoltageV = 240.0
        public static let maxPackVoltageV = 410.0
        public static let maxAbsCurrentA = 600.0
        public static let minAmpHours = 15.0
        public static let maxAmpHours = 220.0
        public static let minStateOfHealth = 50.0
        public static let maxStateOfHealth = 100.0
        /// Battery-Emulator keeps Hx when `0 < raw <= 20000` hundredths (200%).
        public static let minHx = 0.01
        public static let maxHx = 200.0
    }

    /// Why a structurally valid frame is not shown.
    public static func group1Refusal(_ payload: [UInt8]) -> String? {
        guard payload.count >= 2, payload[0] == 0x61, payload[1] == 0x01,
              let layout = group1Layout(length: payload.count) else { return nil }
        let currentA = Double(i32(payload, 2)) / 1024.0
        let voltageV = Double(u16(payload, 20)) / 100.0
        let socPct: Double
        let ahr: Double
        switch layout {
        case .ze0, .aze0:
            socPct = Double(u24(payload, 31)) / 10000.0
            ahr = Double(u24(payload, 35)) / 10000.0
        case .ze1:
            socPct = Double(u24(payload, 33)) / 10000.0
            ahr = Double(u24(payload, 37)) / 10000.0
        }
        // Hx outside 0–200% is dropped by the decoder. It does not refuse the rest of the frame.
        return refusal(voltageV: voltageV, currentA: currentA, socPct: socPct, ampHours: ahr, hxPct: nil, sohPct: nil)
    }

    /// SOH outside 50–100 refuses the group. Hx outside 0–200% is dropped and does not refuse SOH.
    public static func group61Refusal(_ payload: [UInt8]) -> String? {
        guard payload.count >= 6, payload[0] == 0x61, payload[1] == 0x61 else { return nil }
        let soh = Double(u16(payload, 4)) / 100.0
        return refusal(voltageV: nil, currentA: nil, socPct: nil, ampHours: nil, hxPct: nil, sohPct: soh)
    }

    public static func hxInRange(_ hxPct: Double) -> Bool {
        refusal(voltageV: nil, currentA: nil, socPct: nil, ampHours: nil, hxPct: hxPct, sohPct: nil) == nil
    }

    /// Group 1 (`61 01`). GIDs, QC and L1/L2 are not in this reply. ZE1 Hx and SOH come from group `61`.
    /// ZE0/AZE0 Hx outside 0–200% is omitted, the same rule as group `61`, and the rest of the frame stays live.
    ///
    /// Layout and offsets, payload including the `61 01` header:
    /// - OVMS `PollReply_Battery`, `vehicle_nissanleaf.cpp` (length 39/41/51 is the body after `61 01`; add 2).
    ///   https://github.com/openvehicles/Open-Vehicle-Monitoring-System-3/blob/master/vehicle/OVMS.V3/components/vehicle_nissanleaf/src/vehicle_nissanleaf.cpp
    /// - Battery-Emulator `NissanLeafBattery::handle_incoming_can_frame` group `0x01`.
    ///   https://github.com/dalathegreat/Battery-Emulator/blob/main/Software/src/battery/NISSAN-LEAF-BATTERY.cpp
    /// Voltage is bytes 20–21 / 100 on every generation. ZE1 SoC is bytes 33–35 / 10000 and Ah is bytes 37–39 / 10000.
    public static func decodeLBCGroup1(_ payload: [UInt8], generation: LeafGeneration = .ze1_40) -> LeafBatterySummary? {
        _ = generation
        guard group1Refusal(payload) == nil,
              payload.count >= 2, payload[0] == 0x61, payload[1] == 0x01,
              let layout = group1Layout(length: payload.count) else { return nil }

        let currentA = Double(i32(payload, 2)) / 1024.0
        let voltageV = Double(u16(payload, 20)) / 100.0
        let powerKw = (voltageV * currentA) / 1000.0
        let hx: Double?
        let socPct: Double
        let ahr: Double
        switch layout {
        case .ze0, .aze0:
            let rawHx = Double(u16(payload, 28)) / 100.0
            hx = hxInRange(rawHx) ? rawHx : nil
            socPct = Double(u24(payload, 31)) / 10000.0
            ahr = Double(u24(payload, 35)) / 10000.0
        case .ze1:
            hx = nil
            socPct = Double(u24(payload, 33)) / 10000.0
            ahr = Double(u24(payload, 37)) / 10000.0
        }
        let dashSocPct = min(100.0, max(0.0, (socPct - 5.0) / 0.92))
        return LeafBatterySummary(
            packVoltageV: round2(voltageV),
            packCurrentA: round2(currentA),
            powerKw: round2(powerKw),
            hxPct: hx.map(round2),
            realSocPct: round2(socPct),
            dashSocPct: (dashSocPct * 10).rounded() / 10,
            ahr: round2(ahr),
            sohPct: nil,
            gids: nil,
            remainingKwh: nil,
            qcCount: nil,
            l1L2Count: nil
        )
    }

    public struct LBCGroup61 {
        public let hxPct: Double?
        public let sohPct: Double
    }

    /// ZE1 `21 61` -> `61 61`. Byte 2 is Hx, byte 4 is SOH. Bytes 6–7 are not usable kWh.
    /// An out-of-range Hx is omitted; a valid SOH is still returned.
    ///
    /// Battery-Emulator `group_7bb == 0x61` first frame: Hx is `u8[4..5]` (payload 2–3) and SOH is
    /// `u8[6..7]` (payload 4–5), both in hundredths. Hx is kept only when `0 < raw <= 20000` (200%).
    /// https://github.com/dalathegreat/Battery-Emulator/blob/main/Software/src/battery/NISSAN-LEAF-BATTERY.cpp
    /// OVMS `PollReply_BMS_SOH` (`vehicle_nissanleaf.cpp`) reads SOH from the same group.
    /// https://github.com/openvehicles/Open-Vehicle-Monitoring-System-3/blob/master/vehicle/OVMS.V3/components/vehicle_nissanleaf/src/vehicle_nissanleaf.cpp
    public static func decodeLBCGroup61(_ payload: [UInt8]) -> LBCGroup61? {
        guard group61Refusal(payload) == nil,
              payload.count >= 6, payload[0] == 0x61, payload[1] == 0x61 else { return nil }
        let hx = Double(u16(payload, 2)) / 100.0
        return LBCGroup61(
            hxPct: hxInRange(hx) ? round2(hx) : nil,
            sohPct: round2(Double(u16(payload, 4)) / 100.0)
        )
    }

    public static func describePollReply(command: String, raw: String, expectedRxID: UInt16) -> String {
        let assembler = ISOTPAssembler()
        let frames = assembler.parseELMLines(raw, expectedRxID: expectedRxID)
        let payload = try? assembler.assemble(frames: frames)
        let len = payload?.count ?? 0
        let rawHex = payload.map { hex($0, limit: 24) } ?? ""
        guard let payload else {
            return "decode \(command) failed len=0"
        }
        if payload.count >= 2, payload[0] == 0x61, payload[1] == 0x01 {
            if let reason = group1Refusal(payload) {
                return "REFUSED: \(reason) len=\(len) raw=\(rawHex)"
            }
            if let layout = group1Layout(length: payload.count), let summary = decodeLBCGroup1(payload) {
                let hx = summary.hxPct.map { String(format: "%.2f", $0) } ?? "—"
                return "decoded \(command) OK len=\(len) layout=\(layout.rawValue) V=\(String(format: "%.2f", summary.packVoltageV)) A=\(String(format: "%.2f", summary.packCurrentA)) SoC=\(String(format: "%.2f", summary.realSocPct)) Ah=\(String(format: "%.2f", summary.ahr)) Hx=\(hx) SOH=— raw=\(rawHex)"
            }
            return "decoded \(command) waiting len=\(len) raw=\(rawHex)"
        }
        if payload.count >= 2, payload[0] == 0x61, payload[1] == 0x61 {
            if let reason = group61Refusal(payload) {
                return "REFUSED: \(reason) len=\(len) raw=\(rawHex)"
            }
            if let health = decodeLBCGroup61(payload) {
                let hx = health.hxPct.map { String(format: "%.2f", $0) } ?? "—"
                return "decoded 21 61 OK len=\(len) Hx=\(hx) SOH=\(String(format: "%.2f", health.sohPct)) raw=\(rawHex)"
            }
        }
        if payload.count >= 2, payload[0] == 0x61 {
            let label: String
            switch payload[1] {
            case 0x02: label = "21 02 cells"
            case 0x04: label = "21 04 temps"
            case 0x06: label = "21 06 shunts"
            case 0x0E: label = "21 0E tpms"
            default: label = String(format: "61 %02X", payload[1])
            }
            return "decoded \(label) OK len=\(len) raw=\(rawHex)"
        }
        return "decode \(command) failed len=\(len) raw=\(rawHex)"
    }

    public static func refusal(
        voltageV: Double?,
        currentA: Double?,
        socPct: Double?,
        ampHours: Double?,
        hxPct: Double?,
        sohPct: Double?
    ) -> String? {
        if let voltageV {
            if !voltageV.isFinite || voltageV < MeasurementLimits.minPackVoltageV || voltageV > MeasurementLimits.maxPackVoltageV {
                return String(format: "pack voltage %.2f V outside %.0f–%.0f", voltageV, MeasurementLimits.minPackVoltageV, MeasurementLimits.maxPackVoltageV)
            }
        }
        if let currentA {
            if !currentA.isFinite || abs(currentA) >= MeasurementLimits.maxAbsCurrentA {
                return String(format: "current %.2f A at or beyond ±%.0f", currentA, MeasurementLimits.maxAbsCurrentA)
            }
        }
        if let socPct {
            if !socPct.isFinite || socPct < 0 || socPct > 100 {
                return String(format: "SoC %.2f%% outside 0–100", socPct)
            }
        }
        if let ampHours {
            if !ampHours.isFinite || ampHours < MeasurementLimits.minAmpHours || ampHours > MeasurementLimits.maxAmpHours {
                return String(format: "Ah %.2f outside %.0f–%.0f", ampHours, MeasurementLimits.minAmpHours, MeasurementLimits.maxAmpHours)
            }
        }
        if let hxPct {
            if !hxPct.isFinite || hxPct < MeasurementLimits.minHx || hxPct > MeasurementLimits.maxHx {
                return String(format: "Hx %.2f outside %.0f–%.0f", hxPct, MeasurementLimits.minHx, MeasurementLimits.maxHx)
            }
        }
        if let sohPct {
            if !sohPct.isFinite || sohPct < MeasurementLimits.minStateOfHealth || sohPct > MeasurementLimits.maxStateOfHealth {
                return String(format: "SOH %.2f%% outside %.0f–%.0f", sohPct, MeasurementLimits.minStateOfHealth, MeasurementLimits.maxStateOfHealth)
            }
        }
        return nil
    }

    private static func hex(_ bytes: [UInt8], limit: Int) -> String {
        let shown = bytes.prefix(limit).map { String(format: "%02X", $0) }.joined(separator: " ")
        return bytes.count > limit ? shown + " …" : shown
    }

    private static func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    private static func u16(_ payload: [UInt8], _ offset: Int) -> Int {
        (Int(payload[offset]) << 8) | Int(payload[offset + 1])
    }

    private static func u24(_ payload: [UInt8], _ offset: Int) -> Int {
        (Int(payload[offset]) << 16) | (Int(payload[offset + 1]) << 8) | Int(payload[offset + 2])
    }

    private static func i32(_ payload: [UInt8], _ offset: Int) -> Int32 {
        Int32(bitPattern:
            (UInt32(payload[offset]) << 24) |
            (UInt32(payload[offset + 1]) << 16) |
            (UInt32(payload[offset + 2]) << 8) |
            UInt32(payload[offset + 3])
        )
    }

    public static func decodeLBCGroup2Cells(_ payload: [UInt8], shunts: [Bool] = [], weakThresholdMv: Int = 30) -> LeafCellPack? {
        guard payload.count >= 2 + 96 * 2, payload[0] == 0x61, payload[1] == 0x02 else { return nil }
        var voltages: [Int] = []
        voltages.reserveCapacity(96)
        for i in 0..<96 {
            let mv = (Int(payload[2 + i * 2]) << 8) | Int(payload[3 + i * 2])
            voltages.append(mv)
        }
        let minMv = voltages.min() ?? 0
        let maxMv = voltages.max() ?? 0
        let avgMv = Double(voltages.reduce(0, +)) / Double(voltages.count)
        let weak = voltages.enumerated().compactMap { (idx, mv) in
            (avgMv - Double(mv)) >= Double(weakThresholdMv) ? idx + 1 : nil
        }
        let normalizedShunts = shunts.count == 96 ? shunts : Array(repeating: false, count: 96)
        return LeafCellPack(
            voltagesMv: voltages,
            minMv: minMv,
            maxMv: maxMv,
            avgMv: (avgMv * 10).rounded() / 10,
            deltaMv: maxMv - minMv,
            weakCellIndices: weak,
            shuntActive: normalizedShunts
        )
    }

    public static func decodeLBCGroup4Temps(_ payload: [UInt8]) -> LeafThermistors? {
        guard payload.count >= 14, payload[0] == 0x61, payload[1] == 0x04 else { return nil }
        var temps: [Double] = []
        for i in 0..<4 {
            let base = 2 + i * 3
            if payload[base] == 0xFF && payload[base + 1] == 0xFF { continue }
            let rawByte = payload[base + 2]
            let signedTemp = Int8(bitPattern: rawByte)
            temps.append(Double(signedTemp))
        }
        guard let minC = temps.min(), let maxC = temps.max() else { return nil }
        let avgC = ((temps.reduce(0, +) / Double(temps.count)) * 10).rounded() / 10
        let heater = payload.count > 14 ? (payload[14] & 0x01) != 0 : false
        return LeafThermistors(tempsC: temps, minC: minC, maxC: maxC, avgC: avgC, heaterActive: heater)
    }

    public static func decodeLBCGroup6Shunts(_ payload: [UInt8]) -> [Bool] {
        guard payload.count >= 26, payload[0] == 0x61, payload[1] == 0x06 else {
            return Array(repeating: false, count: 96)
        }
        var shunts: [Bool] = []
        shunts.reserveCapacity(96)
        for mod in 0..<24 {
            let nibble = payload[2 + mod] & 0x0F
            for bit in 0..<4 {
                shunts.append((nibble & (1 << bit)) != 0)
            }
        }
        return shunts
    }

    public static func decodeTPMS(_ payload: [UInt8]) -> LeafTPMS? {
        guard payload.count >= 6, payload[0] == 0x61, payload[1] == 0x0E else { return nil }
        return LeafTPMS(
            flPsi: Double(payload[2]) * 0.25,
            frPsi: Double(payload[3]) * 0.25,
            rlPsi: Double(payload[4]) * 0.25,
            rrPsi: Double(payload[5]) * 0.25
        )
    }

    /// VCM `22 11 56` gear byte: 1=P, 2=R, 3=N, 4=D, 7=Eco.
    /// Unknown codes return nil so a failed decode is never treated as Park.
    public static func decodeVCMGear(_ payload: [UInt8]) -> String? {
        guard payload.count >= 4, payload[0] == 0x62, payload[1] == 0x11, payload[2] == 0x56 else { return nil }
        switch payload[3] {
        case 1: return "P"
        case 2: return "R"
        case 3: return "N"
        case 4: return "D"
        case 7: return "E"
        default: return nil
        }
    }

    /// VCM `22 12 1A`: unsigned speed in 0.1 km/h.
    public static func decodeVCMSpeedKmh(_ payload: [UInt8]) -> Double? {
        guard payload.count >= 5, payload[0] == 0x62, payload[1] == 0x12, payload[2] == 0x1A else { return nil }
        let raw = (Int(payload[3]) << 8) | Int(payload[4])
        return Double(raw) / 10.0
    }

    /// VCM `22 11 5D`: the byte after the status byte is °F + 41 (Turbo3 / LeafSpy).
    /// Returned in °C.
    public static func decodeVCMAmbientC(_ payload: [UInt8]) -> Double? {
        guard payload.count >= 5, payload[0] == 0x62, payload[1] == 0x11, payload[2] == 0x5D else { return nil }
        let fahrenheit = Int(payload[4]) - 41
        let celsius = (Double(fahrenheit) - 32.0) * 5.0 / 9.0
        return (celsius * 10).rounded() / 10
    }

    /// Meter `22 0E 01` (TX `0x743` / RX `0x763`): 24-bit odometer in dash units.
    /// ZE1 cluster replies are kilometres on metric cars and miles on US/UK cars.
    public static func decodeOdometerKm(_ payload: [UInt8]) -> Int? {
        guard payload.count >= 6, payload[0] == 0x62, payload[1] == 0x0E, payload[2] == 0x01 else { return nil }
        return (Int(payload[3]) << 16) | (Int(payload[4]) << 8) | Int(payload[5])
    }

    public static func decodeUDSDTCs(_ payload: [UInt8], ecu: String = "LBC") -> [DTCEntry] {
        guard payload.count >= 3, payload[0] == 0x59, payload[1] == 0x02 else { return [] }
        let prefixes = ["P", "C", "B", "U"]
        var results: [DTCEntry] = []
        var idx = 3
        while idx + 3 < payload.count {
            let b0 = payload[idx], b1 = payload[idx + 1], status = payload[idx + 3]
            idx += 4
            if b0 == 0 && b1 == 0 { continue }
            let letter = prefixes[Int((b0 >> 6) & 0x03)]
            let code = String(format: "%@%d%X%X%X", letter, (b0 >> 4) & 0x03, b0 & 0x0F, (b1 >> 4) & 0x0F, b1 & 0x0F)
            let info = knownDTCs[code] ?? ("\(ecu) Diagnostic Trouble Code \(code)", "WARNING")
            results.append(DTCEntry(ecu: ecu, code: code, statusByte: status, description: info.0, severity: info.1))
        }
        return results
    }

    public static func estimateRangeKm(
        remainingKwh: Double,
        whPerKm: Double = 155.0,
        elevationGainM: Double = 0.0,
        reserveKwh: Double = 1.5
    ) -> Double {
        guard whPerKm > 0 else { return 0 }
        let usable = max(0.0, remainingKwh - reserveKwh)
        let potKwh = (1650.0 * 9.81 * elevationGainM) / 3_600_000.0
        let adjusted = potKwh > 0 ? max(0.0, usable - potKwh / 0.85) : (usable + abs(potKwh) * 0.70)
        return ((adjusted * 1000.0 / whPerKm) * 10).rounded() / 10
    }
}

public enum SafetyInterlockError: Error, LocalizedError {
    case readOnlyEnabled
    case confirmationRequired
    case vehicleNotInPark(gear: String, speedKmh: Double)

    public var errorDescription: String? {
        switch self {
        case .readOnlyEnabled: return "Blocked: Safe Read-Only Mode is active."
        case .confirmationRequired: return "Blocked: Explicit user confirmation required."
        case .vehicleNotInPark(let g, let s):
            return String(format: "Blocked: Shift to Park (P) at 0 km/h (currently %@, %.1f km/h).", g, s)
        }
    }
}

public struct SafetyInterlock: Sendable {
    public init() {}

    public func authorize(
        command: ServiceCommandType,
        vcm: LeafVCMState,
        readOnlyMode: Bool,
        userConfirmed: Bool
    ) throws -> (txArbID: UInt16, payload: [UInt8]) {
        if readOnlyMode { throw SafetyInterlockError.readOnlyEnabled }
        if !userConfirmed { throw SafetyInterlockError.confirmationRequired }
        if vcm.gear.uppercased() != "P" || abs(vcm.speedKmh) > 0.1 {
            throw SafetyInterlockError.vehicleNotInPark(gear: vcm.gear, speedKmh: vcm.speedKmh)
        }
        switch command {
        case .clearDTCs: return (0x79B, [0x14, 0xFF, 0xFF, 0xFF])
        case .toggleVSP: return (0x74B, [0x3B, 0x01, 0x00])
        case .setAutoDoorLock: return (0x745, [0x3B, 0x10, 0x01])
        case .setHeadlightDelay: return (0x745, [0x3B, 0x12, 0x03])
        case .registerTPMS: return (0x745, [0x31, 0x01, 0x02, 0x00])
        }
    }
}
