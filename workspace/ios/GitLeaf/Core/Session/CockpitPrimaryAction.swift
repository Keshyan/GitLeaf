import Foundation

/// The Cockpit's main button. Demo mode has no Connect; the Adapter tab owns that toggle.
public enum CockpitPrimaryAction: Equatable, Sendable {
    case connect
    case disconnect

    public static func resolve(state: CockpitConnectionState, demo: Bool) -> CockpitPrimaryAction? {
        if demo { return nil }
        switch state {
        case .idle, .failed:
            return .connect
        case .scanning, .connecting, .initializing, .noResponse, .parseError, .waitingForData, .live, .stale:
            return .disconnect
        case .demo:
            return nil
        }
    }
}
