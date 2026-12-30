// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftDataUpgradeTester",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FixtureKit", targets: ["FixtureKit"]),
        .library(name: "TrialRunner", targets: ["TrialRunner"]),
        .library(name: "InvariantKit", targets: ["InvariantKit"]),
        .library(name: "Reporting", targets: ["Reporting"])
    ],
    targets: [
        .executableTarget(name: "UpgradeProbe"),
        .target(name: "FixtureKit"),
        .testTarget(name: "FixtureKitTests", dependencies: ["FixtureKit", "UpgradeProbe"]),
        .target(name: "TrialRunner", dependencies: ["FixtureKit"]),
        .testTarget(name: "TrialRunnerTests", dependencies: ["TrialRunner", "FixtureKit", "UpgradeProbe"]),
        .target(name: "InvariantKit"),
        .testTarget(name: "InvariantKitTests", dependencies: ["InvariantKit"]),
        .target(name: "Reporting", dependencies: ["FixtureKit", "TrialRunner", "InvariantKit"]),
        .testTarget(name: "ReportingTests", dependencies: ["Reporting", "FixtureKit", "TrialRunner", "InvariantKit"]),
        .executableTarget(name: "ThreeVersions", dependencies: ["InvariantKit"], path: "Examples/ThreeVersions"),
        .testTarget(name: "MatrixTests", dependencies: [
            "FixtureKit", "TrialRunner", "InvariantKit", "Reporting", "ThreeVersions"
        ]),
        .executableTarget(name: "ReleaseWriter", dependencies: ["FixtureKit"], path: "Examples/ReleaseWriter",
                          exclude: ["ExpectedV1.json"]),
        .testTarget(name: "ReleaseWriterTests", dependencies: [
            "FixtureKit", "TrialRunner", "InvariantKit", "ThreeVersions", "ReleaseWriter"
        ]),
        .target(name: "SimulatorHost", dependencies: ["FixtureKit"], path: "Examples/SimulatorHost",
                exclude: ["App"]),
        .testTarget(name: "SimulatorHostTests", dependencies: [
            "FixtureKit", "InvariantKit", "ThreeVersions", "SimulatorHost"
        ])
    ]
)
