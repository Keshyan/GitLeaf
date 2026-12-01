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

/// Ring buffer of adapter traffic. It is not cleared when the user reconnects.
public struct AdapterLog: Equatable, Sendable {
    public static let maxLines = 500
    public static let maxBytes = 64 * 1024
    public static let maxLineLength = 200

    public private(set) var entries: [AdapterLogEntry] = []

    public init() {}

    public mutating func append(kind: AdapterLogKind, text: String, now: Date = Date()) {
        let clipped = Self.clip(text)
        entries.append(AdapterLogEntry(time: now, kind: kind, text: clipped))
        trim()
    }

    public mutating func markConnectAttempt(_ number: Int, now: Date = Date()) {
        append(kind: .evt, text: "=== CONNECT ATTEMPT \(number) ===", now: now)
    }

    public func rendered(redactor: LogRedactor = LogRedactor()) -> String {
        var lines: [String] = []
        var previous: Date?
        for entry in entries {
            lines.append(Self.format(entry: entry, previous: previous, redactor: redactor))
            previous = entry.time
        }
        return lines.joined(separator: "\n")
    }

    public func tail(_ count: Int, redactor: LogRedactor = LogRedactor()) -> String {
        let all = rendered(redactor: redactor).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return all.suffix(count).joined(separator: "\n")
    }

    public static func clip(_ text: String) -> String {
        let flat = text
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if flat.count <= maxLineLength { return flat }
        return String(flat.prefix(maxLineLength))
    }

    private mutating func trim() {
        if entries.count > Self.maxLines {
            entries.removeFirst(entries.count - Self.maxLines)
        }
        while renderedByteCount > Self.maxBytes && entries.count > 1 {
            entries.removeFirst()
        }
    }

    private var renderedByteCount: Int {
        rendered().utf8.count
    }

    static func format(entry: AdapterLogEntry, previous: Date?, redactor: LogRedactor) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        let delta = previous.map { Int((entry.time.timeIntervalSince($0) * 1000).rounded()) } ?? 0
        let body = redactor.redact(entry.text)
        return "\(formatter.string(from: entry.time)) +\(delta)ms \(entry.kind.rawValue) \(body)"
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
        output = Self.replaceUUIDs(output)
        output = Self.replace(output, pattern: "\\b[A-HJ-NPR-Z0-9]{17}\\b", with: "[VIN]")
        output = Self.replace(output, pattern: "-?\\d{1,3}\\.\\d+\\s*,\\s*-?\\d{1,3}\\.\\d+", with: "[ADDR]")
        output = Self.replace(output, pattern: "\\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\\b", with: "[ADDR]")
        output = Self.replace(output, pattern: "\\b[0-9A-Fa-f]{12}\\b", with: "[ADDR]")
        output = Self.replace(output, pattern: "\\b[0-9A-Fa-f]{6}\\b", with: "[ADDR]")
        if redactAdapterName {
            let name = adapterName.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.count >= 3 {
                output = output.replacingOccurrences(of: name, with: "[NAME]")
            }
        }
        return output
    }

    private static func replaceUUIDs(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\\b") else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: range).reversed()
        var output = text
        for match in matches {
            guard let swiftRange = Range(match.range, in: output) else { continue }
            let token = String(output[swiftRange])
            let prefix = String(token.prefix(4))
            output.replaceSubrange(swiftRange, with: prefix + "…")
        }
        return output
    }

    private static func replace(_ text: String, pattern: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
}

public enum AdapterLogExport {
    public static func fileName(date: Date, version: String, commit: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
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
        capturedAt: Date
    ) -> String {
        let stamp = captureStamp(capturedAt)
        return """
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
        """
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
