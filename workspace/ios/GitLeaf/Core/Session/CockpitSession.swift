import Foundation

public enum CockpitConnectionState: String, Equatable, Sendable, CaseIterable {
    case idle
    case scanning
    case connecting
    case initializing
    case noResponse
    case parseError
    case waitingForData
    case live
    case stale
    case failed
    case demo
}

public enum CockpitStateMachine {
    public static let staleFailureCount = 3
    public static let staleInterval: TimeInterval = 15

    public struct Input: Equatable, Sendable {
        public var demoEnabled: Bool
        public var link: Link
        public var hasDecodedSample: Bool
        public var consecutiveFailures: Int
        public var lastDecodeAt: Date?
        public var now: Date
        public var sawNoData: Bool
        public var sawParseError: Bool

        public enum Link: Equatable, Sendable {
            case idle
            case scanning
            case connecting
            case initializing
            case ready
            case failed
        }

        public init(
            demoEnabled: Bool = false,
            link: Link = .idle,
            hasDecodedSample: Bool = false,
            consecutiveFailures: Int = 0,
            lastDecodeAt: Date? = nil,
            now: Date = Date(),
            sawNoData: Bool = false,
            sawParseError: Bool = false
        ) {
            self.demoEnabled = demoEnabled
            self.link = link
            self.hasDecodedSample = hasDecodedSample
            self.consecutiveFailures = consecutiveFailures
            self.lastDecodeAt = lastDecodeAt
            self.now = now
            self.sawNoData = sawNoData
            self.sawParseError = sawParseError
        }
    }

    public static func state(for input: Input) -> CockpitConnectionState {
        if input.demoEnabled { return .demo }
        switch input.link {
        case .idle:
            return .idle
        case .scanning:
            return .scanning
        case .connecting:
            return .connecting
        case .initializing:
            return .initializing
        case .failed:
            return .failed
        case .ready:
            break
        }
        if let last = input.lastDecodeAt {
            let age = input.now.timeIntervalSince(last)
            if input.consecutiveFailures >= staleFailureCount || age >= staleInterval {
                return .stale
            }
        }
        if input.hasDecodedSample { return .live }
        if input.sawParseError { return .parseError }
        if input.sawNoData { return .waitingForData }
        if input.consecutiveFailures > 0 { return .noResponse }
        return .waitingForData
    }
}

public struct CockpitReadings: Equatable, Sendable {
    public var realSocPct: Double?
    public var dashSocPct: Double?
    public var gids: Int?
    public var remainingKwh: Double?
    public var powerKw: Double?
    public var packVoltageV: Double?
    public var packCurrentA: Double?
    public var sohPct: Double?
    public var hxPct: Double?
    public var ahr: Double?
    public var tempAvgC: Double?
    public var tempMinC: Double?
    public var tempMaxC: Double?
    public var flPsi: Double?
    public var frPsi: Double?
    public var rlPsi: Double?
    public var rrPsi: Double?
    public var rangeKm: Double?

    public init(
        realSocPct: Double? = nil,
        dashSocPct: Double? = nil,
        gids: Int? = nil,
        remainingKwh: Double? = nil,
        powerKw: Double? = nil,
        packVoltageV: Double? = nil,
        packCurrentA: Double? = nil,
        sohPct: Double? = nil,
        hxPct: Double? = nil,
        ahr: Double? = nil,
        tempAvgC: Double? = nil,
        tempMinC: Double? = nil,
        tempMaxC: Double? = nil,
        flPsi: Double? = nil,
        frPsi: Double? = nil,
        rlPsi: Double? = nil,
        rrPsi: Double? = nil,
        rangeKm: Double? = nil
    ) {
        self.realSocPct = realSocPct
        self.dashSocPct = dashSocPct
        self.gids = gids
        self.remainingKwh = remainingKwh
        self.powerKw = powerKw
        self.packVoltageV = packVoltageV
        self.packCurrentA = packCurrentA
        self.sohPct = sohPct
        self.hxPct = hxPct
        self.ahr = ahr
        self.tempAvgC = tempAvgC
        self.tempMinC = tempMinC
        self.tempMaxC = tempMaxC
        self.flPsi = flPsi
        self.frPsi = frPsi
        self.rlPsi = rlPsi
        self.rrPsi = rrPsi
        self.rangeKm = rangeKm
    }

    public static let demoSeed = CockpitReadings(
        realSocPct: DemoLeafSnapshot.realSocPct,
        dashSocPct: DemoLeafSnapshot.dashSocPct,
        gids: DemoLeafSnapshot.gids(maxGids: 502),
        remainingKwh: 26.58,
        powerKw: DemoLeafSnapshot.powerKw,
        packVoltageV: DemoLeafSnapshot.packVoltageV,
        packCurrentA: DemoLeafSnapshot.packCurrentA,
        sohPct: DemoLeafSnapshot.sohPct,
        hxPct: DemoLeafSnapshot.hxPct,
        ahr: DemoLeafSnapshot.ahr,
        tempAvgC: 18,
        tempMinC: 17,
        tempMaxC: 19,
        flPsi: 36,
        frPsi: 36.25,
        rlPsi: 35.5,
        rrPsi: DemoLeafSnapshot.rrPsi,
        rangeKm: 162
    )
}

public struct CockpitReadout: Equatable, Sendable {
    public var state: CockpitConnectionState
    public var stateText: String
    public var soc: String
    public var dashLine: String
    public var usable: String
    public var power: String
    public var powerSub: String
    public var soh: String
    public var sohSub: String
    public var temp: String
    public var tempSub: String
    public var range: String
    public var rangeSub: String
    public var tireLine: String
    public var showsValues: Bool

    public var renderedLines: [String] {
        [stateText, soc, dashLine, usable, power, powerSub, soh, sohSub, temp, tempSub, range, rangeSub, tireLine]
    }
}

public enum CockpitDisplay {
    public static func stateText(_ state: CockpitConnectionState) -> String {
        switch state {
        case .idle: return "Not connected"
        case .scanning: return "Scanning"
        case .connecting: return "Connecting"
        case .initializing: return "Initializing adapter"
        case .noResponse: return "No response"
        case .parseError: return "Parse error"
        case .waitingForData: return "Waiting for car data"
        case .live: return "Live"
        case .stale: return "Stale"
        case .failed: return "Connection failed"
        case .demo: return "Demo"
        }
    }

    public static func readout(state: CockpitConnectionState, readings: CockpitReadings) -> CockpitReadout {
        let caption = stateText(state)
        let show = state == .live || state == .demo
        if !show {
            let dash = "—"
            return CockpitReadout(
                state: state,
                stateText: caption,
                soc: dash,
                dashLine: caption,
                usable: dash,
                power: dash,
                powerSub: caption,
                soh: dash,
                sohSub: dash,
                temp: dash,
                tempSub: dash,
                range: dash,
                rangeSub: dash,
                tireLine: caption,
                showsValues: false
            )
        }
        let soc = readings.realSocPct.map { String(format: "%.1f%%", $0) } ?? "—"
        let dashLine: String
        if let dash = readings.dashSocPct, let gids = readings.gids {
            dashLine = String(format: "Dash %.1f%% • %d GIDs", dash, gids)
        } else {
            dashLine = caption
        }
        let usable = readings.remainingKwh.map { String(format: "%.2f kWh usable", $0) } ?? "—"
        let power = readings.powerKw.map { String(format: "%+.2f kW", $0) } ?? "—"
        let powerSub: String
        if let volts = readings.packVoltageV, let amps = readings.packCurrentA {
            powerSub = String(format: "%.1f V • %.1f A", volts, amps)
        } else {
            powerSub = caption
        }
        let soh = readings.sohPct.map { String(format: "%.1f%%", $0) } ?? "—"
        let sohSub: String
        if let hx = readings.hxPct, let ahr = readings.ahr {
            sohSub = String(format: "Hx %.1f%% • %.1f Ah", hx, ahr)
        } else {
            sohSub = "—"
        }
        let temp = readings.tempAvgC.map { String(format: "%.1f °C", $0) } ?? "—"
        let tempSub: String
        if let lo = readings.tempMinC, let hi = readings.tempMaxC {
            tempSub = String(format: "Min %.0f° / Max %.0f°", lo, hi)
        } else {
            tempSub = "—"
        }
        let range = readings.rangeKm.map { String(format: "%.0f km", $0) } ?? "—"
        let tireLine = tireText(readings, demoWording: state == .demo)
        return CockpitReadout(
            state: state,
            stateText: caption,
            soc: soc,
            dashLine: dashLine,
            usable: usable,
            power: power,
            powerSub: powerSub,
            soh: soh,
            sohSub: sohSub,
            temp: temp,
            tempSub: tempSub,
            range: range,
            rangeSub: "Normal (155 Wh/km)",
            tireLine: tireLine,
            showsValues: true
        )
    }

    private static func tireText(_ readings: CockpitReadings, demoWording: Bool) -> String {
        guard let fl = readings.flPsi, let fr = readings.frPsi, let rl = readings.rlPsi, let rr = readings.rrPsi else {
            return "—"
        }
        if demoWording && rr < 32 {
            return "Low Tire Pressure Alert: RR"
        }
        if rr < 32 {
            return String(format: "Pressure low: rear-right %.1f", rr)
        }
        return String(format: "Tires FL %.1f FR %.1f RL %.1f rear-right %.1f", fl, fr, rl, rr)
    }
}

public enum AdapterReply: Sendable {
    case timeout
    case noData
    case garbage
    case battery(LeafBatterySummary)
    case tpms(LeafTPMS)
}

public enum AdapterReplyClassifier {
    public static func classify(_ result: Result<String, Error>) -> AdapterReply {
        switch result {
        case .failure:
            return .timeout
        case .success(let text):
            let upper = text.uppercased()
            for rxID: UInt16 in [0x7BB, 0x765] {
                let frames = ISOTPAssembler().parseELMLines(text, expectedRxID: rxID)
                if let payload = try? ISOTPAssembler().assemble(frames: frames),
                   let summary = LeafCANParser.decodeLBCGroup1(payload) {
                    return .battery(summary)
                }
                if let payload = try? ISOTPAssembler().assemble(frames: frames),
                   payload.count >= 6, payload[0] == 0x61,
                   let pressures = LeafCANParser.decodeTPMS(payload) {
                    return .tpms(pressures)
                }
            }
            if upper.contains("NO DATA") && !ELMResponseRecovery.containsCANFrames(text) {
                return .noData
            }
            return .garbage
        }
    }
}

public enum AdapterSelectionStore {
    public static let defaultsKey = "gitleaf_last_adapter_id"

    public static func initialID(saved: String?) -> String? {
        guard let saved, !saved.isEmpty, saved != "virtual_leaf" else { return nil }
        return saved
    }
}

/// Owns cockpit state and telemetry values. Demo is never persisted and never the launch state.
public final class TelemetryStore {
    public private(set) var state: CockpitConnectionState = .idle
    public private(set) var demoEnabled = false
    public private(set) var battery: LeafBatterySummary?
    public private(set) var cells: LeafCellPack?
    public private(set) var temps: LeafThermistors?
    public private(set) var tpms: LeafTPMS?
    public private(set) var vcm: LeafVCMState?
    public private(set) var dtcs: [DTCEntry] = []
    public private(set) var consecutiveFailures = 0
    public private(set) var lastDecodeAt: Date?
    public private(set) var link: CockpitStateMachine.Input.Link = .idle
    public private(set) var sawNoData = false
    public private(set) var sawParseError = false
    public var selectedAdapterID: String?
    public private(set) var lastATI: String = ""
    public private(set) var lastAT1: String = ""

    public init(savedAdapterID: String? = nil) {
        selectedAdapterID = AdapterSelectionStore.initialID(saved: savedAdapterID)
        demoEnabled = false
        clearValues()
        recompute()
    }

    public func setDemoEnabled(_ enabled: Bool, generation: LeafGeneration, now: Date = Date()) {
        demoEnabled = enabled
        if enabled {
            link = .ready
            let snap = VirtualLeafTransport().sampleSnapshot(generation: generation)
            battery = snap.0
            cells = snap.1
            temps = snap.2
            tpms = snap.3
            vcm = snap.4
            dtcs = snap.5
            lastDecodeAt = now
            consecutiveFailures = 0
        } else {
            clearValues()
            link = .idle
            lastDecodeAt = nil
            consecutiveFailures = 0
        }
        recompute()
    }

    public func beginScan() {
        guard !demoEnabled else { return }
        clearValues()
        link = .scanning
        consecutiveFailures = 0
        lastDecodeAt = nil
        sawNoData = false
        sawParseError = false
        recompute()
    }

    public func beginConnect() {
        guard !demoEnabled else { return }
        clearValues()
        link = .connecting
        recompute()
    }

    public func beginInitialize() {
        guard !demoEnabled else { return }
        link = .initializing
        recompute()
    }

    public func markReady() {
        guard !demoEnabled else { return }
        link = .ready
        sawNoData = false
        sawParseError = false
        recompute()
    }

    public func failConnection() {
        guard !demoEnabled else { return }
        clearValues()
        link = .failed
        lastDecodeAt = nil
        consecutiveFailures = 0
        recompute()
    }

    public func disconnect() {
        demoEnabled = false
        clearValues()
        link = .idle
        lastDecodeAt = nil
        consecutiveFailures = 0
        sawNoData = false
        sawParseError = false
        recompute()
    }

    public func rememberAdapter(id: String) {
        guard id != "virtual_leaf" else { return }
        selectedAdapterID = id
    }

    public func noteIdentity(command: String, response: String) {
        let cleaned = response.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if command.uppercased() == "ATI" { lastATI = cleaned }
        if command.uppercased() == "AT@1" { lastAT1 = cleaned }
    }

    public func ingest(result: Result<String, Error>, now: Date = Date()) {
        guard !demoEnabled else { return }
        let reply = AdapterReplyClassifier.classify(result)
        switch reply {
        case .timeout:
            consecutiveFailures += 1
            sawNoData = false
            sawParseError = false
        case .noData:
            consecutiveFailures += 1
            sawNoData = true
            sawParseError = false
        case .garbage:
            consecutiveFailures += 1
            sawNoData = false
            sawParseError = true
        case .battery(let summary):
            battery = summary
            consecutiveFailures = 0
            lastDecodeAt = now
            sawNoData = false
            sawParseError = false
            link = .ready
        case .tpms(let pressures):
            tpms = pressures
            consecutiveFailures = 0
            lastDecodeAt = now
            sawNoData = false
            sawParseError = false
            link = .ready
        }
        recompute(now: now)
    }

    public func updateBattery(_ summary: LeafBatterySummary, now: Date = Date()) {
        guard !demoEnabled else { return }
        battery = summary
        noteDecode(now)
    }

    public func applyCells(_ pack: LeafCellPack, now: Date = Date()) {
        guard !demoEnabled else { return }
        cells = pack
        noteDecode(now)
    }

    public func applyTemps(_ value: LeafThermistors, now: Date = Date()) {
        guard !demoEnabled else { return }
        temps = value
        noteDecode(now)
    }

    public func applyVCM(_ value: LeafVCMState, now: Date = Date()) {
        guard !demoEnabled else { return }
        vcm = value
        noteDecode(now)
    }

    public func replaceDemo(
        battery: LeafBatterySummary,
        cells: LeafCellPack,
        temps: LeafThermistors,
        tpms: LeafTPMS,
        vcm: LeafVCMState,
        dtcs: [DTCEntry],
        now: Date = Date()
    ) {
        guard demoEnabled else { return }
        self.battery = battery
        self.cells = cells
        self.temps = temps
        self.tpms = tpms
        self.vcm = vcm
        self.dtcs = dtcs
        lastDecodeAt = now
        link = .ready
        recompute(now: now)
    }

    public func applyDTCs(_ value: [DTCEntry], now: Date = Date()) {
        guard !demoEnabled else { return }
        dtcs = value
        noteDecode(now)
    }

    public func readings(generation: LeafGeneration) -> CockpitReadings {
        let range = battery.map { LeafCANParser.estimateRangeKm(remainingKwh: $0.remainingKwh) }
        return CockpitReadings(
            realSocPct: battery?.realSocPct,
            dashSocPct: battery?.dashSocPct,
            gids: battery?.gids,
            remainingKwh: battery?.remainingKwh,
            powerKw: battery?.powerKw,
            packVoltageV: battery?.packVoltageV,
            packCurrentA: battery?.packCurrentA,
            sohPct: battery?.sohPct,
            hxPct: battery?.hxPct,
            ahr: battery?.ahr,
            tempAvgC: temps?.avgC,
            tempMinC: temps?.minC,
            tempMaxC: temps?.maxC,
            flPsi: tpms?.flPsi,
            frPsi: tpms?.frPsi,
            rlPsi: tpms?.rlPsi,
            rrPsi: tpms?.rrPsi,
            rangeKm: range
        )
    }

    public func readout(generation: LeafGeneration) -> CockpitReadout {
        CockpitDisplay.readout(state: state, readings: readings(generation: generation))
    }

    public var showsNumericValues: Bool { state == .live || state == .demo }

    private func noteDecode(_ now: Date) {
        consecutiveFailures = 0
        lastDecodeAt = now
        sawNoData = false
        sawParseError = false
        link = .ready
        recompute(now: now)
    }

    private func clearValues() {
        battery = nil
        cells = nil
        temps = nil
        tpms = nil
        vcm = nil
        dtcs = []
    }

    private func recompute(now: Date = Date()) {
        state = CockpitStateMachine.state(for: CockpitStateMachine.Input(
            demoEnabled: demoEnabled,
            link: link,
            hasDecodedSample: lastDecodeAt != nil,
            consecutiveFailures: consecutiveFailures,
            lastDecodeAt: lastDecodeAt,
            now: now,
            sawNoData: sawNoData,
            sawParseError: sawParseError
        ))
    }
}

public enum LiveDisplayPolicy {
    /// Not connected is idle. Demo is only returned when the demo transport is the active source.
    public static func phase(realAdapterConnected: Bool, hasDecodedLiveBattery: Bool, demoTransportActive: Bool) -> CockpitConnectionState {
        CockpitStateMachine.state(for: CockpitConnectionState.InputBridge.make(
            realAdapterConnected: realAdapterConnected,
            hasDecodedLiveBattery: hasDecodedLiveBattery,
            demoTransportActive: demoTransportActive
        ))
    }
}

private extension CockpitConnectionState {
    enum InputBridge {
        static func make(realAdapterConnected: Bool, hasDecodedLiveBattery: Bool, demoTransportActive: Bool) -> CockpitStateMachine.Input {
            if demoTransportActive && !realAdapterConnected {
                return CockpitStateMachine.Input(demoEnabled: true, link: .ready, hasDecodedSample: true)
            }
            if realAdapterConnected && hasDecodedLiveBattery {
                return CockpitStateMachine.Input(link: .ready, hasDecodedSample: true, lastDecodeAt: Date())
            }
            if realAdapterConnected {
                return CockpitStateMachine.Input(link: .ready, sawNoData: true)
            }
            return CockpitStateMachine.Input(link: .idle)
        }
    }
}
