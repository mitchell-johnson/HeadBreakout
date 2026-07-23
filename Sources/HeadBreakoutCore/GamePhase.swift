import Foundation

public enum PauseReason: Equatable, Sendable {
    case user, faceLost, windowResigned
}

public enum GamePhase: Equatable, Sendable {
    case menu                      // MenuScene is presented
    case levelIntro(level: Int)    // overlay "Level N — name", 1.2 s
    case serving                   // ball glued to paddle; paddle live
    case playing
    case paused(PauseReason)       // gameLayer.isPaused + physicsWorld.speed = 0
    case levelClear                // overlay + bonus, 2.5 s or key
    case gameOver(won: Bool, newHighScore: Bool)

    /// Phases in which the paddle follows head/keyboard input.
    public var movesPaddle: Bool {
        switch self {
        case .serving, .playing: return true
        default: return false
        }
    }
}
