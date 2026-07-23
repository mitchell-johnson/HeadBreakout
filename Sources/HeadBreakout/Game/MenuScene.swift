import SpriteKit
import HeadBreakoutCore

/// Title, high score, control hints, and a level-select row of the unlocked
/// levels. The camera preview overlay (window-level) is visible here too, so
/// players can confirm tracking before starting.
final class MenuScene: SKScene {
    var onStartLevel: ((Int) -> Void)?
    var onCalibrate: (() -> Void)?

    private var selected = 1
    private var slots: [SKShapeNode] = []
    private let bannerLabel = SKLabelNode(fontNamed: Config.font)
    private var unlocked: Int { ProgressStore.shared.highestUnlockedLevel }

    override func didMove(to view: SKView) {
        backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1)

        addLabel("HEADBREAKOUT", font: Config.fontBold, size: 64, at: CGPoint(x: 512, y: 600))
        addLabel("Steer the paddle with your head · a second person joins as co-op Player 2",
                 font: Config.font, size: 22,
                 at: CGPoint(x: 512, y: 552), color: NSColor(white: 1, alpha: 0.7))
        addLabel("High Score: \(ProgressStore.shared.highScore)", font: Config.fontBold, size: 26,
                 at: CGPoint(x: 512, y: 498))
        addLabel("Select Level  (←/→ · Return to start)", font: Config.font, size: 18,
                 at: CGPoint(x: 512, y: 428), color: NSColor(white: 1, alpha: 0.7))

        buildLevelRow()

        addLabel("←/→ Move · Space Serve · Return Confirm · F Fullscreen", font: Config.font, size: 16,
                 at: CGPoint(x: 512, y: 168), color: NSColor(white: 1, alpha: 0.6))
        addLabel("Jump when the ball drops for a FIREBALL · K Calibrate room · P Pause · C Camera",
                 font: Config.font, size: 16,
                 at: CGPoint(x: 512, y: 138), color: NSColor(white: 1, alpha: 0.6))
        addLabel(calibrationStatusText(), font: Config.font, size: 14,
                 at: CGPoint(x: 512, y: 112), color: NSColor(white: 1, alpha: 0.45))

        bannerLabel.text = "Camera off — keyboard mode. Grant camera access in "
            + "System Settings → Privacy & Security to head-steer."
        bannerLabel.fontSize = 15
        bannerLabel.fontColor = .systemOrange
        bannerLabel.horizontalAlignmentMode = .center
        bannerLabel.position = CGPoint(x: 512, y: 90)
        bannerLabel.isHidden = true
        addChild(bannerLabel)

        selected = unlocked
        refreshSlots()
    }

    override func update(_ currentTime: TimeInterval) {
        // Authorization can resolve after the menu appears; keep the banner live.
        bannerLabel.isHidden = HeadPose.shared.trackingMode != .keyboardOnly
    }

    private func buildLevelRow() {
        let count = LevelLibrary.levels.count
        let slotSize: CGFloat = 64
        let pitch: CGFloat = 84
        let rowWidth = CGFloat(count - 1) * pitch
        let startX = 512 - rowWidth / 2
        for (i, spec) in LevelLibrary.levels.enumerated() {
            let slot = SKShapeNode(rectOf: CGSize(width: slotSize, height: slotSize), cornerRadius: 8)
            slot.position = CGPoint(x: startX + CGFloat(i) * pitch, y: 350)
            slot.fillColor = NSColor(white: 0.18, alpha: 1)
            slot.lineWidth = 3
            let number = SKLabelNode(fontNamed: Config.fontBold)
            number.fontSize = 28
            number.verticalAlignmentMode = .center
            number.position = CGPoint(x: 0, y: 8)
            number.text = "\(spec.number)"
            slot.addChild(number)
            let caption = SKLabelNode(fontNamed: Config.font)
            caption.fontSize = 11
            caption.verticalAlignmentMode = .center
            caption.position = CGPoint(x: 0, y: -18)
            caption.text = spec.name
            slot.addChild(caption)
            addChild(slot)
            slots.append(slot)
        }
    }

    private func refreshSlots() {
        for (i, slot) in slots.enumerated() {
            let level = i + 1
            let isUnlocked = level <= unlocked
            let isSelected = level == selected
            slot.strokeColor = isSelected ? .systemYellow : NSColor(white: 1, alpha: 0.25)
            for case let label as SKLabelNode in slot.children {
                label.fontColor = isUnlocked ? .white : NSColor(white: 1, alpha: 0.3)
            }
            if let number = slot.children.first as? SKLabelNode {
                number.text = isUnlocked ? "\(level)" : "🔒"
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123:                                          // ←
            selected = max(1, selected - 1)
            refreshSlots()
        case 124:                                          // →
            selected = min(unlocked, selected + 1)
            refreshSlots()
        case 36, 76:                                       // Return / keypad Enter
            onStartLevel?(selected)
        case 40:                                           // K — room calibration
            onCalibrate?()
        case 3:                                            // F — toggle fullscreen
            view?.window?.toggleFullScreen(nil)
        default:
            break
        }
    }

    private func calibrationStatusText() -> String {
        if let b = CalibrationStore.shared.bounds {
            let pct = Int((b.right - b.left) * 100)
            return "Room calibrated ✓ (span \(pct)% of frame) — K to redo"
        }
        return "Not calibrated — default head control (K to calibrate your room)"
    }

    private func addLabel(_ text: String, font: String, size: CGFloat, at point: CGPoint,
                          color: NSColor = .white) {
        let label = SKLabelNode(fontNamed: font)
        label.text = text
        label.fontSize = size
        label.fontColor = color
        label.horizontalAlignmentMode = .center
        label.position = point
        addChild(label)
    }
}
