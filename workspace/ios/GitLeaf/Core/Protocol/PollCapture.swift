import Foundation

public enum PollTimingLog {
    public static func cycle(milliseconds: Int, commands: Int, timeouts: Int) -> String {
        "poll \(milliseconds)ms commands=\(commands) timeouts=\(timeouts)"
    }

    public static func command(name: String, milliseconds: Int) -> String {
        "cmd \(name) \(milliseconds)ms"
    }
}

public enum ATRVSchedule {
    public static let interval: TimeInterval = 60

    public static func isDue(lastAt: Date?, now: Date) -> Bool {
        guard let lastAt else { return true }
        return now.timeIntervalSince(lastAt) >= interval
    }

    /// `nil` when the adapter did not return a voltage, so the caller does not treat it as a poll failure.
    public static func logLine(reply: String) -> String? {
        let cleaned = reply
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: ">", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.contains("?"), !cleaned.uppercased().contains("ERROR") else { return nil }
        let token = cleaned.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? cleaned
        guard token.range(of: #"^\d+(\.\d+)?V$"#, options: .regularExpression) != nil else { return nil }
        let number = token.dropLast()
        return "12V(ATRV)=\(number)V"
    }
}

public enum LogMark {
    public static let chips = [
        "Ignition ON", "READY", "Pressed accelerator", "Regen",
        "Charging started", "Unplugged", "Screen locked"
    ]
}
