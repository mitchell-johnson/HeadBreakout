import Testing
import Foundation
import CoreGraphics
@testable import HeadBreakoutCore

@Suite struct CoreLogicTests {

    @Test func levelsAreWellFormed() {
        #expect(LevelLibrary.levels.count >= 5)
        for spec in LevelLibrary.levels {
            #expect(LevelSpec.validate(spec).isEmpty, "level \(spec.number): \(LevelSpec.validate(spec))")
            for row in spec.rows {
                #expect(row.count == LevelLibrary.columns)
                #expect(row.allSatisfy { LevelSpec.validCells.contains($0) })
            }
            #expect(spec.destructibleCount > 0)
        }
        for (a, b) in zip(LevelLibrary.levels, LevelLibrary.levels.dropFirst()) {
            #expect(a.ballSpeed < b.ballSpeed, "ball speeds must strictly increase")
        }
        // The fun bricks actually appear, and E/P count toward level clear.
        let allCells = LevelLibrary.levels.flatMap(\.rows).joined()
        #expect(allCells.contains("E"), "no explosive bricks anywhere")
        #expect(allCells.contains("P"), "no power-up bricks anywhere")
        let spec = LevelSpec(number: 99, name: "t", ballSpeed: 1, rows: ["EP1.X" + String(repeating: ".", count: 8)])
        #expect(spec.destructibleCount == 3)
    }

    @Test func jumpDetectorFiresOncePerHopAndIgnoresDrift() {
        var d = JumpDetector()
        var t = 0.0
        // 2 s of standing still — no jumps.
        for _ in 0..<60 {
            let jumped = d.feed(y: 0.50, at: t)
            #expect(!jumped)
            t += 1.0 / 30
        }
        // A real hop: rapid rise 0.52 → 0.62 → exactly one fire.
        var fired = 0
        for y in stride(from: 0.52, through: 0.62, by: 0.025) {
            if d.feed(y: y, at: t) { fired += 1 }
            t += 1.0 / 30
        }
        #expect(fired == 1)
        // Descent inside the cooldown never re-fires.
        for y in [0.62, 0.60, 0.55, 0.52, 0.50] {
            let jumped = d.feed(y: y, at: t)
            #expect(!jumped)
            t += 1.0 / 30
        }
        // After the cooldown an identical hop fires again.
        t += 1.5
        let settled = d.feed(y: 0.50, at: t)
        #expect(!settled)
        t += 1.0 / 30
        fired = 0
        for y in stride(from: 0.52, through: 0.62, by: 0.025) {
            if d.feed(y: y, at: t) { fired += 1 }
            t += 1.0 / 30
        }
        #expect(fired == 1)

        // Slow drift upward (standing on tiptoes / camera tilt) never fires:
        // velocity stays far below the threshold and the baseline follows.
        var drift = JumpDetector()
        var td = 0.0
        var y = 0.50
        var driftFired = false
        for _ in 0..<240 {                                 // 8 s, +0.12 total
            if drift.feed(y: y, at: td) { driftFired = true }
            y += 0.0005
            td += 1.0 / 30
        }
        #expect(!driftFired)
    }

    @Test func powerUpPickIsTotalAndWeighted() {
        // Boundary rolls never crash and always return a case.
        _ = PowerUp.pick(roll: 0)
        _ = PowerUp.pick(roll: 0.999_999_999)
        _ = PowerUp.pick(roll: -1)                        // clamped
        _ = PowerUp.pick(roll: 2)                         // clamped
        // Sweeping the roll space hits every case in declaration order.
        let seen = Set((0..<1000).map { PowerUp.pick(roll: Double($0) / 1000) })
        #expect(seen == Set(PowerUp.allCases))
        // First and last cases own the ends of the range.
        #expect(PowerUp.pick(roll: 0) == PowerUp.allCases.first!)
        #expect(PowerUp.pick(roll: 0.999_999) == PowerUp.allCases.last!)
        #expect(PowerUp.allCases.allSatisfy { $0.weight > 0 })
    }

    @Test func oneEuroConvergesToConstantInput() {
        var filter = OneEuroFilter()
        _ = filter.filter(0, at: 0)                       // step from 0 → 1
        var y = 0.0
        for i in 1...120 { y = filter.filter(1, at: Double(i) / 30) }   // 4 s @ 30 Hz
        #expect(abs(y - 1) < 0.01, "did not converge within 1%: \(y)")

        // Step response settles monotonically toward the target (no overshoot blowup).
        var f2 = OneEuroFilter()
        _ = f2.filter(0, at: 0)
        var prev = 0.0
        for i in 1...60 {
            let v = f2.filter(1, at: Double(i) / 30)
            #expect(v >= prev - 1e-9 && v <= 1 + 1e-9)
            prev = v
        }

        // Repeated timestamps must not produce NaN.
        let repeated = filter.filter(1, at: 4.0)
        #expect(!repeated.isNaN)
        let again = filter.filter(0.5, at: 4.0)
        #expect(!again.isNaN)
    }

    @Test func primarySelectorSticksThenSwitches() {
        var selector = PrimaryFaceSelector()
        let primary = CGRect(x: 0.40, y: 0.40, width: 0.20, height: 0.20)     // area 0.04
        let small = CGRect(x: 0.02, y: 0.02, width: 0.10, height: 0.10)       // area 0.01
        let challenger = CGRect(x: 0.00, y: 0.55, width: 0.30, height: 0.30)  // area 0.09, outside gate

        // Largest face adopted on first sight; continuity beats size thereafter.
        #expect(selector.selectPrimary(boxes: [small, primary], now: 0) == 1)

        // A bigger challenger must dominate for 45 consecutive frames to take over.
        var t = 1.0 / 30
        for _ in 1...44 {
            #expect(selector.selectPrimary(boxes: [primary, challenger], now: t) == 0)
            t += 1.0 / 30
        }
        #expect(selector.selectPrimary(boxes: [primary, challenger], now: t) == 1)

        // Hysteresis restarts after the handover: the displaced face popping up
        // larger for a single frame must not flip control straight back.
        t += 1.0 / 30
        let bigOld = CGRect(x: 0.35, y: 0.35, width: 0.40, height: 0.40)      // area 0.16 > 1.35·0.09
        #expect(selector.selectPrimary(boxes: [bigOld, challenger], now: t) == 1)

        // Momentary loss of the (new) primary: hold within grace, then fall back
        // to the largest remaining face once grace expires.
        let lossStart = t
        #expect(selector.selectPrimary(boxes: [primary], now: lossStart + 0.1) == nil)
        #expect(selector.selectPrimary(boxes: [primary], now: lossStart + 0.6) == 0)

        // Empty frame → nil, always.
        #expect(selector.selectPrimary(boxes: [], now: lossStart + 0.7) == nil)
        var empty = PrimaryFaceSelector()
        #expect(empty.selectPrimary(boxes: [], now: 0) == nil)
    }

    @Test @MainActor func progressStoreRoundTrips() {
        let suite = "headbreakout.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ProgressStore(defaults: defaults)
        #expect(store.highestUnlockedLevel == 1)          // fresh default
        store.highestUnlockedLevel = 4
        store.highScore = 4321

        // A fresh store over the same suite simulates an app restart.
        let restarted = ProgressStore(defaults: defaults)
        #expect(restarted.highestUnlockedLevel == 4)
        #expect(restarted.highScore == 4321)

        // Monotonicity: cannot lower unlock or high score.
        restarted.highestUnlockedLevel = 2
        #expect(restarted.highestUnlockedLevel == 4)
        restarted.highScore = 5
        #expect(restarted.highScore == 4321)

        // Unlock is clamped to the level count.
        restarted.highestUnlockedLevel = 99
        #expect(restarted.highestUnlockedLevel == LevelLibrary.levels.count)
    }

    @Test func scoreRulesExtraLives() {
        #expect(ScoreRules.extraLives(oldScore: 9_990, newScore: 10_010) == 1)
        #expect(ScoreRules.extraLives(oldScore: 0, newScore: 25_000) == 2)
        #expect(ScoreRules.extraLives(oldScore: 10_010, newScore: 10_020) == 0)   // no double award
        #expect(ScoreRules.extraLives(oldScore: 19_999, newScore: 20_000) == 1)
        #expect(ScoreRules.extraLives(oldScore: 0, newScore: 9_999) == 0)
    }

    @Test func boundedMappingSpansCalibratedRoom() {
        // Walked-out bounds map linearly onto [0,1] and clamp outside.
        #expect(HeadMapping.boundedPosition(mirroredX: 0.2, left: 0.2, right: 0.8) == 0.0)
        #expect(HeadMapping.boundedPosition(mirroredX: 0.8, left: 0.2, right: 0.8) == 1.0)
        #expect(abs(HeadMapping.boundedPosition(mirroredX: 0.5, left: 0.2, right: 0.8) - 0.5) < 1e-9)
        #expect(HeadMapping.boundedPosition(mirroredX: 0.1, left: 0.2, right: 0.8) == 0.0)
        #expect(HeadMapping.boundedPosition(mirroredX: 0.9, left: 0.2, right: 0.8) == 1.0)
        // Degenerate bounds pin to center rather than dividing by ~zero.
        #expect(HeadMapping.boundedPosition(mirroredX: 0.4, left: 0.5, right: 0.5) == 0.5)
    }

    @Test func dwellCaptureLocksOnHoldAndFallsBackOnTimeout() {
        // Walk (during grace), then hold still → captures the held position.
        var d = DwellCapture()
        var t = 0.0
        var captured: Double?
        for i in 0..<200 where captured == nil {
            let x = i < 60 ? 0.5 - Double(i) * 0.004 : 0.26   // walk left 2 s, then hold
            captured = d.feed(x: x, at: t)
            t += 1.0 / 30
        }
        #expect(captured != nil)
        #expect(abs((captured ?? 0) - 0.26) < 0.01)

        // Never holds still → timeout still yields a trailing-window mean.
        var jittery = DwellCapture()
        var tj = 0.0
        var timeoutCapture: Double?
        var i = 0
        while timeoutCapture == nil && tj < 12 {
            let x = 0.3 + (i % 2 == 0 ? 0.03 : -0.03)         // ±0.03 exceeds tolerance
            timeoutCapture = jittery.feed(x: x, at: tj)
            i += 1
            tj += 1.0 / 30
        }
        #expect(timeoutCapture != nil)
        #expect(abs((timeoutCapture ?? 0) - 0.3) < 0.02)
        #expect(tj >= jittery.timeout - 0.5)                   // not before the timeout

        // A tracking dropout restarts the capture: the timeout budget must not
        // span the gap and force-capture moments after reacquire — the fresh
        // grace delay applies again before the new position can lock in.
        var gappy = DwellCapture()
        var tg = 0.0
        for i in 0..<210 {                                    // 7 s of jitter, nothing captured
            #expect(gappy.feed(x: 0.3 + (i % 2 == 0 ? 0.03 : -0.03), at: tg) == nil)
            tg += 1.0 / 30
        }
        tg += 3                                               // face lost for 3 s
        var regained: Double?
        var sinceReacquire = 0.0
        while regained == nil && sinceReacquire < 12 {
            regained = gappy.feed(x: 0.9, at: tg)             // reacquired, holding still
            tg += 1.0 / 30
            sinceReacquire += 1.0 / 30
        }
        #expect(regained != nil)
        #expect(abs((regained ?? 0) - 0.9) < 0.01)
        #expect(sinceReacquire >= gappy.graceDelay)

        // Grace delay: standing still from the very start captures no earlier
        // than grace + stable window.
        var eager = DwellCapture()
        var te = 0.0
        var eagerCapture: Double?
        while eagerCapture == nil && te < 5 {
            eagerCapture = eager.feed(x: 0.7, at: te)
            te += 1.0 / 30
        }
        #expect(eagerCapture != nil)
        #expect(te >= eager.graceDelay)
    }

    @Test @MainActor func calibrationStoreValidatesAndRoundTrips() {
        let suite = "headbreakout.tests.calib.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CalibrationStore(defaults: defaults)
        #expect(store.bounds == nil)                       // fresh: no calibration
        #expect(!store.save(left: 0.5, right: 0.55))       // narrower than minSpan → rejected
        #expect(store.bounds == nil)
        #expect(store.save(left: 0.2, right: 0.8))
        #expect(store.bounds?.left == 0.2)
        #expect(store.bounds?.right == 0.8)

        let reopened = CalibrationStore(defaults: defaults)
        #expect(reopened.bounds?.left == 0.2)              // survives "restart"
        reopened.clear()
        #expect(reopened.bounds == nil)
    }

    @Test func paddleMappingClamps() {
        let gain = 2.2
        #expect(HeadMapping.normalizedPosition(mirroredX: 0.5, center: 0.5, gain: gain) == 0.5)
        #expect(HeadMapping.normalizedPosition(mirroredX: 1.0, center: 0.5, gain: gain) == 1.0)
        #expect(HeadMapping.normalizedPosition(mirroredX: 0.0, center: 0.5, gain: gain) == 0.0)

        // After recentering on an off-center head position (R key).
        #expect(HeadMapping.normalizedPosition(mirroredX: 0.8, center: 0.8, gain: gain) == 0.5)
        let partial = HeadMapping.normalizedPosition(mirroredX: 1.0, center: 0.8, gain: gain)
        #expect(abs(partial - 0.94) < 1e-9)
        #expect(HeadMapping.normalizedPosition(mirroredX: 0.0, center: 0.8, gain: gain) == 0.0)
    }
}
