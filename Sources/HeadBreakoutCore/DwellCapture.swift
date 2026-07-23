import Foundation

/// Captures a position by dwelling: once the fed samples stay within
/// `tolerance` for `stableDuration`, the mean of that stable window is
/// returned. A `graceDelay` gives the player time to start walking before
/// stability is considered, and a `timeout` fallback captures the mean of
/// the trailing window even if they never hold perfectly still.
public struct DwellCapture: Sendable {
    public let stableDuration: TimeInterval
    public let tolerance: Double
    public let timeout: TimeInterval
    public let graceDelay: TimeInterval
    /// A gap between samples longer than this restarts the capture: a tracking
    /// dropout must not burn the timeout budget, or the fallback would fire
    /// moments after reacquire while the player is still walking back.
    public let resetGap: TimeInterval

    private var samples: [(t: TimeInterval, x: Double)] = []
    private var startedAt: TimeInterval?

    public init(stableDuration: TimeInterval = 1.2, tolerance: Double = 0.025,
                timeout: TimeInterval = 8, graceDelay: TimeInterval = 1.5,
                resetGap: TimeInterval = 1.0) {
        self.stableDuration = stableDuration
        self.tolerance = tolerance
        self.timeout = timeout
        self.graceDelay = graceDelay
        self.resetGap = resetGap
    }

    /// True while a capture is pending and the trailing window is stable —
    /// drives "hold it…" UI feedback.
    public private(set) var isHoldingStill = false

    /// Feed one sample; returns the captured position exactly once, or nil.
    public mutating func feed(x: Double, at t: TimeInterval) -> Double? {
        if let last = samples.last, t - last.t > resetGap {
            startedAt = t
            samples.removeAll()
        }
        if startedAt == nil { startedAt = t }
        samples.append((t, x))
        samples.removeAll { $0.t < t - max(stableDuration, 0.01) }
        guard let started = startedAt, t - started >= graceDelay else {
            isHoldingStill = false
            return nil
        }
        let window = samples
        guard let first = window.first, t - first.t >= stableDuration * 0.95,
              let lo = window.map(\.x).min(), let hi = window.map(\.x).max() else {
            isHoldingStill = false
            return nil
        }
        let mean = window.map(\.x).reduce(0, +) / Double(window.count)
        if hi - lo < tolerance {
            isHoldingStill = true
            return mean
        }
        isHoldingStill = false
        if t - started >= timeout { return mean }           // never held still: take what we have
        return nil
    }
}
