import FixtureKit
import Foundation
import Testing
@testable import SimulatorHost

/// Stands in for `xcrun` and writes down every command. No simulator is involved.
private final class FakeXcrun {
    static let device = "11111111-2222-3333-4444-555555555555"
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Fake-\(UUID().uuidString)")
    var path: String { directory.appendingPathComponent("xcrun").path }

    /// - Parameter failing: The simctl command that fails, if any.
    init(failing: String = "none") throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try runtimes([("iOS-18-5", "18.5", true)]).write(to: directory.appendingPathComponent("list.json"))
        try Data("""
            #!/bin/sh
            cd '\(directory.path)' || exit 1
            echo "$@" >> commands
            [ "$1" = --sdk ] && { echo 18.5; exit 0; }
            [ "$4" = '\(failing)' ] && exit 1
            case "$4" in
                list) cat list.json ;;
                create) echo \(Self.device) ;;
            esac
            """.utf8).write(to: URL(fileURLWithPath: path + ".sh"))
        // Another process makes the executable. If this one wrote it, a child started by a parallel test could
        // still have it open, and Linux refuses to run a file that is open for writing.
        try DeveloperTool.run("/usr/bin/install", ["-m", "700", path + ".sh", path])
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    /// The words of each simctl command.
    func commands() throws -> [[Substring]] {
        try String(contentsOf: directory.appendingPathComponent("commands"), encoding: .utf8)
            .split(separator: "\n").map { $0.split(separator: " ") }.filter { $0.first == "simctl" }
    }
}

private func runtimes(_ runtimes: [(name: String, version: String, available: Bool)]) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["runtimes": runtimes.map { runtime in
        ["identifier": "com.apple.CoreSimulator.SimRuntime.\(runtime.name)", "version": runtime.version,
         "isAvailable": runtime.available, "supportedDeviceTypes": [
            ["identifier": "iPad for \(runtime.version)", "productFamily": "iPad"],
            ["identifier": "iPhone for \(runtime.version)", "productFamily": "iPhone"]
         ]] as [String: Any]
    }])
}

private struct Interrupted: Error {}

@Suite struct SimulatorTests {
    /// The trial, the start of the simulator and its creation can each fail.
    @Test(arguments: ["none", "bootstatus", "create"])
    func onlyResourcesOfThisTrialAreTouchedAndAllAreRemoved(failing: String) throws {
        let xcrun = try FakeXcrun(failing: failing)
        #expect(throws: (any Error).self) {
            try Simulator.with(xcrun: xcrun.path) { simulator in
                try simulator.uninstall()
                throw Interrupted()
            }
        }

        let commands = try xcrun.commands()
        let sets = Set(commands.map { $0.count > 2 && $0[1] == "--set" ? String($0[2]) : "the developer's own" })
        #expect(sets.count == 1)
        let set = try #require(sets.first)
        #expect(URL(fileURLWithPath: set).lastPathComponent.hasPrefix("Simulator-"))
        #expect(!FileManager.default.fileExists(atPath: set))

        let names = commands.map { String($0[3]) }
        switch failing {
        case "create": #expect(names == ["list", "create"])
        case "bootstatus": #expect(names == ["list", "create", "bootstatus", "shutdown", "delete"])
        default: #expect(names == ["list", "create", "bootstatus", "uninstall", "shutdown", "delete"])
        }
        for command in commands.dropFirst(2) { #expect(String(command[4]) == FakeXcrun.device) }
    }

    /// Removing the device set anyway would hide a simulator that may still be running.
    @Test(arguments: [true, false]) func simulatorThatCannotBeDeletedIsReported(trialFails: Bool) throws {
        let xcrun = try FakeXcrun(failing: "delete")
        let error = #expect(throws: SimulatorError.self) {
            try Simulator.with(xcrun: xcrun.path) { _ in if trialFails { throw Interrupted() } }
        }
        let set = String(try #require(try xcrun.commands().first)[2])
        defer { try? FileManager.default.removeItem(atPath: set) }
        #expect(error == .notDeleted(set: set, trialError: trialFails ? "Interrupted()" : nil))
        #expect(FileManager.default.fileExists(atPath: set))
    }

    /// Only an app that was still running can be terminated, so this tells a slow app from one that stopped.
    @Test(arguments: [true, false]) func missingReportSaysWhetherTheAppWasStillRunning(isRunning: Bool) throws {
        let xcrun = try FakeXcrun(failing: isRunning ? "none" : "terminate")
        #expect(throws: SimulatorError.appDidNotReport(terminated: isRunning)) {
            try Simulator.with(xcrun: xcrun.path) { try $0.launch("open", timeout: 0.2) }
        }
        #expect(try xcrun.commands().map { String($0[3]) }.contains("terminate"))
    }

    @Test func newestRuntimeTheSDKSupportsIsChosen() throws {
        let list = try runtimes([
            ("iOS-18-10", "18.10", true), ("iOS-18-2", "18.2", true), ("iOS-18-11", "18.11", false),
            ("iOS-26-0", "26.0", true), ("watchOS-18-20", "18.20", true)
        ])
        let choice = try Simulator.choose(from: list, sdk: "18.5")
        #expect(choice.runtime == "com.apple.CoreSimulator.SimRuntime.iOS-18-10")
        #expect(choice.deviceType == "iPhone for 18.10")
    }

    /// SwiftData needs iOS 17.
    @Test func missingRuntimeIsAnError() throws {
        let list = try runtimes([("iOS-16-4", "16.4", true), ("iOS-18-5", "18.5", false)])
        #expect(throws: SimulatorError.noUsableRuntime) { try Simulator.choose(from: list, sdk: "18.5") }
        #expect(throws: SimulatorError.unexpectedOutput("list")) { try Simulator.choose(from: Data(), sdk: "18.5") }
    }
}
