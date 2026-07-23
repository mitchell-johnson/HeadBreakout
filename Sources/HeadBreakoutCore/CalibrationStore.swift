import Foundation

/// Persisted room-calibration bounds (mirrored normalized head x). When set,
/// paddle control maps the player's walked-out left/right limits to the full
/// arena instead of the default center+gain mapping.
@MainActor
public final class CalibrationStore {
    public static let shared = CalibrationStore(defaults: .standard)
    public static let minSpan = 0.15                       // bounds closer than this are rejected

    public init(defaults: UserDefaults) { self.defaults = defaults }   // injectable for tests
    private let defaults: UserDefaults

    public var bounds: (left: Double, right: Double)? {    // keys: "calibrationLeftX/RightX"
        guard defaults.object(forKey: "calibrationLeftX") != nil,
              defaults.object(forKey: "calibrationRightX") != nil else { return nil }
        let left = defaults.double(forKey: "calibrationLeftX")
        let right = defaults.double(forKey: "calibrationRightX")
        guard right - left >= CalibrationStore.minSpan else { return nil }
        return (left, right)
    }

    /// Saves only a sane calibration; returns false (and stores nothing) when
    /// the bounds are reversed or narrower than `minSpan`.
    @discardableResult
    public func save(left: Double, right: Double) -> Bool {
        guard right - left >= CalibrationStore.minSpan else { return false }
        defaults.set(left, forKey: "calibrationLeftX")
        defaults.set(right, forKey: "calibrationRightX")
        return true
    }

    public func clear() {
        defaults.removeObject(forKey: "calibrationLeftX")
        defaults.removeObject(forKey: "calibrationRightX")
    }
}
