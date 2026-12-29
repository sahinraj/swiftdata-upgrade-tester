#if canImport(SwiftData)
import Foundation
import InvariantKit
import Testing
@testable import SimulatorHost
@testable import ThreeVersions

@Suite(
    .enabled(if: ProcessInfo.processInfo.environment["SIMULATOR_TESTS"] == "1",
             "Starting a new simulator takes minutes. Set SIMULATOR_TESTS=1 to run this."),
    .timeLimit(.minutes(20))
) struct InPlaceUpgradeTests {
    private let project = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func differences(_ expected: Snapshot, _ report: Data) throws -> [String] {
        let observed = try JSONDecoder().decode(SnapshotFile.self, from: report).snapshot
        return Snapshot.compare(expected: expected, observed: observed).map(\.description)
    }

    /// Both halves use the same two builds, the same bundle identifier and the same simulator. Only the
    /// second one removes the old app first, so it must lose the data.
    @Test func updateKeepsTheStoreAndReinstallingLosesIt() throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Host-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        let old = try HostApp(.old, from: project, in: work)
        let new = try HostApp(.new, from: project, in: work)

        let written = try SnapshotFile(
            contentsOf: project.appendingPathComponent("Examples/ReleaseWriter/ExpectedV1.json")).snapshot
        var upgraded = try written.renaming("title", to: "heading", in: "Note")
        for index in upgraded.records.indices where upgraded.records[index].id.entity == "Note" {
            upgraded.records[index].fields["priority"] = .integer(1)
        }

        try Simulator.with { simulator in
            try simulator.install(old)
            #expect(try simulator.installedBuild() == "1")
            #expect(try differences(written, simulator.launch("seed")) == [])
            try simulator.install(new)
            #expect(try simulator.installedBuild() == "3")
            #expect(try differences(upgraded, simulator.launch("open")) == [])
            #expect(try differences(upgraded, simulator.launch("open")) == [])

            try simulator.uninstall()
            try simulator.install(old)
            #expect(try differences(written, simulator.launch("seed")) == [])
            try simulator.uninstall()
            try simulator.install(new)
            #expect(throws: SimulatorError.appFailed("wrongStartingPoint")) { try simulator.launch("open") }
        }
    }
}
#endif
