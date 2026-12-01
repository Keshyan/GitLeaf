import Foundation

public protocol OBDTransport: AnyObject {
    var name: String { get }
    var isConnected: Bool { get }
    func connect() async throws
    func disconnect()
    func sendCommand(_ command: String) async throws -> String
}

public enum OBDTransportError: Error, LocalizedError, Sendable {
    case bluetoothUnavailable
    case adapterNotFound
    case notConnected
    case timeout
    case invalidEndpoint
    case connectionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable: return "Bluetooth is powered off or unauthorized."
        case .adapterNotFound: return "No compatible OBD2 adapter found nearby."
        case .notConnected: return "Not connected"
        case .timeout: return "OBD2 adapter response timed out."
        case .invalidEndpoint: return "Wi-Fi OBD2 port is invalid."
        case .connectionFailed(let message): return message
        }
    }
}
