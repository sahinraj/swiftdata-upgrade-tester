import FixtureKit
import Foundation

/// A new iPhone simulator that exists only for one trial.
///
/// It lives in a device set of its own, in a temporary directory. Every command names that set, so none of
/// them can reach the simulators a developer already has.
final class Simulator {
    private let set: URL
    private let xcrun: String
    private let device: String

    /// Creates and boots the simulator, runs `trial`, then deletes the simulator whatever happened.
    ///
    /// If it cannot be deleted, this fails and keeps the device set, so that a person can delete it.
    static func with<Result>(xcrun: String = "/usr/bin/xcrun",
                             _ trial: (Simulator) throws -> Result) throws -> Result {
        let set = FileManager.default.temporaryDirectory.appendingPathComponent("Simulator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        var isDeleted = true
        defer { if isDeleted { try? FileManager.default.removeItem(at: set) } }
        let simulator = try Simulator(in: set, xcrun: xcrun)
        let result = Swift.Result {
            // This also waits until the simulator can install apps.
            try simulator.simctl("bootstatus", simulator.device, "-b", timeout: 600)
            return try trial(simulator)
        }
        do { try simulator.delete() } catch {
            isDeleted = false
            var trialError: String?
            if case .failure(let error) = result { trialError = "\(error)" }
            throw SimulatorError.notDeleted(set: set.path, trialError: trialError)
        }
        return try result.get()
    }

    private init(in set: URL, xcrun: String) throws {
        self.set = set
        self.xcrun = xcrun
        func run(_ arguments: String...) throws -> String { try DeveloperTool.run(xcrun, arguments, timeout: 120) }
        let sdk = try run("--sdk", "iphonesimulator", "--show-sdk-version")
        let list = try run("simctl", "--set", set.path, "list", "--json", "runtimes")
        let (runtime, type) = try Self.choose(from: Data(list.utf8), sdk: sdk)
        device = try run("simctl", "--set", set.path, "create", "Upgrade trial", type, runtime)
        guard UUID(uuidString: device) != nil else { throw SimulatorError.unexpectedOutput("create") }
    }

    /// Picks the newest runtime that is not newer than the SDK's major version, because older versions of
    /// Xcode list runtimes that they cannot boot.
    static func choose(from list: Data, sdk: String) throws -> (runtime: String, deviceType: String) {
        struct List: Decodable {
            struct Runtime: Decodable {
                struct DeviceType: Decodable {
                    let identifier: String
                    let productFamily: String?
                }
                let identifier: String
                let version: String
                let isAvailable: Bool?
                let supportedDeviceTypes: [DeviceType]?
            }
            let runtimes: [Runtime]
        }
        func numbers(_ version: String) -> [Int] { version.split(separator: ".").map { Int($0) ?? 0 } }
        guard let limit = numbers(sdk).first, let list = try? JSONDecoder().decode(List.self, from: list) else {
            throw SimulatorError.unexpectedOutput("list")
        }
        let usable = list.runtimes.filter {
            $0.isAvailable == true && $0.identifier.contains(".SimRuntime.iOS-")
                && (17...max(17, limit)).contains(numbers($0.version).first ?? 0)
        }.sorted { numbers($0.version).lexicographicallyPrecedes(numbers($1.version)) }
        for runtime in usable.reversed() {
            if let type = runtime.supportedDeviceTypes?.first(where: { $0.productFamily == "iPhone" }) {
                return (runtime.identifier, type.identifier)
            }
        }
        throw SimulatorError.noUsableRuntime
    }

    /// Installs the app. If another build of it is present, this is an update.
    func install(_ app: HostApp) throws {
        // The first installation after a new simulator boots took 160 seconds on GitHub's Intel runner.
        try simctl("install", device, app.bundle.path, timeout: 600)
    }

    func uninstall() throws { try simctl("uninstall", device, HostApp.identifier) }

    /// The build number of the installed app.
    func installedBuild() throws -> String? {
        let list = try simctl("listapps", device)
        guard let apps = try? PropertyListSerialization.propertyList(from: Data(list.utf8), format: nil)
                as? [String: [String: Any]] else { throw SimulatorError.unexpectedOutput("listapps") }
        return apps[HostApp.identifier]?["CFBundleVersion"] as? String
    }

    /// Launches the app for one operation, waits for its report, and terminates it.
    ///
    /// A report usually takes a few seconds on GitHub's Intel runner, but once took 25, and once 60 were not enough.
    /// - Returns: The snapshot the app wrote.
    func launch(_ operation: String, timeout: TimeInterval = 300) throws -> Data {
        // A new name every time, so an earlier launch's report cannot be mistaken for this one's.
        // An app in the simulator can write to the Mac's file system.
        let report = set.appendingPathComponent("Report-\(UUID().uuidString)")
        try simctl("launch", device, HostApp.identifier, operation, report.path, timeout: 180)
        let deadline = Date(timeIntervalSinceNow: timeout)
        while Date() < deadline {
            if let error = try? String(contentsOf: report.appendingPathExtension("error"), encoding: .utf8) {
                try simctl("terminate", device, HostApp.identifier)
                throw SimulatorError.appFailed(error)
            }
            if let snapshot = try? Data(contentsOf: report.appendingPathExtension("json")) {
                // This fails if the app is no longer running, so a crash after the report is noticed.
                try simctl("terminate", device, HostApp.identifier)
                return snapshot
            }
            usleep(100_000)
        }
        let terminated = (try? simctl("terminate", device, HostApp.identifier)) != nil
        throw SimulatorError.appDidNotReport(terminated: terminated)
    }

    private func delete() throws {
        // Shutting down fails if the simulator never booted, which is fine.
        _ = try? simctl("shutdown", device, timeout: 120)
        try simctl("delete", device, timeout: 120)
    }

    @discardableResult
    private func simctl(_ arguments: String..., timeout: TimeInterval = 60) throws -> String {
        try DeveloperTool.run(xcrun, ["simctl", "--set", set.path] + arguments, timeout: timeout)
    }
}
