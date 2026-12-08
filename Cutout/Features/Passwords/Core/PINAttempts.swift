import Foundation

/// Wording for the security key's remaining PIN attempts. The number always comes from the key.
nonisolated enum PINAttempts {
    nonisolated enum Level: Equatable {
        case normal, limited, critical, blocked
    }

    static func level(_ remaining: Int) -> Level {
        switch remaining {
        case ..<1: return .blocked
        case 1: return .critical
        case 2...3: return .limited
        default: return .normal
        }
    }

    static func summary(_ remaining: Int) -> String {
        remaining == 1 ? "1 attempt remaining." : "\(max(remaining, 0)) attempts remaining."
    }

    static func message(_ remaining: Int) -> String {
        switch level(remaining) {
        case .normal:
            return remaining == 1 ? "1 attempt remaining" : "\(remaining) attempts remaining"
        case .limited:
            return summary(remaining) + " Too many incorrect attempts will block your security key."
        case .critical:
            return summary(remaining) + " Another incorrect attempt will block your security key."
        case .blocked:
            return "This security key's PIN is blocked."
        }
    }
}
