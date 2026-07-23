import SpriteKit
import HeadBreakoutCore

/// Room calibration: the player walks to the left and right limits of their
/// play space and dwells at each; those head positions become the bounds of
/// paddle control (HeadMapping.boundedPosition). The person ghost renders
/// full-screen so players see exactly what the camera sees.
final class CalibrationScene: SKScene {
    var onDone: (() -> Void)?

    private enum Step { case left, right, done }
    private var step: Step = .left
    private var capture = DwellCapture()
    private var leftBound: Double?
    private var doneAt: TimeInterval?                  // scene clock; stamped lazily in update()
    private var lastFeedAt: TimeInterval = -1
    private var hintLockedUntil: TimeInterval = 0      // transient messages outlive one frame

    private let ghost = SKSpriteNode()
    private var lastMaskStamp = -1
    private let instruction = SKLabelNode(fontNamed: Config.fontBold)
    private let hint = SKLabelNode(fontNamed: Config.font)
    private let footer = SKLabelNode(fontNamed: Config.font)
    private let track = SKShapeNode(rectOf: CGSize(width: 720, height: 6), cornerRadius: 3)
    private let marker = SKShapeNode(circleOfRadius: 14)
    private let leftFlag = SKShapeNode(rectOf: CGSize(width: 6, height: 40), cornerRadius: 3)
    private let rightFlag = SKShapeNode(rectOf: CGSize(width: 6, height: 40), cornerRadius: 3)

    private let trackY: CGFloat = 300
    private let trackHalf: CGFloat = 360

    override func didMove(to view: SKView) {
        backgroundColor = NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.11, alpha: 1)

        ghost.size = Config.sceneSize
        ghost.position = CGPoint(x: 512, y: 384)
        ghost.xScale = -1
        ghost.color = GameScene.ghostColor
        ghost.colorBlendFactor = 1
        ghost.alpha = Config.ghostAlpha * 1.6              // brighter here: seeing yourself IS the UI
        ghost.blendMode = .add
        ghost.zPosition = -10
        ghost.isHidden = true
        addChild(ghost)

        addLabel("CALIBRATION", font: Config.fontBold, size: 48, at: CGPoint(x: 512, y: 620))
        instruction.fontSize = 30
        instruction.horizontalAlignmentMode = .center
        instruction.position = CGPoint(x: 512, y: 480)
        addChild(instruction)
        hint.fontSize = 20
        hint.fontColor = NSColor(white: 1, alpha: 0.7)
        hint.horizontalAlignmentMode = .center
        hint.position = CGPoint(x: 512, y: 430)
        addChild(hint)
        footer.fontSize = 16
        footer.fontColor = NSColor(white: 1, alpha: 0.55)
        footer.horizontalAlignmentMode = .center
        footer.position = CGPoint(x: 512, y: 120)
        footer.text = "Esc Cancel · D Restore default control"
        addChild(footer)

        track.fillColor = NSColor(white: 1, alpha: 0.25)
        track.strokeColor = .clear
        track.position = CGPoint(x: 512, y: trackY)
        addChild(track)
        marker.fillColor = GameScene.ghostColor
        marker.strokeColor = .clear
        marker.position = CGPoint(x: 512, y: trackY)
        marker.isHidden = true
        addChild(marker)
        for flag in [leftFlag, rightFlag] {
            flag.fillColor = GameScene.paddle2Color
            flag.strokeColor = .clear
            flag.position = CGPoint(x: 512, y: trackY)
            flag.isHidden = true
            addChild(flag)
        }

        setStep(.left)
    }

    private func setStep(_ next: Step) {
        step = next
        capture = DwellCapture()
        switch next {
        case .left:
            instruction.text = "Walk to the LEFT edge of your play space"
        case .right:
            instruction.text = "Now walk to the RIGHT edge"
        case .done:
            instruction.text = "You're set — the paddle now spans your room!"
            hint.text = "Return to continue"
        }
    }

    private func trackX(_ normalized: Double) -> CGFloat {
        512 - trackHalf + CGFloat(normalized) * trackHalf * 2
    }

    override func update(_ currentTime: TimeInterval) {
        let pose = HeadPose.shared
        ghost.isHidden = pose.personMask == nil
        if pose.personMaskStamp != lastMaskStamp, let mask = pose.personMask {
            lastMaskStamp = pose.personMaskStamp
            ghost.texture = SKTexture(cgImage: mask)
        }

        if case .done = step {
            if doneAt == nil { doneAt = currentTime }  // one clock: never a feed timestamp
            if let at = doneAt, currentTime - at > 2.5 { onDone?() }
            return
        }
        guard pose.isCameraActive, let obs = pose.latest, obs.hasPrimary else {
            marker.isHidden = true
            hint.text = pose.trackingMode == .camera
                ? "Step into view of the camera" : "Camera required — grant access and retry"
            return
        }
        marker.isHidden = false
        marker.position.x = trackX(obs.mirroredX)
        guard obs.timestamp != lastFeedAt else { return }
        lastFeedAt = obs.timestamp
        if let captured = capture.feed(x: obs.mirroredX, at: obs.timestamp) {
            advance(with: captured, now: currentTime)
        } else if currentTime >= hintLockedUntil {
            hint.text = capture.isHoldingStill ? "Hold it…" : "Walk, then hold still to lock in"
        }
    }

    private func advance(with captured: Double, now: TimeInterval) {
        switch step {
        case .left:
            leftBound = captured
            leftFlag.isHidden = false
            leftFlag.position.x = trackX(captured)
            flash(at: leftFlag.position)
            setStep(.right)
        case .right:
            guard let left = leftBound, captured - left >= CalibrationStore.minSpan else {
                hint.text = "Too close to the left mark — keep going right!"
                hintLockedUntil = now + 2                  // outlast the per-frame default hint
                capture = DwellCapture()
                return
            }
            rightFlag.isHidden = false
            rightFlag.position.x = trackX(captured)
            flash(at: rightFlag.position)
            CalibrationStore.shared.save(left: left, right: captured)
            setStep(.done)
        case .done:
            break
        }
    }

    private func flash(at position: CGPoint) {
        let ring = SKShapeNode(circleOfRadius: 20)
        ring.strokeColor = GameScene.paddle2Color
        ring.lineWidth = 4
        ring.position = position
        addChild(ring)
        ring.run(.sequence([.group([.scale(to: 2.2, duration: 0.4),
                                    .fadeOut(withDuration: 0.4)]),
                            .removeFromParent()]))
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:                                           // Esc — cancel, keep old calibration
            onDone?()
        case 2:                                            // D — clear calibration, default control
            CalibrationStore.shared.clear()
            instruction.text = "Default head control restored"
            hint.text = ""
            doneAt = nil                                   // update() stamps the scene clock
            step = .done
        case 36, 76:                                       // Return — finish from the done screen
            if case .done = step { onDone?() }
        case 3:                                            // F — toggle fullscreen
            view?.window?.toggleFullScreen(nil)
        default:
            break
        }
    }

    private func addLabel(_ text: String, font: String, size: CGFloat, at point: CGPoint) {
        let label = SKLabelNode(fontNamed: font)
        label.text = text
        label.fontSize = size
        label.horizontalAlignmentMode = .center
        label.position = point
        addChild(label)
    }
}
