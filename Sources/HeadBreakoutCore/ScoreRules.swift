import Foundation

public enum ScoreRules {
    public static let chipPoints = 10                                  // brick survives the hit
    public static func destructionPoints(initialHP: Int) -> Int { 40 * initialHP }
    public static let levelClearBonus = 500
    public static let powerUpBonusPoints = 250                         // the ★ capsule
    public static let extraLifeEvery = 10_000
    public static let startingLives = 3
    public static let maxLives = 6

    public static func extraLives(oldScore: Int, newScore: Int) -> Int {
        newScore / extraLifeEvery - oldScore / extraLifeEvery          // count thresholds crossed
    }
}
