import Foundation

/// Detects a physical jump from the vertical position of the tracked head
/// (normalized, bottom-left origin — up is +y). A slow EMA tracks the
/// player's standing height; a jump fires when the head rises clearly above
/// that baseline with real upward velocity. The baseline freezes while the
/// head is high so a jump can't drag it upward, and a cooldown stops one
/// hop from firing twice.
public struct JumpDetector: Sendable {
    public let riseThreshold: Double         // normalized units above baseline
    public let velocityThreshold: Double     // normalized units / second
    public let cooldown: TimeInterval
    public let baselineTau: TimeInterval

    private var baseline: Double?
    private var lastY: Double?
    private var lastT: TimeInterval?
    private var cooldownUntil: TimeInterval = -.infinity

    public init(riseThreshold: Double = 0.075, velocityThreshold: Double = 0.35,
                cooldown: TimeInterval = 1.2, baselineTau: TimeInterval = 1.5) {
        self.riseThreshold = riseThreshold
        self.velocityThreshold = velocityThreshold
        self.cooldown = cooldown
        self.baselineTau = baselineTau
    }

    /// Feed one head-y sample; returns true exactly when a jump is detected.
    public mutating func feed(y: Double, at t: TimeInterval) -> Bool {
        defer { lastY = y; lastT = t }
        guard let lt = lastT, t > lt, let ly = lastY else {
            baseline = y
            return false
        }
        let dt = min(t - lt, 0.1)
        if var b = baseline {
            if y < b + riseThreshold / 2 {                 // freeze baseline mid-jump
                b += (y - b) * (1 - exp(-dt / baselineTau))
                baseline = b
            }
        } else {
            baseline = y
        }
        let velocity = (y - ly) / dt
        if t >= cooldownUntil, let b = baseline,
           y - b > riseThreshold, velocity > velocityThreshold {
            cooldownUntil = t + cooldown
            return true
        }
        return false
    }

    /// Forget history (tracking loss); the next sample re-seeds the baseline.
    public mutating func reset() {
        baseline = nil
        lastY = nil
        lastT = nil
    }
}
