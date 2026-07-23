import Foundation

/// Cell legend: `.` empty · `1`/`2`/`3` brick with that many hit points ·
/// `X` indestructible (not counted toward level clear) ·
/// `E` explosive (1 HP, destroys its 3×3 neighborhood, chains) ·
/// `P` power-up (1 HP, drops a catchable power-up capsule).
public struct LevelSpec: Sendable {
    public static let validCells = ".123XEP"
    public static let destructibleCells = "123EP"

    public let number: Int
    public let name: String
    public let ballSpeed: Double            // points/second
    public let rows: [String]

    public init(number: Int, name: String, ballSpeed: Double, rows: [String]) {
        self.number = number
        self.name = name
        self.ballSpeed = ballSpeed
        self.rows = rows
    }

    public var destructibleCount: Int {
        rows.joined().filter { LevelSpec.destructibleCells.contains($0) }.count
    }

    /// Returns human-readable problems; empty == valid. Used by tests AND --self-test.
    public static func validate(_ s: LevelSpec) -> [String] {
        var problems: [String] = []
        if s.rows.isEmpty || s.rows.count > 8 {
            problems.append("level \(s.number): row count \(s.rows.count) outside 1–8")
        }
        for (i, row) in s.rows.enumerated() {
            if row.count != LevelLibrary.columns {
                problems.append("level \(s.number) row \(i): width \(row.count) != \(LevelLibrary.columns)")
            }
            for ch in row where !validCells.contains(ch) {
                problems.append("level \(s.number) row \(i): invalid cell '\(ch)'")
            }
        }
        if s.destructibleCount == 0 {
            problems.append("level \(s.number): no destructible bricks")
        }
        return problems
    }
}
