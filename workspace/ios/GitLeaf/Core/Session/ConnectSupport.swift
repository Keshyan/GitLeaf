import Foundation

/// Picks the adapter Cockpit Connect should open. A fresh install has no selection.
public enum ConnectSelection {
    public static func adapter(selected: AdapterSpec?) -> AdapterSpec {
        if let selected, selected.transport != .virtual {
            return selected
        }
        return AdapterCatalog.all.first { $0.id == "generic_ble" }
            ?? AdapterCatalog.all[0]
    }
}

/// Caption and hint for a connect failure. The hint is kept after the state becomes Failed.
public struct ConnectFailureReason: Equatable, Sendable {
    public var caption: String
    public var hint: String
    public var opensSettings: Bool

    public static let classicBluetoothNote = "iPhone cannot use a classic-Bluetooth adapter; a BLE adapter does not appear in iPhone Settings > Bluetooth"

    public init(caption: String, hint: String, opensSettings: Bool = false) {
        self.caption = caption
        self.hint = hint
        self.opensSettings = opensSettings
    }

    public static func from(message: String) -> ConnectFailureReason {
        let text = message.lowercased()
        if text.contains("powered off") {
            return ConnectFailureReason(caption: "Connection failed", hint: "Turn Bluetooth on")
        }
        if text.contains("unauthorized") {
            return ConnectFailureReason(
                caption: "Connection failed",
                hint: "Allow Bluetooth for GitLeaf in Settings",
                opensSettings: true
            )
        }
        if text.contains("adapter not found") || text.contains("no compatible") || text.contains("no adapter") {
            return ConnectFailureReason(
                caption: "Connection failed",
                hint: "No adapter found. Plug it in, turn the car on, and tap your adapter in the list\n\(classicBluetoothNote)"
            )
        }
        if text.contains("first atz") {
            return ConnectFailureReason(caption: "Connection failed", hint: "Timed out waiting for the first ATZ.")
        }
        if text.contains("connecting to the bluetooth") {
            return ConnectFailureReason(caption: "Connection failed", hint: "Timed out connecting to the adapter.")
        }
        if text.contains("services") {
            return ConnectFailureReason(caption: "Connection failed", hint: "Timed out discovering Bluetooth services.")
        }
        if text.contains("characteristics") {
            return ConnectFailureReason(caption: "Connection failed", hint: "Timed out discovering Bluetooth characteristics.")
        }
        if text.contains("notification") {
            return ConnectFailureReason(caption: "Connection failed", hint: "Timed out enabling Bluetooth notifications.")
        }
        return ConnectFailureReason(caption: "Connection failed", hint: message)
    }

    public static func from(error: Error) -> ConnectFailureReason {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return from(message: message)
    }
}
