import SpriteKit

/// Visual juice: particle bursts on brick destruction, a trail behind the
/// ball, floating score/power-up toasts, and a screen shake for explosions.
/// Everything is generated programmatically (zero bundled resources, D10).
extension GameScene {
    private static let particleTexture: SKTexture = {
        let size = CGSize(width: 8, height: 8)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        return SKTexture(image: image)
    }()

    func burst(at position: CGPoint, color: NSColor) {
        let emitter = SKEmitterNode()
        emitter.particleTexture = GameScene.particleTexture
        emitter.position = position
        emitter.zPosition = 20
        emitter.numParticlesToEmit = 14
        emitter.particleBirthRate = 400
        emitter.particleLifetime = 0.45
        emitter.particleSpeed = 160
        emitter.particleSpeedRange = 90
        emitter.emissionAngleRange = .pi * 2
        emitter.particleAlpha = 0.9
        emitter.particleAlphaSpeed = -2.0
        emitter.particleScale = 0.55
        emitter.particleScaleSpeed = -0.9
        emitter.particleColor = color
        emitter.particleColorBlendFactor = 1
        gameLayer.addChild(emitter)
        emitter.run(.sequence([.wait(forDuration: 0.6), .removeFromParent()]))
    }

    func attachBallTrail() {
        ballTrail = attachTrail(to: ball, color: GameScene.ballColor)
    }

    func attachTrail(to node: SKNode, color: NSColor) -> SKEmitterNode {
        let trail = SKEmitterNode()
        trail.particleTexture = GameScene.particleTexture
        trail.targetNode = gameLayer                    // particles linger behind the ball
        trail.particleBirthRate = 45
        trail.particleLifetime = 0.35
        trail.particleSpeed = 0
        trail.particleAlpha = 0.5
        trail.particleAlphaSpeed = -1.6
        trail.particleScale = 0.45
        trail.particleScaleSpeed = -1.1
        trail.particleColor = color
        trail.particleColorBlendFactor = 1
        trail.zPosition = -1
        node.addChild(trail)
        return trail
    }

    func toast(_ text: String, at position: CGPoint, color: NSColor) {
        let label = SKLabelNode(fontNamed: Config.fontBold)
        label.text = text
        label.fontSize = 20
        label.fontColor = color
        label.position = position
        label.zPosition = 30
        gameLayer.addChild(label)
        label.run(.sequence([
            .group([.moveBy(x: 0, y: 46, duration: 0.8), .fadeOut(withDuration: 0.8)]),
            .removeFromParent(),
        ]))
    }

    func shake() {
        let amplitude: CGFloat = 5
        gameLayer.run(.sequence([
            .moveBy(x: amplitude, y: -amplitude, duration: 0.04),
            .moveBy(x: -2 * amplitude, y: amplitude, duration: 0.05),
            .moveBy(x: amplitude, y: amplitude, duration: 0.05),
            .moveBy(x: 0, y: -amplitude, duration: 0.04),
        ]))
    }
}
