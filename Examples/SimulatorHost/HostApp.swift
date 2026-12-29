import FixtureKit
import Foundation

/// A build of the sample app for the iOS simulator. Both builds have the same bundle identifier, which is
/// what makes installing one over the other an update.
struct HostApp {
    enum Build: String {
        case old = "1"
        case new = "3"
    }

    static let identifier = "invalid.example.swiftdata-upgrade-host"

    let build: Build
    let bundle: URL

    /// Compiles the app from the sample's sources in `project`. Nothing is signed with a real identity.
    init(_ build: Build, from project: URL, in directory: URL) throws {
        self.build = build
        bundle = directory.appendingPathComponent("\(build)/Host.app")
        let modules = directory.appendingPathComponent("\(build)/modules")
        for directory in [bundle, modules] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        func compile(_ sources: [URL], _ options: [String]) throws {
            try DeveloperTool.run("/usr/bin/xcrun", [
                "--sdk", "iphonesimulator", "swiftc", "-swift-version", "6",
                "-target", "\(architecture)-apple-ios17.0-simulator"
            ] + options + sources.map(\.path), timeout: 300)
        }
        func sources(_ path: String) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: project.appendingPathComponent(path),
                                                        includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
        }

        try compile(sources("Sources/InvariantKit"), [
            "-emit-library", "-static", "-emit-module", "-module-name", "InvariantKit",
            "-emit-module-path", modules.appendingPathComponent("InvariantKit.swiftmodule").path,
            "-o", modules.appendingPathComponent("libInvariantKit.a").path
        ])
        // The command line program's entry point is replaced by the app's.
        let sample = try sources("Examples/ThreeVersions").filter { $0.lastPathComponent != "main.swift" }
        try compile(sample + sources("Examples/SimulatorHost/App"), [
            "-module-name", "Host", "-I", modules.path, "-L", modules.path, "-lInvariantKit",
            "-o", bundle.appendingPathComponent("Host").path
        ] + (build == .old ? ["-D", "OLD_BUILD"] : []))

        let information: [String: Any] = [
            "CFBundleIdentifier": Self.identifier, "CFBundleExecutable": "Host", "CFBundleName": "Host",
            "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleShortVersionString": "\(build.rawValue).0", "CFBundleVersion": build.rawValue,
            "CFBundleSupportedPlatforms": ["iPhoneSimulator"], "MinimumOSVersion": "17.0",
            "LSRequiresIPhoneOS": true, "UIDeviceFamily": [1], "UILaunchScreen": [String: Any]()
        ]
        try PropertyListSerialization.data(fromPropertyList: information, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Info.plist"))
        try DeveloperTool.run("/usr/bin/codesign", ["--force", "--sign", "-", bundle.path])
    }
}
