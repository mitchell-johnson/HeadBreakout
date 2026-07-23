import SpriteKit
import HeadBreakoutCore

/// A falling power-up capsule dropped by a `P` brick. Contacts the paddle
/// (no collisions); GameScene applies the effect on catch. The caller sets
/// the fall velocity after the node joins the physics world.
final class PowerUpNode: SKNode {
    let power: PowerUp
    private static let capsuleSize = CGSize(width: 38, height: 22)

    init(power: PowerUp) {
        self.power = power
        super.init()
        name = "powerup"
        zPosition = 5

        let capsule = SKShapeNode(rectOf: PowerUpNode.capsuleSize, cornerRadius: 11)
        capsule.fillColor = PowerUpNode.fill(for: power)
        capsule.strokeColor = NSColor(calibratedWhite: 1, alpha: 0.85)
        capsule.lineWidth = 1.5
        addChild(capsule)

        let label = SKLabelNode(fontNamed: Config.fontBold)
        label.text = PowerUpNode.symbol(for: power)
        label.fontSize = 14
        label.fontColor = .white
        label.verticalAlignmentMode = .center
        addChild(label)

        let body = SKPhysicsBody(rectangleOf: PowerUpNode.capsuleSize)
        body.linearDamping = 0
        body.allowsRotation = false
        body.categoryBitMask = PhysicsCategory.powerUp
        body.contactTestBitMask = PhysicsCategory.paddle
        body.collisionBitMask = 0                      // falls through everything
        physicsBody = body
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    static func symbol(for p: PowerUp) -> String {
        switch p {
        case .widePaddle: "↔"
        case .slowBall: "❆"
        case .extraLife: "♥"
        case .bonusPoints: "★"
        }
    }

    static func fill(for p: PowerUp) -> NSColor {
        switch p {
        case .widePaddle: NSColor(calibratedRed: 0.16, green: 0.62, blue: 1.00, alpha: 0.92)
        case .slowBall: NSColor(calibratedRed: 0.20, green: 0.78, blue: 0.85, alpha: 0.92)
        case .extraLife: NSColor(calibratedRed: 0.94, green: 0.31, blue: 0.45, alpha: 0.92)
        case .bonusPoints: NSColor(calibratedRed: 0.98, green: 0.75, blue: 0.14, alpha: 0.92)
        }
    }
}
