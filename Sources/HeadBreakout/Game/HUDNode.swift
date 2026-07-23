import SpriteKit
import HeadBreakoutCore

/// Score / level / lives strip along y ∈ [728, 768]. Laid out to stay clear of
/// the camera preview overlay in the top-right corner.
final class HUDNode: SKNode {
    private let scoreLabel = HUDNode.makeLabel(alignment: .left)
    private let levelLabel = HUDNode.makeLabel(alignment: .center)
    private let livesLabel = HUDNode.makeLabel(alignment: .right)

    override init() {
        super.init()
        scoreLabel.position = CGPoint(x: 24, y: 738)
        levelLabel.position = CGPoint(x: 430, y: 738)
        livesLabel.position = CGPoint(x: 800, y: 738)
        addChild(scoreLabel)
        addChild(levelLabel)
        addChild(livesLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setScore(_ score: Int, isNewHigh: Bool) {
        scoreLabel.text = "Score \(score)" + (isNewHigh ? "  ★ NEW HIGH" : "")
    }

    func setLevel(_ spec: LevelSpec) {
        levelLabel.text = "Level \(spec.number) · \(spec.name)"
    }

    func setLives(_ lives: Int) {
        livesLabel.text = "Lives " + String(repeating: "●", count: max(0, lives))
    }

    private static func makeLabel(alignment: SKLabelHorizontalAlignmentMode) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: Config.fontBold)
        label.fontSize = 20
        label.fontColor = .white
        label.horizontalAlignmentMode = alignment
        label.verticalAlignmentMode = .baseline
        return label
    }
}
