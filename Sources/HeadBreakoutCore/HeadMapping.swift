import Foundation

/// Gain-mapping from mirrored head x to a normalized paddle position.
/// Lives in Core so the clamping math is unit-testable (`paddleMappingClamps`).
public enum HeadMapping {
    /// Amplifies head motion around a calibrated center (`R` recenters) and
    /// clamps to [0,1]; 0.5 means "paddle centered".
    public static func normalizedPosition(mirroredX: Double, center: Double, gain: Double) -> Double {
        min(max(0.5 + (mirroredX - center) * gain, 0), 1)
    }

    /// Room-calibrated mapping: the player's walked-out left/right limits span
    /// the whole paddle range. Clamped; degenerate bounds pin to center.
    public static func boundedPosition(mirroredX: Double, left: Double, right: Double) -> Double {
        guard right - left > 0.0001 else { return 0.5 }
        return min(max((mirroredX - left) / (right - left), 0), 1)
    }
}
