import Foundation

/// Keeps the screen awake only while a real adapter session is up.
public enum IdleTimerPolicy {
    public static func shouldDisable(_ state: CockpitConnectionState) -> Bool {
        switch state {
        case .initializing, .noResponse, .parseError, .waitingForData, .live, .stale:
            return true
        case .idle, .scanning, .connecting, .failed, .demo:
            return false
        }
    }
}

public enum SceneLog {
    public static func line(for phase: String) -> String {
        "SCENE \(phase)"
    }
}
