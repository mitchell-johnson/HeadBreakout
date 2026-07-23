import Foundation

public enum LevelLibrary {
    public static let columns = 13
    public static let levels: [LevelSpec] = [
        LevelSpec(number: 1, name: "Warm-Up", ballSpeed: 300, rows: [
            "1111111111111",
            "11P1111111P11",
            "1111111111111",
            "111111E111111",
        ]),
        LevelSpec(number: 2, name: "Checkerboard", ballSpeed: 340, rows: [
            "1.1.1.1.1.1.1",
            ".1.P.1.1.P.1.",
            "1.1.1.E.1.1.1",
            ".1.1.1.1.1.1.",
            "2.2.P.2.P.2.2",
        ]),
        LevelSpec(number: 3, name: "Fortress", ballSpeed: 380, rows: [
            "32222E22E2223",
            "2111111111112",
            "211P11111P112",
            "2111111111112",
            "32222E22E2223",
        ]),
        LevelSpec(number: 4, name: "Bunkers", ballSpeed: 430, rows: [   // X debuts
            "1111P1111P111",
            "2222222222222",
            "..X..X.X..X..",
            "333E33333E333",
            "..X..X.X..X..",
            "22222P2222222",
        ]),
        LevelSpec(number: 5, name: "The Vault", ballSpeed: 470, rows: [
            "3333333333333",
            "3222222222223",
            "32111P11P1123",
            "3211E1111E123",
            "3222222222223",
            "3333333333333",
        ]),
        LevelSpec(number: 6, name: "Gauntlet", ballSpeed: 520, rows: [
            "X33.3E3E3.33X",
            "22222P22P2222",
            "33X3.3E3.3X33",
            "2222222222222",
            "X33.33P33.33X",
            "11E1111111E11",
        ]),
    ]
}
