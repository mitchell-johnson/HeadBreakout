import SpriteKit
import HeadBreakoutCore

/// A brick. Cell legend mirrors LevelSpec.validCells: digits carry hit points,
/// `X` is indestructible, `E` explodes its 3×3 neighborhood, `P` drops a
/// power-up capsule. Normal bricks take a rainbow hue from their row; current
/// HP shows as brightness (chipped bricks darken and flash white on the hit).
final class BrickNode: SKSpriteNode {
    enum Kind { case normal, indestructible, explosive, powerUp }

    let kind: Kind
    let initialHP: Int
    private(set) var hp: Int
    let row: Int
    var isIndestructible: Bool { kind == .indestructible }

    init?(cell: Character, row: Int) {
        switch cell {
        case "1", "2", "3":
            kind = .normal
            initialHP = cell.wholeNumberValue ?? 1
        case "X":
            kind = .indestructible
            initialHP = 0
        case "E":
            kind = .explosive
            initialHP = 1
        case "P":
            kind = .powerUp
            initialHP = 1
        default:
            return nil
        }
        hp = initialHP
        self.row = row
        super.init(texture: nil,
                   color: BrickNode.color(kind: kind, row: row, hp: initialHP, initialHP: initialHP),
                   size: Config.brickSize)
        name = "brick"
        let body = SKPhysicsBody(rectangleOf: Config.brickSize)
        body.isDynamic = false
        body.friction = 0
        body.restitution = 1
        body.categoryBitMask = PhysicsCategory.brick
        physicsBody = body
        decorate()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Decrements HP and recolors. Returns true when the brick is destroyed.
    func applyHit() -> Bool {
        guard !isIndestructible else { return false }
        hp -= 1
        if hp <= 0 { return true }
        color = BrickNode.color(kind: kind, row: row, hp: hp, initialHP: initialHP)
        let flash = SKSpriteNode(color: .white, size: size)
        flash.alpha = 0.7
        flash.zPosition = 1
        addChild(flash)
        flash.run(.sequence([.fadeOut(withDuration: 0.15), .removeFromParent()]))
        return false
    }

    static func color(kind: Kind, row: Int, hp: Int, initialHP: Int) -> NSColor {
        switch kind {
        case .indestructible:
            return NSColor(calibratedWhite: 0.42, alpha: 1)
        case .explosive:
            return NSColor(calibratedRed: 1.00, green: 0.33, blue: 0.10, alpha: 1)
        case .powerUp:
            return NSColor(calibratedRed: 0.68, green: 0.34, blue: 0.98, alpha: 1)
        case .normal:
            // Rainbow by row; damage darkens toward 45% brightness.
            let hues: [CGFloat] = [0.985, 0.075, 0.145, 0.33, 0.52, 0.75]
            let t = initialHP > 0 ? CGFloat(hp) / CGFloat(initialHP) : 1
            return NSColor(calibratedHue: hues[row % hues.count],
                           saturation: 0.72, brightness: 0.45 + 0.50 * t, alpha: 1)
        }
    }

    private func decorate() {
        switch kind {
        case .normal:
            break
        case .indestructible:
            let inset = SKSpriteNode(color: NSColor(calibratedWhite: 0.30, alpha: 1),
                                     size: CGSize(width: size.width - 12, height: size.height - 12))
            inset.zPosition = 1
            addChild(inset)
        case .explosive:
            let spark = SKLabelNode(fontNamed: Config.fontBold)
            spark.text = "✸"
            spark.fontSize = 16
            spark.fontColor = NSColor(calibratedWhite: 1, alpha: 0.9)
            spark.verticalAlignmentMode = .center
            spark.zPosition = 1
            addChild(spark)
        case .powerUp:
            let gem = SKLabelNode(fontNamed: Config.fontBold)
            gem.text = "◆"
            gem.fontSize = 14
            gem.fontColor = NSColor(calibratedWhite: 1, alpha: 0.9)
            gem.verticalAlignmentMode = .center
            gem.zPosition = 1
            addChild(gem)
            gem.run(.repeatForever(.sequence([
                .scale(to: 1.25, duration: 0.5),
                .scale(to: 0.85, duration: 0.5),
            ])))
        }
    }
}
