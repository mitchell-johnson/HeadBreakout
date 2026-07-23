import Foundation

/// UserDefaults-backed persistence with write-on-improve, monotonic semantics:
/// values can never go down, and the unlock getter is clamped to the level
/// count so stale defaults can never index out of range.
@MainActor
public final class ProgressStore {
    public static let shared = ProgressStore(defaults: .standard)

    public init(defaults: UserDefaults) { self.defaults = defaults }   // injectable for tests
    private let defaults: UserDefaults

    public var highestUnlockedLevel: Int {   // keys: "highestUnlockedLevel", "highScore"
        get { min(max(1, defaults.integer(forKey: "highestUnlockedLevel")), LevelLibrary.levels.count) }
        set { defaults.set(max(newValue, highestUnlockedLevel), forKey: "highestUnlockedLevel") } // monotonic
    }

    public var highScore: Int {
        get { defaults.integer(forKey: "highScore") }
        set { if newValue > highScore { defaults.set(newValue, forKey: "highScore") } }           // monotonic
    }
}
