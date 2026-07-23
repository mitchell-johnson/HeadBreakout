import SpriteKit

/// Contact handling for the @preconcurrency SKPhysicsContactDelegate
/// conformance declared on GameScene (SpriteKit invokes this on the main
/// thread during simulation).
extension GameScene {
    func didBegin(_ contact: SKPhysicsContact) {
        // Power-up capsule caught by the paddle (the ball is never involved:
        // capsules only contact-test against the paddle).
        if contact.bodyA.categoryBitMask == PhysicsCategory.powerUp
            || contact.bodyB.categoryBitMask == PhysicsCategory.powerUp {
            let capsule = contact.bodyA.categoryBitMask == PhysicsCategory.powerUp
                ? contact.bodyA : contact.bodyB
            let other = capsule === contact.bodyA ? contact.bodyB : contact.bodyA
            if other.categoryBitMask == PhysicsCategory.paddle,
               let node = capsule.node as? PowerUpNode,
               let paddleNode = other.node as? SKSpriteNode {
                handlePowerUpCaught(node, by: paddleNode)
            }
            return
        }

        let ballBody: SKPhysicsBody
        let other: SKPhysicsBody
        if contact.bodyA.categoryBitMask == PhysicsCategory.ball {
            ballBody = contact.bodyA
            other = contact.bodyB
        } else if contact.bodyB.categoryBitMask == PhysicsCategory.ball {
            ballBody = contact.bodyB
            other = contact.bodyA
        } else {
            return
        }
        guard let ballNode = ballBody.node as? SKShapeNode else { return }
        switch other.categoryBitMask {
        case PhysicsCategory.paddle:
            if let paddleNode = other.node as? SKSpriteNode {
                handlePaddleBounce(ball: ballNode, off: paddleNode)
            }
        case PhysicsCategory.brick:
            if let brick = other.node as? BrickNode { handleBrickHit(brick, by: ballNode) }
        case PhysicsCategory.bottom:
            handleBallLost(ballNode)
        default:
            break
        }
    }
}
