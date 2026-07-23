import Foundation
import CoreGraphics

/// Every tuning constant in the game (PLAN §8) plus the fixed geometry (D11, §5.7).
enum Config {
    // Scene / window
    static let sceneSize = CGSize(width: 1024, height: 768)

    // Camera preview overlay (top-right; SKView is non-flipped, origin bottom-left)
    static let previewSize = CGSize(width: 192, height: 144)
    static let previewFrame = CGRect(x: sceneSize.width - previewSize.width - 12,
                                     y: sceneSize.height - previewSize.height - 12,
                                     width: previewSize.width, height: previewSize.height)
    // The preview sits above the Metal content and covers the top-right brick
    // columns — translucent so bricks and ball remain visible through it.
    static let previewAlpha: CGFloat = 0.45

    // Head control
    static let oneEuroMinCutoff = 1.2      // Hz — stage-1 smoothing (jitter vs lag)
    static let oneEuroBeta = 0.03
    static let paddleTau = 0.050           // s — stage-2 exponential approach
    static let headGain = 2.2              // head-motion → paddle-travel amplification
    static let faceLostGrace: TimeInterval = 0.75
    static let resumeCountdown: TimeInterval = 1.0

    // Keyboard fallback
    static let keyboardSpeed: CGFloat = 900          // pt/s
    static let keyboardOverrideHold: TimeInterval = 0.6

    // Phase timers
    static let serveDelay: TimeInterval = 1.5
    static let introDelay: TimeInterval = 1.2
    static let clearDelay: TimeInterval = 2.5

    // Gameplay geometry (§5.7)
    static let paddleSize = CGSize(width: 120, height: 16)
    static let paddleY: CGFloat = 48
    static let ballRadius: CGFloat = 8
    static let bottomSensorY: CGFloat = 2
    static let playfieldTop: CGFloat = 728           // HUD strip occupies y ∈ [728, 768]
    static let arenaMinX: CGFloat = 0
    static let arenaWidth: CGFloat = 1024

    // Brick field: 13·70 + 12·4 = 958 → left margin 33; row i center y = 690 − 28·i
    static let brickSize = CGSize(width: 70, height: 24)
    static let brickGap: CGFloat = 4
    static let fieldLeftMargin: CGFloat = 33
    static let topRowCenterY: CGFloat = 690
    static let rowPitch: CGFloat = 28

    // Ball pacing (D8)
    static let speedUpPerPaddleHit: CGFloat = 0.015
    static let speedFactorCap: CGFloat = 1.25
    static let minVerticalVelocityFraction: CGFloat = 0.18

    // Co-op (second person in frame → second paddle + ball)
    static let coopJoinAfter: TimeInterval = 1.0     // stable second face before P2 joins
    static let coopLeaveAfter: TimeInterval = 1.5    // second face gone before P2 leaves

    // Jump-to-fireball (exercise mechanic) & the person ghost
    static let jumpRiseThreshold = 0.075             // normalized head rise above baseline
    static let jumpVelocityThreshold = 0.35          // normalized units/s upward
    static let jumpCooldown: TimeInterval = 1.2
    static let jumpBoostWindow: TimeInterval = 1.25  // ball ETA to paddle that counts as "incoming"
    static let fireballDuration: TimeInterval = 6
    static let ghostAlpha: CGFloat = 0.16
    static let segmentationFrameStride = 2           // run person segmentation every Nth frame

    // Power-ups (P bricks) & explosions (E bricks)
    static let powerUpFallSpeed: CGFloat = 170       // pt/s straight down
    static let widePaddleWidth: CGFloat = 184
    static let widePaddleDuration: TimeInterval = 12
    static let slowBallFactor: CGFloat = 0.62
    static let slowBallDuration: TimeInterval = 10
    static let explosionRadiusX: CGFloat = brickSize.width + brickGap + 2    // one column each side
    static let explosionRadiusY: CGFloat = rowPitch + 2                      // one row each side

    // Fonts (system-installed; zero bundled resources, D10)
    static let fontBold = "HelveticaNeue-Bold"
    static let font = "HelveticaNeue"
}
