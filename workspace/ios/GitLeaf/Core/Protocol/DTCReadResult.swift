import Foundation

/// What a `19 02` reply actually said. An empty list is not the same as "not read".
public enum DTCReadResult: Equatable, Sendable {
    case notRead
    case notSupported
    case positiveNone
    case positive([DTCEntry])

    /// Positive only when the first byte is `0x59`. `7F` is a negative response.
    /// The DTC list still comes from `LeafCANParser.decodeUDSDTCs`.
    public static func interpret(_ bytes: [UInt8]?, ecu: String = "LBC") -> DTCReadResult {
        guard let bytes, let first = bytes.first else { return .notRead }
        if first == 0x7F { return .notSupported }
        guard first == 0x59 else { return .notRead }
        let found = LeafCANParser.decodeUDSDTCs(bytes, ecu: ecu)
        return found.isEmpty ? .positiveNone : .positive(found)
    }

    public var caption: String {
        switch self {
        case .notRead:
            return "DTCs not read"
        case .notSupported:
            return "Not supported by this ECU"
        case .positiveNone:
            return "Battery computer: no stored DTCs (other ECUs not read)"
        case .positive:
            return ""
        }
    }
}
