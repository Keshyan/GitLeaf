import Foundation

public enum AdapterLogKind: String, Sendable, Equatable {
    case tx = "TX"
    case rx = "RX"
    case ble = "BLE"
    case evt = "EVT"
    case err = "ERR"
}

public struct AdapterLogEntry: Equatable, Sendable {
    public var time: Date
    public var kind: AdapterLogKind
    public var text: String

    public init(time: Date, kind: AdapterLogKind, text: String) {
        self.time = time
        self.kind = kind
        self.text = text
    }
}

/// Ring buffer of adapter traffic. BLE and setup lines stay in a preamble the poll ring cannot evict.
public struct AdapterLog: Equatable, Sendable {
    public static let maxLines = 5_000
    public static let maxBytes = 512 * 1024
    public static let maxPreambleLines = 200
    public static let maxMarks = 200

    private struct Stored: Equatable, Sendable {
        var time: Date
        var kind: AdapterLogKind
        var text: String
        var line: String
        var bytes: Int
    }

    public private(set) var entryCount = 0
    /// Increases on every append and is not reduced when the ring drops old lines.
    public private(set) var appendSerial = 0

    private var preamble: [Stored] = []
    private var ring: [Stored] = []
    public private(set) var marks: [String] = []
    private var ringBytes = 0
    private var lastPreambleTime: Date?
    private var lastRingTime: Date?
    public private(set) var collectingPreamble = true

    public init() {}

    public var entries: [AdapterLogEntry] {
        (preamble + ring).map { AdapterLogEntry(time: $0.time, kind: $0.kind, text: $0.text) }
    }

    public mutating func append(kind: AdapterLogKind, text: String, now: Date = Date()) {
        let flat = text
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = collectingPreamble ? lastPreambleTime : lastRingTime
        let redacted = LogRedactor().redact(flat)
        let line = Self.format(time: now, previous: previous, kind: kind, text: redacted)
        let stored = Stored(time: now, kind: kind, text: flat, line: line, bytes: line.utf8.count + 1)
        appendSerial += 1
        if collectingPreamble {
            preamble.append(stored)
            lastPreambleTime = now
            if preamble.count > Self.maxPreambleLines {
                preamble.removeFirst(preamble.count - Self.maxPreambleLines)
            }
            entryCount = preamble.count + ring.count
        } else {
            ring.append(stored)
            ringBytes += stored.bytes
            lastRingTime = now
            trimRing()
            entryCount = preamble.count + ring.count
        }
    }

    public mutating func addMark(_ text: String, now: Date = Date()) {
        let line = "MARK: \(text)"
        marks.append(line)
        if marks.count > Self.maxMarks {
            marks.removeFirst(marks.count - Self.maxMarks)
        }
        append(kind: .evt, text: line, now: now)
    }

    public mutating func finishPreamble() {
        collectingPreamble = false
    }

    public mutating func markConnectAttempt(_ number: Int, now: Date = Date()) {
        collectingPreamble = true
        append(kind: .evt, text: "=== CONNECT ATTEMPT \(number) ===", now: now)
    }

    public func rendered(redactor: LogRedactor = LogRedactor()) -> String {
        applyName((preamble + ring).map(\.line).joined(separator: "\n"), redactor: redactor)
    }

    /// Last `count` stored lines only. It does not format or scan the earlier log.
    public func tail(_ count: Int, redactor: LogRedactor = LogRedactor()) -> String {
        let lines = (preamble + ring).suffix(count).map(\.line)
        return applyName(lines.joined(separator: "\n"), redactor: redactor)
    }

    private func applyName(_ text: String, redactor: LogRedactor) -> String {
        guard redactor.redactAdapterName else { return text }
        let name = redactor.adapterName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 3 else { return text }
        return text.replacingOccurrences(of: name, with: "[NAME]")
    }

    private mutating func trimRing() {
        while ring.count > Self.maxLines {
            ringBytes -= ring.removeFirst().bytes
        }
        while ringBytes > Self.maxBytes && ring.count > 1 {
            ringBytes -= ring.removeFirst().bytes
        }
    }

    static func format(time: Date, previous: Date?, kind: AdapterLogKind, text: String) -> String {
        let delta = previous.map { Int((time.timeIntervalSince($0) * 1000).rounded()) } ?? 0
        return "\(stamp(time)) +\(delta)ms \(kind.rawValue) \(text)"
    }

    static func stamp(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: TimeZone.current, from: date)
        let ms = Int((date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) * 1000).rounded())
        let clamped = min(999, max(0, ms))
        return String(format: "%02d:%02d:%02d.%03d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0, clamped)
    }
}

public struct LogRedactor: Equatable, Sendable {
    public var redactAdapterName: Bool
    public var adapterName: String

    public init(redactAdapterName: Bool = false, adapterName: String = "") {
        self.redactAdapterName = redactAdapterName
        self.adapterName = adapterName
    }

    public func redact(_ text: String) -> String {
        var output = text
        output = Self.replace(output, regex: Self.uuid, transform: { token in
            String(token.prefix(4)) + "…"
        })
        output = Self.substitute(output, regex: Self.vin, with: "[VIN]")
        output = Self.substitute(output, regex: Self.latLon, with: "[ADDR]")
        output = Self.substitute(output, regex: Self.colonMAC, with: "[ADDR]")
        output = Self.substitute(output, regex: Self.hex12, with: "[ADDR]")
        output = Self.substitute(output, regex: Self.hex6, with: "[ADDR]")
        if redactAdapterName {
            let name = adapterName.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.count >= 3 {
                output = output.replacingOccurrences(of: name, with: "[NAME]")
            }
        }
        return output
    }

    private static let uuid = try! NSRegularExpression(pattern: "\\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\\b")
    private static let vin = try! NSRegularExpression(pattern: "\\b[A-HJ-NPR-Z0-9]{17}\\b")
    private static let latLon = try! NSRegularExpression(pattern: "-?\\d{1,3}\\.\\d+\\s*,\\s*-?\\d{1,3}\\.\\d+")
    private static let colonMAC = try! NSRegularExpression(pattern: "\\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\\b")
    private static let hex12 = try! NSRegularExpression(pattern: "\\b[0-9A-Fa-f]{12}\\b")
    private static let hex6 = try! NSRegularExpression(pattern: "\\b[0-9A-Fa-f]{6}\\b")

    private static func substitute(_ text: String, regex: NSRegularExpression, with replacement: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }

    private static func replace(_ text: String, regex: NSRegularExpression, transform: (String) -> String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: range).reversed()
        var output = text
        for match in matches {
            guard let swiftRange = Range(match.range, in: output) else { continue }
            output.replaceSubrange(swiftRange, with: transform(String(output[swiftRange])))
        }
        return output
    }
}

public enum AdapterLogExport {
    public static func fileName(date: Date, version: String, commit: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmssSSS"
        return "gitleaf-log-\(formatter.string(from: date))-v\(version)-\(commit).txt"
    }

    public static func header(
        info: AppBuildInfo,
        iosVersion: String,
        deviceModel: String,
        adapterName: String,
        tier: String,
        state: String,
        generation: String,
        ati: String,
        at1: String,
        capturedAt: Date,
        events: [String] = []
    ) -> String {
        let stamp = captureStamp(capturedAt)
        var text = """
        GitLeaf \(info.display)
        iOS \(iosVersion)
        Device \(deviceModel)
        Adapter \(adapterName)
        Tier \(tier)
        State \(state)
        Leaf \(generation)
        ATI \(ati.isEmpty ? "—" : ati)
        AT@1 \(at1.isEmpty ? "—" : at1)
        Captured \(stamp)
        ATRV = OBD-port voltage as measured by the adapter
        """
        if !events.isEmpty {
            text += "\nEVENTS\n" + events.joined(separator: "\n")
        }
        return text
    }

    public static func document(header: String, body: String) -> String {
        header + "\n\n" + body
    }

    public static func captureStamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone.current
        return formatter.string(from: date)
    }
}
