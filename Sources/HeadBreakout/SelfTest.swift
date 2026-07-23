import Foundation
import CoreGraphics
import HeadBreakoutCore

/// Headless verification of the core logic inside the shipped binary.
/// Runs before any AppKit/AVFoundation object exists: no window, no TCC.
@MainActor
func runSelfTest() -> Int32 {
    var failures: [String] = []

    // 1. Levels: every spec valid, ≥ 5 levels, strictly increasing ball speed.
    if LevelLibrary.levels.count < 5 {
        failures.append("only \(LevelLibrary.levels.count) levels; need ≥ 5")
    }
    for spec in LevelLibrary.levels {
        failures.append(contentsOf: LevelSpec.validate(spec))
    }
    for (a, b) in zip(LevelLibrary.levels, LevelLibrary.levels.dropFirst()) where a.ballSpeed >= b.ballSpeed {
        failures.append("ball speeds not strictly increasing at level \(b.number)")
    }

    // 2. One Euro filter: converges to a constant input within 1% in 4 s @ 30 Hz.
    var filter = OneEuroFilter(minCutoff: Config.oneEuroMinCutoff, beta: Config.oneEuroBeta, dCutoff: 1.0)
    _ = filter.filter(0, at: 0)
    var y = 0.0
    for i in 1...120 { y = filter.filter(1, at: Double(i) / 30) }
    if abs(y - 1) > 0.01 { failures.append("OneEuroFilter did not converge: \(y)") }
    let repeated = filter.filter(1, at: 4.0)                   // repeated timestamp must not NaN
    if repeated.isNaN { failures.append("OneEuroFilter NaN on repeated timestamp") }

    // 3. Selector: continuity sticks, challenger switches only after sustained dominance.
    var selector = PrimaryFaceSelector()
    let primary = CGRect(x: 0.40, y: 0.40, width: 0.20, height: 0.20)
    let challenger = CGRect(x: 0.00, y: 0.55, width: 0.30, height: 0.30)   // bigger, outside gate
    if selector.selectPrimary(boxes: [primary], now: 0) != 0 {
        failures.append("selector did not adopt first face")
    }
    var t = 1.0 / 30
    var switched = -1
    for frame in 1...50 {
        if selector.selectPrimary(boxes: [primary, challenger], now: t) == 1 { switched = frame; break }
        t += 1.0 / 30
    }
    if switched != 45 { failures.append("selector switched at frame \(switched); expected 45") }
    if selector.selectPrimary(boxes: [], now: t + 0.1) != nil {
        failures.append("selector returned a face for an empty frame")
    }

    // 4. Score rules: extra-life thresholds.
    if ScoreRules.extraLives(oldScore: 9_990, newScore: 10_010) != 1 { failures.append("extraLives 9990→10010 != 1") }
    if ScoreRules.extraLives(oldScore: 0, newScore: 25_000) != 2 { failures.append("extraLives 0→25000 != 2") }
    if ScoreRules.extraLives(oldScore: 10_010, newScore: 10_020) != 0 { failures.append("extraLives double-award") }

    // 5. ProgressStore round-trip on a throwaway suite.
    let suite = "headbreakout.selftest.\(UUID().uuidString)"
    if let defaults = UserDefaults(suiteName: suite) {
        let store = ProgressStore(defaults: defaults)
        store.highestUnlockedLevel = 3
        store.highScore = 1234
        let reread = ProgressStore(defaults: defaults)
        if reread.highestUnlockedLevel != 3 { failures.append("unlock round-trip failed") }
        if reread.highScore != 1234 { failures.append("high-score round-trip failed") }
        reread.highestUnlockedLevel = 2
        if reread.highestUnlockedLevel != 3 { failures.append("unlock not monotonic") }
        reread.highScore = 5
        if reread.highScore != 1234 { failures.append("high score not monotonic") }
        reread.highestUnlockedLevel = 99
        if reread.highestUnlockedLevel != LevelLibrary.levels.count { failures.append("unlock not clamped") }
        defaults.removePersistentDomain(forName: suite)
    } else {
        failures.append("could not create UserDefaults suite")
    }

    // 6. Head mapping clamps.
    if HeadMapping.normalizedPosition(mirroredX: 1.0, center: 0.5, gain: Config.headGain) != 1.0
        || HeadMapping.normalizedPosition(mirroredX: 0.0, center: 0.5, gain: Config.headGain) != 0.0 {
        failures.append("head mapping does not clamp")
    }

    if failures.isEmpty {
        print("SELFTEST PASS")
        return 0
    }
    for f in failures { print("SELFTEST FAIL: \(f)") }
    return 1
}
