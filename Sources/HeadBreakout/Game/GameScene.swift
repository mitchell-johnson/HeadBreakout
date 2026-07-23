import SpriteKit
import QuartzCore
import HeadBreakoutCore

/// The playfield. SKScene subclasses are MainActor-isolated on macOS (via
/// NSResponder); the contact delegate is conformed to with @preconcurrency
/// because SpriteKit invokes it on the main thread during simulation (D5).
final class GameScene: SKScene, @preconcurrency SKPhysicsContactDelegate {
    var onExitToMenu: (() -> Void)?

    // MARK: Nodes
    let gameLayer = SKNode()
    private let hud = HUDNode()
    private let overlay = SKNode()
    private let overlayBackdrop = SKSpriteNode(color: NSColor.black.withAlphaComponent(0.65),
                                               size: Config.sceneSize)
    private let overlayTitle = GameScene.overlayLabel(fontSize: 56, bold: true)
    private let overlaySubtitle = GameScene.overlayLabel(fontSize: 26, bold: false)
    private let overlayFooter = GameScene.overlayLabel(fontSize: 18, bold: false)
    static let paddleColor = NSColor(calibratedRed: 0.39, green: 0.83, blue: 1.00, alpha: 1)
    static let widePaddleColor = NSColor(calibratedRed: 0.35, green: 0.90, blue: 0.55, alpha: 1)
    let paddle = SKSpriteNode(color: GameScene.paddleColor, size: Config.paddleSize)
    let ball: SKShapeNode = {
        let node = SKShapeNode(circleOfRadius: Config.ballRadius)
        node.fillColor = GameScene.ballColor
        node.strokeColor = .clear
        return node
    }()

    // MARK: Run state
    private(set) var levelNumber: Int
    var levelSpec: LevelSpec { LevelLibrary.levels[levelNumber - 1] }
    private(set) var phase: GamePhase = .menu
    private(set) var score = 0
    private(set) var lives = ScoreRules.startingLives
    private var destructibleRemaining = 0
    var speedFactor: CGFloat = 1.0
    private var wideRemaining: TimeInterval = 0        // ↔ power-up seconds left (P1 paddle)
    private var wideRemaining2: TimeInterval = 0       // ↔ on the co-op paddle
    private var slowRemaining: TimeInterval = 0        // ❆ power-up seconds left (both balls)
    private var fireballRemaining: TimeInterval = 0    // jump reward seconds left (P1 ball)
    private var fireballRemaining2: TimeInterval = 0   // jump reward on the co-op ball
    private let initialHighScore: Int

    /// Level speed × paddle-hit ramp × slow-ball power-up.
    var currentBallSpeed: CGFloat {
        CGFloat(levelSpec.ballSpeed) * speedFactor * (slowRemaining > 0 ? Config.slowBallFactor : 1)
    }

    // MARK: Exercise mechanic — person ghost + jump detection
    var ballTrail: SKEmitterNode?
    private let ghost = SKSpriteNode()
    private let halo = SKShapeNode(circleOfRadius: 60)   // scaled to the tracked face size
    private var lastMaskStamp = -1
    private var jumpDetector = JumpDetector(riseThreshold: Config.jumpRiseThreshold,
                                            velocityThreshold: Config.jumpVelocityThreshold,
                                            cooldown: Config.jumpCooldown)
    private var lastJumpFeedAt: TimeInterval = -1
    static let fireballColor = NSColor(calibratedRed: 1.00, green: 0.45, blue: 0.10, alpha: 1)
    static let ballColor = NSColor(calibratedRed: 1.00, green: 0.84, blue: 0.04, alpha: 1)
    static let ghostColor = NSColor(calibratedRed: 0.35, green: 0.85, blue: 1.00, alpha: 1)

    // MARK: Co-op — a second tracked person gets their own paddle and ball
    private(set) var paddle2: SKSpriteNode?
    private(set) var ball2: SKShapeNode?
    var ballTrail2: SKEmitterNode?
    private let halo2 = SKShapeNode(circleOfRadius: 60)
    private var mappingCenter2 = 0.5                   // auto-recentered when P2 joins
    private var jumpDetector2 = JumpDetector(riseThreshold: Config.jumpRiseThreshold,
                                             velocityThreshold: Config.jumpVelocityThreshold,
                                             cooldown: Config.jumpCooldown)
    private var secondarySeenSince: TimeInterval?
    private var secondaryGoneSince: TimeInterval?
    private var ball1WaitUntil: TimeInterval?          // co-op free re-serve deadlines
    private var ball2WaitUntil: TimeInterval?
    private var savedBallVelocity2: CGVector?
    var isCoop: Bool { paddle2 != nil }
    static let paddle2Color = NSColor(calibratedRed: 1.00, green: 0.42, blue: 0.75, alpha: 1)
    static let ball2Color = NSColor(calibratedRed: 1.00, green: 0.55, blue: 0.85, alpha: 1)

    // MARK: Timing
    private var lastUpdate: TimeInterval?
    private var phaseTimer: TimeInterval?
    private var resumeCountdown: TimeInterval?
    private var priorPhase: GamePhase = .serving
    private var savedBallVelocity: CGVector?
    private var pausedAt: TimeInterval?
    private var pendingPauseReason: PauseReason?       // window resigned mid-intro/clear/countdown
    private var serveLeft = false            // alternate launch angle 90° ± 20°

    // MARK: Control
    private var leftHeld = false
    private var rightHeld = false
    private var lastKeyActiveAt: TimeInterval = -1_000
    private var keyboardX: CGFloat = Config.sceneSize.width / 2
    private var mappingCenter = 0.5          // `R` recenters onto the current head x
    private var keyDirection: CGFloat { CGFloat((rightHeld ? 1 : 0) - (leftHeld ? 1 : 0)) }

    init(size: CGSize, startLevel: Int) {
        self.levelNumber = min(max(1, startLevel), LevelLibrary.levels.count)
        self.initialHighScore = ProgressStore.shared.highScore
        super.init(size: size)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Setup

    override func didMove(to view: SKView) {
        backgroundColor = NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.11, alpha: 1)
        physicsWorld.gravity = .zero
        physicsWorld.contactDelegate = self

        buildGhost()
        addChild(gameLayer)
        hud.zPosition = 50
        addChild(hud)
        overlay.zPosition = 100
        addChild(overlay)
        buildOverlay()
        buildStaticBodies()
        buildPaddleAndBall()
        attachBallTrail()
        enterLevelIntro(levelNumber)
        refreshHUD()
    }

    override func willMove(from view: SKView) {
        HeadPose.shared.keyboardOverrideActive = false
    }

    /// Faint additive silhouette of the tracked person(s), mirrored to match
    /// control, plus a glowing halo on the controlling head. Behind gameplay.
    private func buildGhost() {
        ghost.size = Config.sceneSize
        ghost.position = CGPoint(x: Config.sceneSize.width / 2, y: Config.sceneSize.height / 2)
        ghost.xScale = -1                              // mask is unmirrored image space
        ghost.color = GameScene.ghostColor
        ghost.colorBlendFactor = 1
        ghost.alpha = Config.ghostAlpha
        ghost.blendMode = .add                         // black mask background vanishes
        ghost.zPosition = -10
        ghost.isHidden = true
        addChild(ghost)

        halo.strokeColor = GameScene.ghostColor
        halo.fillColor = .clear
        halo.lineWidth = 3
        halo.glowWidth = 10
        halo.alpha = 0.55
        halo.zPosition = -9
        halo.isHidden = true
        addChild(halo)

        halo2.strokeColor = GameScene.paddle2Color
        halo2.fillColor = .clear
        halo2.lineWidth = 3
        halo2.glowWidth = 10
        halo2.alpha = 0.55
        halo2.zPosition = -9
        halo2.isHidden = true
        addChild(halo2)
    }

    private func buildOverlay() {
        overlayBackdrop.position = CGPoint(x: Config.sceneSize.width / 2, y: Config.sceneSize.height / 2)
        overlayTitle.position = CGPoint(x: Config.sceneSize.width / 2, y: 420)
        overlaySubtitle.position = CGPoint(x: Config.sceneSize.width / 2, y: 370)
        overlayFooter.position = CGPoint(x: Config.sceneSize.width / 2, y: 310)
        overlay.addChild(overlayBackdrop)
        overlay.addChild(overlayTitle)
        overlay.addChild(overlaySubtitle)
        overlay.addChild(overlayFooter)
        overlay.isHidden = true
    }

    private func buildStaticBodies() {
        // Playfield ceiling sits at the bottom of the HUD strip (728) so the
        // ball never flies behind the score labels.
        let top = Config.playfieldTop
        addEdge(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 0, y: top), category: PhysicsCategory.wall)
        addEdge(from: CGPoint(x: 0, y: top), to: CGPoint(x: Config.sceneSize.width, y: top),
                category: PhysicsCategory.wall)
        addEdge(from: CGPoint(x: Config.sceneSize.width, y: 0),
                to: CGPoint(x: Config.sceneSize.width, y: top), category: PhysicsCategory.wall)
        // Bottom sensor: the ball CONTACTS it (life loss) but does not collide.
        addEdge(from: CGPoint(x: 0, y: Config.bottomSensorY),
                to: CGPoint(x: Config.sceneSize.width, y: Config.bottomSensorY),
                category: PhysicsCategory.bottom)
    }

    private func addEdge(from: CGPoint, to: CGPoint, category: UInt32) {
        let node = SKNode()
        let body = SKPhysicsBody(edgeFrom: from, to: to)
        body.friction = 0
        body.restitution = 1
        body.categoryBitMask = category
        node.physicsBody = body
        gameLayer.addChild(node)
    }

    private func buildPaddleAndBall() {
        paddle.position = CGPoint(x: Config.sceneSize.width / 2, y: Config.paddleY)
        let paddleBody = SKPhysicsBody(rectangleOf: paddle.size)
        paddleBody.isDynamic = false                       // kinematic
        paddleBody.friction = 0
        paddleBody.restitution = 1
        paddleBody.categoryBitMask = PhysicsCategory.paddle
        paddle.physicsBody = paddleBody
        gameLayer.addChild(paddle)

        let body = SKPhysicsBody(circleOfRadius: Config.ballRadius)
        body.friction = 0
        body.restitution = 1.0
        body.linearDamping = 0
        body.angularDamping = 0
        body.allowsRotation = false
        body.usesPreciseCollisionDetection = true          // D8: anti-tunneling
        body.categoryBitMask = PhysicsCategory.ball
        body.contactTestBitMask = PhysicsCategory.paddle | PhysicsCategory.brick | PhysicsCategory.bottom
        body.collisionBitMask = PhysicsCategory.paddle | PhysicsCategory.brick | PhysicsCategory.wall
        ball.physicsBody = body
        gameLayer.addChild(ball)
        glueBall()
    }

    private func buildField() {
        gameLayer.enumerateChildNodes(withName: "brick") { node, _ in node.removeFromParent() }
        let spec = levelSpec
        destructibleRemaining = spec.destructibleCount
        for (i, row) in spec.rows.enumerated() {
            for (j, cell) in row.enumerated() {
                guard let brick = BrickNode(cell: cell, row: i) else { continue }   // "." → nil
                brick.position = CGPoint(
                    x: Config.fieldLeftMargin + Config.brickSize.width / 2
                        + CGFloat(j) * (Config.brickSize.width + Config.brickGap),
                    y: Config.topRowCenterY - CGFloat(i) * Config.rowPitch)
                gameLayer.addChild(brick)
            }
        }
    }

    // MARK: - Phase transitions

    private func enterLevelIntro(_ n: Int) {
        levelNumber = n
        buildField()
        clearActivePowerUps()
        resetPaddleAndBall()
        phase = .levelIntro(level: n)
        phaseTimer = Config.introDelay
        showOverlay(title: "Level \(n)", subtitle: levelSpec.name)
        refreshHUD()
    }

    private func enterServing() {
        phase = .serving
        speedFactor = 1.0
        ball.physicsBody?.velocity = .zero
        ball2?.physicsBody?.velocity = .zero
        ball1WaitUntil = nil
        ball2WaitUntil = nil
        glueBall()
        if let b2 = ball2, let p2 = paddle2 { glue(b2, to: p2) }
        phaseTimer = Config.serveDelay
        hideOverlay()
    }

    private func launchBall() {
        guard case .serving = phase else { return }
        phase = .playing
        phaseTimer = nil
        ball1WaitUntil = nil
        ball2WaitUntil = nil
        launchSingle(ball, from: paddle)
        if let b2 = ball2, let p2 = paddle2 { launchSingle(b2, from: p2) }
    }

    private func launchSingle(_ ballNode: SKShapeNode, from paddleNode: SKSpriteNode) {
        serveLeft.toggle()
        let degrees: CGFloat = serveLeft ? 110 : 70        // 90° ± 20°, alternating
        let radians = degrees * .pi / 180
        let speed = currentBallSpeed
        ballNode.position = CGPoint(x: paddleNode.position.x, y: paddleNode.position.y + 20)
        ballNode.physicsBody?.velocity = CGVector(dx: cos(radians) * speed, dy: sin(radians) * speed)
    }

    func requestPause(_ reason: PauseReason) {
        guard phase.movesPaddle else {                     // reasons never stack
            // Intro/clear timers and the resume countdown keep running in a
            // background window — hold the request and apply it in update()
            // the moment the paddle goes live, so the game never plays itself.
            if reason == .windowResigned { pendingPauseReason = reason }
            return
        }
        pendingPauseReason = nil
        priorPhase = phase
        pausedAt = lastUpdate
        savedBallVelocity = ball.physicsBody?.velocity     // belt-and-braces restore
        savedBallVelocity2 = ball2?.physicsBody?.velocity
        ball.physicsBody?.velocity = .zero
        ball2?.physicsBody?.velocity = .zero
        gameLayer.isPaused = true
        physicsWorld.speed = 0
        resumeCountdown = nil
        leftHeld = false                                   // the matching keyUp may never
        rightHeld = false                                  // arrive once the window resigns
        lastKeyActiveAt = -1_000
        phase = .paused(reason)
        showPauseOverlay(reason)
    }

    private func beginResumeCountdown() {
        guard case .paused = phase, resumeCountdown == nil else { return }
        resumeCountdown = Config.resumeCountdown
        showOverlay(title: "3", subtitle: "")
    }

    private func finishResume() {
        gameLayer.isPaused = false
        physicsWorld.speed = 1
        // The scene clock ran through the pause: push the co-op re-serve
        // deadlines forward so a drained ball still gets its full serve delay.
        if let pausedAt, let now = lastUpdate {
            ball1WaitUntil? += now - pausedAt
            ball2WaitUntil? += now - pausedAt
        }
        pausedAt = nil
        if case .playing = priorPhase {
            if let v = savedBallVelocity, ball1WaitUntil == nil {
                ball.physicsBody?.velocity = v
            }
            if let v2 = savedBallVelocity2, ball2WaitUntil == nil {
                ball2?.physicsBody?.velocity = v2
            }
        }
        savedBallVelocity = nil
        savedBallVelocity2 = nil
        phase = priorPhase
        hideOverlay()
    }

    private func handleLevelCleared() {
        addScore(ScoreRules.levelClearBonus)
        ProgressStore.shared.highestUnlockedLevel = levelNumber + 1   // persisted immediately
        ball.physicsBody?.velocity = .zero
        ball2?.physicsBody?.velocity = .zero
        if levelNumber >= LevelLibrary.levels.count {
            enterGameOver(won: true)
        } else {
            phase = .levelClear
            phaseTimer = Config.clearDelay
            showOverlay(title: "Level Clear!", subtitle: "+\(ScoreRules.levelClearBonus) bonus",
                        footer: "Space / Return to continue")
        }
    }

    private func advanceAfterClear() {
        phaseTimer = nil
        hideOverlay()
        enterLevelIntro(levelNumber + 1)
    }

    private func enterGameOver(won: Bool) {
        let newHigh = score > initialHighScore
        ProgressStore.shared.highScore = score             // monotonic; usually already written live
        phase = .gameOver(won: won, newHighScore: newHigh)
        phaseTimer = nil
        ball.physicsBody?.velocity = .zero
        ball2?.physicsBody?.velocity = .zero
        showOverlay(title: won ? "You Win!" : "Game Over",
                    subtitle: "Score \(score)" + (newHigh ? "  —  New High Score!" : ""),
                    footer: "Return — back to menu")
    }

    // MARK: - Update loop (§5.9)

    override func update(_ currentTime: TimeInterval) {
        let dt = min(max(currentTime - (lastUpdate ?? currentTime), 0), 1.0 / 30.0)   // clamp hitches
        lastUpdate = currentTime

        // A window-resigned pause deferred during intro/clear/countdown lands
        // as soon as the paddle goes live.
        if let pending = pendingPauseReason, phase.movesPaddle {
            pendingPauseReason = nil
            requestPause(pending)
        }

        // Auto-pause / auto-resume on face presence (camera mode only).
        if case .playing = phase {
            if HeadPose.shared.isFaceLost(now: currentTime, grace: Config.faceLostGrace) {
                requestPause(.faceLost)
            }
        } else if case .paused(.faceLost) = phase {
            // isFaceLost (freshness), not latest.faceCount: a dead capture
            // stream freezes `latest` with a face still in it, which would
            // otherwise re-trigger an endless pause/resume loop.
            if !HeadPose.shared.isFaceLost(now: currentTime, grace: Config.faceLostGrace) {
                beginResumeCountdown()
            }
        }
        tickTimers(dt)
        tickPowerUps(dt)
        updateGhostAndJump()

        // Paddle target: keyboard override wins while held (+0.6 s), else head.
        let kbActive = keyboardActive(now: currentTime)
        HeadPose.shared.keyboardOverrideActive = kbActive && HeadPose.shared.isCameraActive
        var targetX = paddle.position.x
        if kbActive {
            keyboardX = clampPaddleX(keyboardX + keyDirection * Config.keyboardSpeed * CGFloat(dt))
            targetX = keyboardX
        } else if HeadPose.shared.isCameraActive,
                  let obs = HeadPose.shared.latest, obs.hasPrimary {
            // hasPrimary (not faceCount) — during the D2 loss grace the engine
            // emits mirroredX = 0.5 with no primary; control must hold, not
            // ease toward center.
            let u = headU(obs.mirroredX, center: mappingCenter)
            targetX = Config.arenaMinX + paddle.size.width / 2
                + CGFloat(u) * (Config.arenaWidth - paddle.size.width)
            keyboardX = targetX                            // keep fallback continuous with head position
        }

        // Smoothing stage 2 (D4): frame-rate-independent exponential approach.
        if phase.movesPaddle {
            let k = 1 - exp(-dt / Config.paddleTau)
            paddle.position.x += (clampPaddleX(targetX) - paddle.position.x) * CGFloat(k)
            if case .serving = phase { glueBall() }
        }

        updateCoop(now: currentTime, dt: dt)

        // Ball guards (D8): renormalize energy, kill near-horizontal shuttling.
        if case .playing = phase {
            renormalize(ball, waiting: ball1WaitUntil != nil)
            if let b2 = ball2 { renormalize(b2, waiting: ball2WaitUntil != nil) }
        }
    }

    private func renormalize(_ ballNode: SKShapeNode, waiting: Bool) {
        guard !waiting, let body = ballNode.physicsBody else { return }
        let v = body.velocity
        let speed = hypot(v.dx, v.dy)
        let want = currentBallSpeed
        if speed > 1 {
            var nv = CGVector(dx: v.dx / speed * want, dy: v.dy / speed * want)
            let minVy = Config.minVerticalVelocityFraction * want
            if abs(nv.dy) < minVy {
                nv.dy = nv.dy < 0 ? -minVy : minVy
                let s = hypot(nv.dx, nv.dy)
                nv = CGVector(dx: nv.dx / s * want, dy: nv.dy / s * want)
            }
            body.velocity = nv
        }
    }

    // MARK: - Co-op lifecycle

    private func updateCoop(now: TimeInterval, dt: TimeInterval) {
        let pose = HeadPose.shared
        let obs = pose.latest
        let secondaryPresent = pose.isCameraActive && (obs?.hasSecondary ?? false)
        // Membership changes only while the paddle is live — never mid-pause,
        // where activate/deactivateCoop's launch bookkeeping cannot run and
        // would strand a ball with no velocity and no re-serve deadline.
        if phase.movesPaddle {
            if secondaryPresent {
                secondaryGoneSince = nil
                if paddle2 == nil {
                    if let since = secondarySeenSince {
                        if now - since >= Config.coopJoinAfter { activateCoop(obs!) }
                    } else {
                        secondarySeenSince = now
                    }
                }
            } else {
                secondarySeenSince = nil
                if paddle2 != nil {
                    if let since = secondaryGoneSince {
                        if now - since >= Config.coopLeaveAfter { deactivateCoop() }
                    } else {
                        secondaryGoneSince = now
                    }
                }
            }
        }
        guard let p2 = paddle2 else { return }

        // P2 paddle follows the second head (holds position during dropouts).
        if phase.movesPaddle, let o = obs, o.hasSecondary, let sx = o.secondaryX {
            let u = headU(sx, center: mappingCenter2)
            let target = Config.arenaMinX + p2.size.width / 2
                + CGFloat(u) * (Config.arenaWidth - p2.size.width)
            let k = 1 - exp(-dt / Config.paddleTau)
            p2.position.x += (clampX(target, halfWidth: p2.size.width / 2) - p2.position.x) * CGFloat(k)
        }
        switch phase {
        case .serving, .levelIntro:
            if let b2 = ball2 { glue(b2, to: p2) }
        default:
            break
        }

        // Free co-op re-serves: a drained ball glues to its paddle, then relaunches.
        if case .playing = phase {
            if let deadline = ball1WaitUntil {
                if now >= deadline {
                    ball1WaitUntil = nil
                    launchSingle(ball, from: paddle)
                } else {
                    glue(ball, to: paddle)
                }
            }
            if let deadline = ball2WaitUntil, let b2 = ball2 {
                if now >= deadline {
                    ball2WaitUntil = nil
                    launchSingle(b2, from: p2)
                } else {
                    glue(b2, to: p2)
                }
            }
        }
    }

    private func activateCoop(_ obs: HeadObservation) {
        secondarySeenSince = nil
        mappingCenter2 = obs.secondaryX ?? 0.5             // P2 starts centered where they stand
        let p2 = SKSpriteNode(color: GameScene.paddle2Color, size: Config.paddleSize)
        p2.position = CGPoint(x: clampX(obs.secondaryBoxMirrored.midX * Config.arenaWidth,
                                        halfWidth: Config.paddleSize.width / 2),
                              y: Config.paddleY)
        let body = SKPhysicsBody(rectangleOf: p2.size)
        body.isDynamic = false
        body.friction = 0
        body.restitution = 1
        body.categoryBitMask = PhysicsCategory.paddle
        p2.physicsBody = body
        gameLayer.addChild(p2)
        paddle2 = p2

        let b2 = SKShapeNode(circleOfRadius: Config.ballRadius)
        b2.fillColor = GameScene.ball2Color
        b2.strokeColor = .clear
        let ballBody = SKPhysicsBody(circleOfRadius: Config.ballRadius)
        ballBody.friction = 0
        ballBody.restitution = 1.0
        ballBody.linearDamping = 0
        ballBody.angularDamping = 0
        ballBody.allowsRotation = false
        ballBody.usesPreciseCollisionDetection = true
        ballBody.categoryBitMask = PhysicsCategory.ball
        ballBody.contactTestBitMask = PhysicsCategory.paddle | PhysicsCategory.brick
            | PhysicsCategory.bottom
        ballBody.collisionBitMask = PhysicsCategory.paddle | PhysicsCategory.brick
            | PhysicsCategory.wall
        b2.physicsBody = ballBody
        gameLayer.addChild(b2)
        ball2 = b2
        ballTrail2 = attachTrail(to: b2, color: GameScene.ball2Color)
        glue(b2, to: p2)
        if case .playing = phase {
            ball2WaitUntil = (lastUpdate ?? 0) + Config.serveDelay
        }
        toast("PLAYER 2!", at: CGPoint(x: p2.position.x, y: Config.paddleY + 46),
              color: GameScene.paddle2Color)
    }

    /// Debug-harness hook (--debug-remote "coop"): force co-op with a
    /// synthetic second player so the mode can be exercised without a camera.
    func debugActivateCoop() {
        guard paddle2 == nil else { return }
        let fake = HeadObservation(
            mirroredX: 0.35, faceCount: 2,
            primaryBoxMirrored: CGRect(x: 0.30, y: 0.40, width: 0.10, height: 0.15),
            allBoxesMirrored: [],
            secondaryX: 0.70,
            secondaryBoxMirrored: CGRect(x: 0.65, y: 0.40, width: 0.10, height: 0.15),
            timestamp: 0)
        activateCoop(fake)
    }

    private func deactivateCoop() {
        secondaryGoneSince = nil
        if ball1WaitUntil != nil {                         // never leave P1's ball stranded
            ball1WaitUntil = nil
            if case .playing = phase { launchSingle(ball, from: paddle) }
        }
        ball2WaitUntil = nil
        wideRemaining2 = 0
        fireballRemaining2 = 0
        ball2?.removeFromParent()
        ball2 = nil
        ballTrail2 = nil
        paddle2?.removeFromParent()
        paddle2 = nil
        halo2.isHidden = true
        jumpDetector2.reset()
    }

    private func tickTimers(_ dt: TimeInterval) {
        if case .paused = phase {
            // Phase timers freeze while paused; only the resume countdown runs.
            if var c = resumeCountdown {
                c -= dt
                if c <= 0 {
                    resumeCountdown = nil
                    finishResume()
                } else {
                    resumeCountdown = c
                    let step = Config.resumeCountdown / 3
                    overlayTitle.text = "\(max(1, Int(ceil(c / step))))"
                }
            }
            return
        }
        if var t = phaseTimer {
            t -= dt
            if t <= 0 {
                phaseTimer = nil
                phaseTimerFired()
            } else {
                phaseTimer = t
            }
        }
    }

    private func phaseTimerFired() {
        switch phase {
        case .levelIntro:
            enterServing()
        case .serving:
            launchBall()                                   // auto-launch after 1.5 s
        case .levelClear:
            advanceAfterClear()
        default:
            break
        }
    }

    // MARK: - Contact-side effects (called from GameScene+Contacts)

    func handlePaddleBounce(ball ballNode: SKShapeNode, off paddleNode: SKSpriteNode) {
        guard case .playing = phase, let body = ballNode.physicsBody else { return }
        // Bounce angle from hit offset — the player's aim mechanic.
        let halfWidth = paddleNode.size.width / 2
        let offset = min(max((ballNode.position.x - paddleNode.position.x) / halfWidth, -1), 1)
        speedFactor = min(speedFactor * (1 + Config.speedUpPerPaddleHit), Config.speedFactorCap)
        let want = currentBallSpeed
        let angle = .pi / 2 - offset * (.pi / 3)           // 90° − offset·60°, dy forced upward
        body.velocity = CGVector(dx: cos(angle) * want, dy: abs(sin(angle)) * want)
    }

    func handleBrickHit(_ brick: BrickNode, by ballNode: SKShapeNode) {
        guard case .playing = phase, brick.parent != nil else { return }
        if brick.isIndestructible { return }               // just bounces
        if fireballActive(for: ballNode) || brick.applyHit() {   // fireball one-shots any brick
            // Destroy, then cascade through explosive bricks caught in range.
            var queue: [BrickNode] = [brick]
            while let b = queue.popLast() {
                guard b.parent != nil else { continue }    // already consumed this cascade
                destroyBrick(b)
                if b.kind == .explosive {
                    shake()
                    queue.append(contentsOf: neighbors(of: b))
                }
            }
            if destructibleRemaining <= 0 { handleLevelCleared() }
        } else {
            addScore(ScoreRules.chipPoints)
        }
    }

    private func destroyBrick(_ brick: BrickNode) {
        burst(at: brick.position, color: brick.color)
        if brick.kind == .powerUp { spawnPowerUp(at: brick.position) }
        brick.removeFromParent()
        destructibleRemaining -= 1
        addScore(ScoreRules.destructionPoints(initialHP: brick.initialHP))
    }

    /// Destructible bricks in the 3×3 neighborhood of an exploding brick.
    private func neighbors(of brick: BrickNode) -> [BrickNode] {
        var found: [BrickNode] = []
        gameLayer.enumerateChildNodes(withName: "brick") { node, _ in
            guard let other = node as? BrickNode, other !== brick, !other.isIndestructible,
                  abs(other.position.x - brick.position.x) <= Config.explosionRadiusX,
                  abs(other.position.y - brick.position.y) <= Config.explosionRadiusY else { return }
            found.append(other)
        }
        return found
    }

    private func spawnPowerUp(at position: CGPoint) {
        let node = PowerUpNode(power: PowerUp.pick(roll: Double.random(in: 0..<1)))
        node.position = position
        gameLayer.addChild(node)
        node.physicsBody?.velocity = CGVector(dx: 0, dy: -Config.powerUpFallSpeed)
    }

    func handlePowerUpCaught(_ node: PowerUpNode, by paddleNode: SKSpriteNode) {
        guard phase.movesPaddle, node.parent != nil else { return }
        let symbol = PowerUpNode.symbol(for: node.power)
        let color = PowerUpNode.fill(for: node.power)
        let at = CGPoint(x: paddleNode.position.x, y: paddleNode.position.y + 36)
        node.removeFromParent()
        switch node.power {
        case .widePaddle:
            if paddleNode === paddle2 { wideRemaining2 = Config.widePaddleDuration }
            else { wideRemaining = Config.widePaddleDuration }
            setPaddleWidth(paddleNode, Config.widePaddleWidth)
            toast("\(symbol) WIDE", at: at, color: color)
        case .slowBall:
            slowRemaining = Config.slowBallDuration
            toast("\(symbol) SLOW", at: at, color: color)
        case .extraLife:
            lives = min(lives + 1, ScoreRules.maxLives)
            refreshHUD()
            toast("\(symbol) +1 LIFE", at: at, color: color)
        case .bonusPoints:
            addScore(ScoreRules.powerUpBonusPoints)
            toast("\(symbol) +\(ScoreRules.powerUpBonusPoints)", at: at, color: color)
        }
    }

    private func tickPowerUps(_ dt: TimeInterval) {
        guard phase.movesPaddle else { return }
        if wideRemaining > 0 {
            wideRemaining -= dt
            if wideRemaining <= 0 { setPaddleWidth(paddle, Config.paddleSize.width) }
        }
        if wideRemaining2 > 0, let p2 = paddle2 {
            wideRemaining2 -= dt
            if wideRemaining2 <= 0 { setPaddleWidth(p2, Config.paddleSize.width) }
        }
        if slowRemaining > 0 { slowRemaining -= dt }
        if fireballRemaining > 0 {
            fireballRemaining -= dt
            if fireballRemaining <= 0 { endFireball(on: ball) }
        }
        if fireballRemaining2 > 0, let b2 = ball2 {
            fireballRemaining2 -= dt
            if fireballRemaining2 <= 0 { endFireball(on: b2) }
        }
        gameLayer.enumerateChildNodes(withName: "powerup") { node, _ in
            if node.position.y < -20 { node.removeFromParent() }
        }
    }

    private func setPaddleWidth(_ paddleNode: SKSpriteNode, _ width: CGFloat) {
        paddleNode.size.width = width
        // SKPhysicsBody shapes don't track size changes — rebuild it.
        let body = SKPhysicsBody(rectangleOf: paddleNode.size)
        body.isDynamic = false
        body.friction = 0
        body.restitution = 1
        body.categoryBitMask = PhysicsCategory.paddle
        paddleNode.physicsBody = body
        let base = paddleNode === paddle2 ? GameScene.paddle2Color : GameScene.paddleColor
        paddleNode.color = width > Config.paddleSize.width ? GameScene.widePaddleColor : base
        paddleNode.position.x = clampX(paddleNode.position.x, halfWidth: width / 2)
    }

    private func clearActivePowerUps() {
        wideRemaining = 0
        wideRemaining2 = 0
        slowRemaining = 0
        endFireball(on: ball)
        if let b2 = ball2 { endFireball(on: b2) }
        setPaddleWidth(paddle, Config.paddleSize.width)
        if let p2 = paddle2 { setPaddleWidth(p2, Config.paddleSize.width) }
        gameLayer.enumerateChildNodes(withName: "powerup") { node, _ in node.removeFromParent() }
    }

    // MARK: - Person ghost & jump-to-fireball

    private func updateGhostAndJump() {
        let pose = HeadPose.shared
        let cameraOn = pose.isCameraActive
        ghost.isHidden = !cameraOn || pose.personMask == nil
        if cameraOn, pose.personMaskStamp != lastMaskStamp, let mask = pose.personMask {
            lastMaskStamp = pose.personMaskStamp
            ghost.texture = SKTexture(cgImage: mask)
        }
        guard cameraOn, let obs = pose.latest, obs.hasPrimary else {
            halo.isHidden = true
            halo2.isHidden = true
            jumpDetector.reset()
            jumpDetector2.reset()
            return
        }
        let box = obs.primaryBoxMirrored
        halo.isHidden = false
        halo.position = CGPoint(x: box.midX * Config.sceneSize.width,
                                y: box.midY * Config.sceneSize.height)
        halo.setScale(max(0.4, box.height * Config.sceneSize.height * 0.55 / 60))
        let isNewSample = obs.timestamp != lastJumpFeedAt
        if isNewSample {
            lastJumpFeedAt = obs.timestamp
            if jumpDetector.feed(y: box.midY, at: obs.timestamp) { handleJump(player: 1) }
        }
        if obs.hasSecondary {
            let box2 = obs.secondaryBoxMirrored
            halo2.isHidden = false
            halo2.position = CGPoint(x: box2.midX * Config.sceneSize.width,
                                     y: box2.midY * Config.sceneSize.height)
            halo2.setScale(max(0.4, box2.height * Config.sceneSize.height * 0.55 / 60))
            if isNewSample, jumpDetector2.feed(y: box2.midY, at: obs.timestamp) {
                handleJump(player: 2)
            }
        } else {
            halo2.isHidden = true
            jumpDetector2.reset()
        }
    }

    /// A jump timed to an incoming ball ignites that player's fireball; any
    /// other jump still gets acknowledged so the exercise loop feels responsive.
    private func handleJump(player: Int = 1) {
        guard case .playing = phase else { return }
        let jumperBall = (player == 2 ? ball2 : nil) ?? ball
        let jumperHalo = player == 2 ? halo2 : halo
        if fireballEligible(jumperBall) {
            activateFireball(on: jumperBall)
        } else {
            toast("JUMP!", at: CGPoint(x: jumperHalo.position.x,
                                       y: min(jumperHalo.position.y + 60, Config.playfieldTop - 30)),
                  color: player == 2 ? GameScene.paddle2Color : GameScene.ghostColor)
        }
    }

    private func fireballActive(for ballNode: SKShapeNode) -> Bool {
        ballNode === ball2 ? fireballRemaining2 > 0 : fireballRemaining > 0
    }

    private func trail(for ballNode: SKShapeNode) -> SKEmitterNode? {
        ballNode === ball2 ? ballTrail2 : ballTrail
    }

    private func baseColor(for ballNode: SKShapeNode) -> NSColor {
        ballNode === ball2 ? GameScene.ball2Color : GameScene.ballColor
    }

    private func fireballEligible(_ ballNode: SKShapeNode) -> Bool {
        guard !fireballActive(for: ballNode), let body = ballNode.physicsBody,
              body.velocity.dy < -1 else {
            return false
        }
        let eta = (ballNode.position.y - (Config.paddleY + 20)) / -body.velocity.dy
        return eta > 0 && eta < Config.jumpBoostWindow
    }

    private func activateFireball(on ballNode: SKShapeNode) {
        if ballNode === ball2 { fireballRemaining2 = Config.fireballDuration }
        else { fireballRemaining = Config.fireballDuration }
        ballNode.fillColor = GameScene.fireballColor
        trail(for: ballNode)?.particleColor = GameScene.fireballColor
        trail(for: ballNode)?.particleBirthRate = 90
        toast("⚡ FIREBALL!", at: CGPoint(x: ballNode.position.x,
                                         y: max(ballNode.position.y, Config.paddleY + 60)),
              color: GameScene.fireballColor)
        shake()
    }

    private func endFireball(on ballNode: SKShapeNode) {
        if ballNode === ball2 { fireballRemaining2 = 0 } else { fireballRemaining = 0 }
        ballNode.fillColor = baseColor(for: ballNode)
        trail(for: ballNode)?.particleColor = baseColor(for: ballNode)
        trail(for: ballNode)?.particleBirthRate = 45
    }

    func handleBallLost(_ ballNode: SKShapeNode) {
        guard case .playing = phase else { return }
        // Co-op mercy: a drained ball re-serves free while the partner's ball
        // is still in flight; a life goes only when both are down.
        if isCoop {
            let isB2 = ballNode === ball2
            let otherInFlight = isB2 ? ball1WaitUntil == nil : ball2WaitUntil == nil
            if otherInFlight {
                if fireballActive(for: ballNode) { endFireball(on: ballNode) }
                ballNode.physicsBody?.velocity = .zero
                let deadline = (lastUpdate ?? 0) + Config.serveDelay
                if isB2 { ball2WaitUntil = deadline } else { ball1WaitUntil = deadline }
                let owner = isB2 ? (paddle2 ?? paddle) : paddle
                toast("SAVED!", at: CGPoint(x: owner.position.x, y: Config.paddleY + 46),
                      color: isB2 ? GameScene.paddle2Color : GameScene.paddleColor)
                return
            }
        }
        if lives > 1 {
            lives -= 1
            clearActivePowerUps()
            refreshHUD()
            enterServing()
        } else {
            lives = 0
            refreshHUD()
            enterGameOver(won: false)
        }
    }

    // MARK: - Input

    /// AppDelegate: the window regained key status — drop any deferred pause.
    func windowRegainedKey() {
        pendingPauseReason = nil
    }

    override func keyDown(with event: NSEvent) {
        pendingPauseReason = nil                           // the player is back
        switch event.keyCode {
        case 123:                                          // ←
            leftHeld = true
            lastKeyActiveAt = CACurrentMediaTime()
            if case .paused(.faceLost) = phase { beginResumeCountdown() }
        case 124:                                          // →
            rightHeld = true
            lastKeyActiveAt = CACurrentMediaTime()
            if case .paused(.faceLost) = phase { beginResumeCountdown() }
        case 49:                                           // Space
            if case .serving = phase { launchBall() }
            else if case .levelClear = phase { advanceAfterClear() }
        case 36, 76:                                       // Return / keypad Enter
            switch phase {
            case .paused(.user), .paused(.windowResigned): beginResumeCountdown()
            case .levelClear: advanceAfterClear()
            case .gameOver: onExitToMenu?()
            default: break
            }
        case 35:                                           // P
            switch phase {
            case .serving, .playing: requestPause(.user)
            case .paused(.user), .paused(.windowResigned): beginResumeCountdown()
            default: break
            }
        case 15:                                           // R — recenter head mapping
            if let obs = HeadPose.shared.latest, obs.hasPrimary { mappingCenter = obs.mirroredX }
        case 38:                                           // J — jump (accessibility/testing parity)
            handleJump()
        case 3:                                            // F — toggle fullscreen
            view?.window?.toggleFullScreen(nil)
        case 8:                                            // C — toggle camera control
            HeadPose.shared.cameraControlEnabled.toggle()
            if case .paused(.faceLost) = phase, !HeadPose.shared.isCameraActive {
                beginResumeCountdown()
            }
        case 53:                                           // Esc — abandon run
            onExitToMenu?()
        default:
            break
        }
    }

    override func keyUp(with event: NSEvent) {
        switch event.keyCode {
        case 123: leftHeld = false; lastKeyActiveAt = CACurrentMediaTime()
        case 124: rightHeld = false; lastKeyActiveAt = CACurrentMediaTime()
        default: break
        }
    }

    private func keyboardActive(now: TimeInterval) -> Bool {
        if keyDirection != 0 {
            lastKeyActiveAt = now
            return true
        }
        return now - lastKeyActiveAt < Config.keyboardOverrideHold
    }

    // MARK: - Helpers

    private func glueBall() {
        glue(ball, to: paddle)
    }

    private func glue(_ ballNode: SKShapeNode, to paddleNode: SKSpriteNode) {
        ballNode.position = CGPoint(x: paddleNode.position.x, y: paddleNode.position.y + 20)
    }

    private func resetPaddleAndBall() {
        paddle.position = CGPoint(x: Config.sceneSize.width / 2, y: Config.paddleY)
        keyboardX = paddle.position.x
        ball.physicsBody?.velocity = .zero
        glueBall()
    }

    private func clampPaddleX(_ x: CGFloat) -> CGFloat {
        clampX(x, halfWidth: paddle.size.width / 2)
    }

    /// Head-x → normalized paddle position: room-calibrated bounds when the
    /// player has calibrated (K on the menu), else the default center+gain
    /// mapping (R recenters). Both co-op players share the room bounds.
    private func headU(_ mirroredX: Double, center: Double) -> Double {
        if let b = CalibrationStore.shared.bounds {
            return HeadMapping.boundedPosition(mirroredX: mirroredX, left: b.left, right: b.right)
        }
        return HeadMapping.normalizedPosition(mirroredX: mirroredX, center: center,
                                              gain: Config.headGain)
    }

    private func clampX(_ x: CGFloat, halfWidth: CGFloat) -> CGFloat {
        min(max(x, Config.arenaMinX + halfWidth), Config.arenaMinX + Config.arenaWidth - halfWidth)
    }

    private func addScore(_ points: Int) {
        let old = score
        score += points
        let gained = ScoreRules.extraLives(oldScore: old, newScore: score)
        if gained > 0 { lives = min(lives + gained, ScoreRules.maxLives) }
        if score > ProgressStore.shared.highScore {
            ProgressStore.shared.highScore = score         // write-on-improve (D9)
        }
        refreshHUD()
    }

    private func refreshHUD() {
        hud.setScore(score, isNewHigh: score > initialHighScore && score > 0)
        hud.setLevel(levelSpec)
        hud.setLives(lives)
    }

    private func showPauseOverlay(_ reason: PauseReason) {
        switch reason {
        case .user:
            showOverlay(title: "Paused", subtitle: "P or Return to resume")
        case .faceLost:
            showOverlay(title: "Face Lost", subtitle: "Step back into frame to resume",
                        footer: "or press an arrow key for keyboard control")
        case .windowResigned:
            showOverlay(title: "Paused", subtitle: "Window inactive — P or Return to resume")
        }
    }

    private func showOverlay(title: String, subtitle: String, footer: String = "") {
        overlayTitle.text = title
        overlaySubtitle.text = subtitle
        overlayFooter.text = footer
        overlaySubtitle.isHidden = subtitle.isEmpty
        overlayFooter.isHidden = footer.isEmpty
        overlay.isHidden = false
    }

    private func hideOverlay() {
        overlay.isHidden = true
    }

    private static func overlayLabel(fontSize: CGFloat, bold: Bool) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: bold ? Config.fontBold : Config.font)
        label.fontSize = fontSize
        label.fontColor = .white
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode = .center
        return label
    }
}
