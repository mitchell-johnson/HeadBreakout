import Foundation

/// Power-ups dropped by `P` bricks. Weighted so paddle/ball modifiers are
/// common and extra lives stay rare.
public enum PowerUp: CaseIterable, Sendable {
    case widePaddle
    case slowBall
    case bonusPoints
    case extraLife

    public var weight: Int {
        switch self {
        case .widePaddle: 35
        case .slowBall: 30
        case .bonusPoints: 25
        case .extraLife: 10
        }
    }

    /// Deterministic weighted pick from a roll in [0, 1); testable without randomness.
    public static func pick(roll: Double) -> PowerUp {
        let total = Double(allCases.reduce(0) { $0 + $1.weight })
        var r = min(max(roll, 0), 0.999_999_9) * total
        for p in allCases {
            r -= Double(p.weight)
            if r < 0 { return p }
        }
        return allCases[allCases.count - 1]
    }
}
