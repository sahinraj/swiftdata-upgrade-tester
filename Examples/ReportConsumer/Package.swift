// swift-tools-version: 6.0
import PackageDescription

// A package of its own, so it can only use what the library makes public.
let package = Package(
    name: "ReportConsumer",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "SwiftDataUpgradeTester", path: "../..")],
    targets: [
        .executableTarget(name: "ReportConsumer", dependencies: [
            .product(name: "FixtureKit", package: "SwiftDataUpgradeTester"),
            .product(name: "TrialRunner", package: "SwiftDataUpgradeTester"),
            .product(name: "InvariantKit", package: "SwiftDataUpgradeTester"),
            .product(name: "Reporting", package: "SwiftDataUpgradeTester")
        ])
    ]
)
