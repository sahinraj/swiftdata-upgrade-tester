// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftDataUpgradeTester",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FixtureKit", targets: ["FixtureKit"]),
        .library(name: "TrialRunner", targets: ["TrialRunner"]),
        .library(name: "InvariantKit", targets: ["InvariantKit"])
    ],
    targets: [
        .executableTarget(name: "UpgradeProbe"),
        .target(name: "FixtureKit"),
        .testTarget(name: "FixtureKitTests", dependencies: ["FixtureKit", "UpgradeProbe"]),
        .target(name: "TrialRunner", dependencies: ["FixtureKit"]),
        .testTarget(name: "TrialRunnerTests", dependencies: ["TrialRunner", "FixtureKit", "UpgradeProbe"]),
        .target(name: "InvariantKit"),
        .testTarget(name: "InvariantKitTests", dependencies: ["InvariantKit"]),
        .executableTarget(name: "ThreeVersions", dependencies: ["InvariantKit"], path: "Examples/ThreeVersions"),
        .testTarget(name: "MatrixTests", dependencies: ["FixtureKit", "TrialRunner", "InvariantKit", "ThreeVersions"])
    ]
)
