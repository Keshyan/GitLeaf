import Foundation

/// Timeouts shared by BLE, Wi-Fi, and MFi command exchanges.
/// `commandTimeoutSeconds` matches `protocol_core` `OBD_COMMAND_TIMEOUT_S`.
public enum OBDTiming {
    public static let connectTimeoutSeconds: TimeInterval = 10
    public static let commandTimeoutSeconds: TimeInterval = 8
    public static let scanTimeoutSeconds: TimeInterval = 20
    public static let bluetoothStateSeconds: TimeInterval = 5
    public static let filteredScanSeconds: TimeInterval = 4
    public static let openScanSeconds: TimeInterval = 16
    public static let bleConnectSeconds: TimeInterval = 10
    public static let serviceDiscoverySeconds: TimeInterval = 8
    public static let characteristicDiscoverySeconds: TimeInterval = 8
    public static let notifySeconds: TimeInterval = 5
    public static let firstATZSeconds: TimeInterval = 8
}

/// Time budget and callback matching for a Bluetooth connect. Tested without CoreBluetooth.
public enum BLESessionPlan {
    /// Includes the saved-device attempt so a later pick still fits before the session times out.
    public static func budgetSeconds(scanningAll: Bool, includesSavedConnect: Bool) -> TimeInterval {
        let scanWindow: TimeInterval = 45
        let scan = scanningAll ? scanWindow : OBDTiming.filteredScanSeconds + scanWindow
        let saved = includesSavedConnect ? OBDTiming.bleConnectSeconds : 0
        return saved
            + scan
            + OBDTiming.bleConnectSeconds
            + OBDTiming.serviceDiscoverySeconds
            + OBDTiming.characteristicDiscoverySeconds
            + OBDTiming.notifySeconds
            + 2
    }

    public enum Target: Equatable {
        case explicitPick(UUID)
        case savedDevice(UUID)
        case scan
    }

    /// A tap is a direct connection. The saved adapter is only the first attempt, and Scan-all does not use it.
    public static func target(picked: UUID?, saved: UUID?, scanAll: Bool) -> Target {
        if let picked { return .explicitPick(picked) }
        if let saved, !scanAll { return .savedDevice(saved) }
        return .scan
    }

    public static func callbackMatches(tracked: UUID?, event: UUID) -> Bool {
        tracked == event
    }

    /// A cancelled connect ignores only that peripheral's disconnect. A later connect clears it.
    public static func ignoresDisconnect(cancelled: UUID?, event: UUID) -> Bool {
        cancelled == event
    }
}

/// Poll periods actually used by `GitLeafViewModel.startLivePolling`.
/// Clone warning copy is derived from this so it cannot drift from the sleep.
public enum AdapterPollSchedule {
    public static func intervalSeconds(for tier: AdapterTier) -> TimeInterval {
        switch tier {
        case .stnPro:
            return 1.5
        case .elm327v15, .elm327CloneV21:
            return 2.5
        }
    }

    public static func cloneWarning(for tier: AdapterTier) -> String? {
        guard tier == .elm327CloneV21 else { return nil }
        let seconds = intervalSeconds(for: tier)
        return String(format: "Clone ELM327 v2.1 detected — using software-paced ISO-TP polling (every %.1f s).", seconds)
    }
}

/// Accumulates ELM327/STN chunks until the `>` prompt.
/// A 96-cell ISO-TP reply spans many BLE notifications or TCP reads; returning
/// on the first chunk truncates the pack.
public struct ELMResponseAccumulator: Sendable, Equatable {
    public private(set) var buffer: String

    public init(buffer: String = "") {
        self.buffer = buffer
    }

    public mutating func reset() {
        buffer = ""
    }

    /// Returns the text through the first `>` when the prompt has arrived.
    public mutating func append(_ chunk: String) -> String? {
        guard !chunk.isEmpty else { return nil }
        buffer += chunk
        guard let prompt = buffer.firstIndex(of: ">") else { return nil }
        let end = buffer.index(after: prompt)
        let complete = String(buffer[..<end])
        buffer = String(buffer[end...])
        return complete
    }
}

public enum ELMExchangeResult: Equatable, Sendable {
    case pending
    case complete(String)
    case timedOut
}

/// Pure command state machine: a prompt completes the exchange even if the
/// timeout has just elapsed; otherwise a deadline with no prompt times out.
public struct ELMCommandExchange: Sendable {
    public let timeoutSeconds: TimeInterval
    public let startedAt: Date
    public private(set) var accumulator: ELMResponseAccumulator

    public init(
        timeoutSeconds: TimeInterval = OBDTiming.commandTimeoutSeconds,
        startedAt: Date,
        accumulator: ELMResponseAccumulator = ELMResponseAccumulator()
    ) {
        self.timeoutSeconds = timeoutSeconds
        self.startedAt = startedAt
        self.accumulator = accumulator
    }

    public mutating func ingest(_ chunk: String, now: Date) -> ELMExchangeResult {
        if let complete = accumulator.append(chunk) {
            return .complete(complete)
        }
        if now.timeIntervalSince(startedAt) >= timeoutSeconds {
            return .timedOut
        }
        return .pending
    }
}

public enum OBDConnectionEvent: Equatable, Sendable {
    case setup
    case preparing
    case waiting(String)
    case ready
    case failed(String)
    case cancelled
}

public enum OBDConnectionPhase: Equatable, Sendable {
    case pending
    case ready
    case failed(String)
}

public enum OBDConnectDecision: Equatable, Sendable {
    case keepWaiting
    case connected
    case failed(String)
}

/// Maps a link event to "not connected yet", "ready", or "failed".
/// Callers must not report the adapter connected until the decision is `.connected`.
public enum OBDConnectionWatch {
    public static func phase(for event: OBDConnectionEvent) -> OBDConnectionPhase {
        switch event {
        case .setup, .preparing, .waiting:
            return .pending
        case .ready:
            return .ready
        case .failed(let message):
            return .failed(message)
        case .cancelled:
            return .failed("Connection cancelled.")
        }
    }

    public static func decide(_ phase: OBDConnectionPhase) -> OBDConnectDecision {
        switch phase {
        case .pending:
            return .keepWaiting
        case .ready:
            return .connected
        case .failed(let message):
            return .failed(message)
        }
    }
}

/// `ATCAF0` requests must include the ISO-TP length byte. Clones that reject hardware flow control need a `30 00 00` frame after a first frame.
public enum LeafELMFraming {
    public static let flowControl = "30 00 00"

    public static func pciPrefixed(_ dataHex: String) -> String {
        let bytes = dataHex.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard !bytes.isEmpty, bytes.count <= 7, bytes.allSatisfy({ $0.count == 2 }) else {
            return dataHex.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(format: "%02X ", bytes.count) + bytes.joined(separator: " ")
    }

    public static func needsSoftwareFlowControl(_ raw: String) -> Bool {
        let frames = ISOTPAssembler().parseELMLines(raw)
        guard let first = frames.first, first.count >= 2 else { return false }
        let pciType = (first[0] & 0xF0) >> 4
        guard pciType == 0x1 else { return false }
        let total = (Int(first[0] & 0x0F) << 8) | Int(first[1])
        var got = max(0, first.count - 2)
        var expectedSeq: UInt8 = 1
        for frame in frames.dropFirst() {
            guard let pci = frame.first else { continue }
            let type = (pci & 0xF0) >> 4
            if type == 0x3 { continue }
            guard type == 0x2, (pci & 0x0F) == expectedSeq else { continue }
            got += max(0, frame.count - 1)
            expectedSeq = (expectedSeq + 1) & 0x0F
        }
        return got < total
    }
}

public enum ELMResponseRecovery {
    public static func containsCANFrames(_ raw: String) -> Bool {
        !ISOTPAssembler().parseELMLines(raw).isEmpty
    }
}

