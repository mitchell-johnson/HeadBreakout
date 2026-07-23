import Foundation
import CoreGraphics

/// D2 policy: one paddle, controlled by the largest face, with sticky hysteresis.
/// - Continuity first: the primary is the face nearest the previous primary's
///   center (within `gateRadius`) — control does not jitter between faces.
/// - Challenger hysteresis: a different face takes control only after being
///   `challengerAreaRatio`× larger for `challengerFramesToSwitch` consecutive frames.
/// - Loss grace: brief detection dropouts do not lose control; after
///   `lostGrace` control falls to the largest remaining face.
public struct PrimaryFaceSelector {
    public var gateRadius = 0.25                 // normalized distance for identity continuity
    public var challengerAreaRatio = 1.35        // how much bigger a challenger must be…
    public var challengerFramesToSwitch = 45     // …for this many consecutive frames (~1.5 s @30fps)
    public var lostGrace: TimeInterval = 0.5     // hold control through brief detection dropouts

    private var primaryCenter: CGPoint?
    private var challengerFrames = 0
    private var lastSeen: TimeInterval = 0

    public init() {}

    /// `boxes` in any consistent normalized space (we pass mirrored rects).
    /// Returns the primary index or nil (no faces / momentary primary loss).
    public mutating func selectPrimary(boxes: [CGRect], now: TimeInterval) -> Int? {
        guard !boxes.isEmpty else {
            if primaryCenter != nil, now - lastSeen > lostGrace {
                primaryCenter = nil
                challengerFrames = 0
            }
            return nil
        }
        func area(_ r: CGRect) -> Double { Double(r.width * r.height) }
        let largestIdx = boxes.indices.max(by: { area(boxes[$0]) < area(boxes[$1]) })!
        guard let pc = primaryCenter else {
            adopt(boxes[largestIdx], now: now)
            return largestIdx
        }

        let continuation = boxes.indices                                  // nearest within gate
            .map { (i: $0, d: hypot(Double(boxes[$0].midX - pc.x), Double(boxes[$0].midY - pc.y))) }
            .filter { $0.d < gateRadius }
            .min(by: { $0.d < $1.d })?.i
        guard let cont = continuation else {
            if now - lastSeen > lostGrace {
                adopt(boxes[largestIdx], now: now)
                return largestIdx
            }
            return nil                                                    // momentary loss: hold
        }
        if largestIdx != cont, area(boxes[largestIdx]) > challengerAreaRatio * area(boxes[cont]) {
            challengerFrames += 1
            if challengerFrames >= challengerFramesToSwitch {
                adopt(boxes[largestIdx], now: now)
                return largestIdx
            }
        } else {
            challengerFrames = 0
        }
        follow(boxes[cont], now: now)
        return cont
    }

    /// A new primary takes over: identity hysteresis restarts, so the
    /// displaced face must earn another full challenger streak to flip back.
    private mutating func adopt(_ box: CGRect, now: TimeInterval) {
        follow(box, now: now)
        challengerFrames = 0
    }

    /// The same primary moved: update its center, keep the challenger streak.
    private mutating func follow(_ box: CGRect, now: TimeInterval) {
        primaryCenter = CGPoint(x: box.midX, y: box.midY)
        lastSeen = now
    }
}
