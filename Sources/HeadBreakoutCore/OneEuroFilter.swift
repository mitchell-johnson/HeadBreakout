import Foundation

/// One Euro filter (Casiez et al.): adaptive low-pass — heavy smoothing at low
/// speed (kills jitter when holding still), light smoothing at high speed
/// (minimal lag on fast moves).
public struct OneEuroFilter {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double

    private var xPrev: Double?
    private var dxPrev = 0.0
    private var tPrev: TimeInterval?

    public init(minCutoff: Double = 1.2, beta: Double = 0.03, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    private func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * .pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    public mutating func filter(_ x: Double, at t: TimeInterval) -> Double {
        guard let xp = xPrev, let tp = tPrev, t > tp else {
            xPrev = x
            tPrev = t
            return x
        }
        let dt = t - tp
        let dx = (x - xp) / dt
        let aD = alpha(cutoff: dCutoff, dt: dt)
        let dxHat = aD * dx + (1 - aD) * dxPrev              // smoothed derivative
        let cutoff = minCutoff + beta * abs(dxHat)           // speed-adaptive cutoff
        let a = alpha(cutoff: cutoff, dt: dt)
        let xHat = a * x + (1 - a) * xp
        xPrev = xHat
        dxPrev = dxHat
        tPrev = t
        return xHat
    }

    public mutating func reset() {
        xPrev = nil
        dxPrev = 0
        tPrev = nil
    }
}
