// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "HeadBreakout",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "HeadBreakoutCore"),
        .executableTarget(name: "HeadBreakout", dependencies: ["HeadBreakoutCore"]),
        .testTarget(name: "HeadBreakoutCoreTests", dependencies: ["HeadBreakoutCore"]),
    ]
)
