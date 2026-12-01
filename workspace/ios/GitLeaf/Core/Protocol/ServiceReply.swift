import Foundation

/// A debug-only check that a service reply is a UDS negative response.
public enum ServiceReply {
    public static func isNegative(_ raw: String) -> Bool {
        let tokens = raw.uppercased().split { !$0.isHexDigit }
        return tokens.contains { $0 == "7F" || $0.hasPrefix("7F") && $0.count > 2 }
    }
}
