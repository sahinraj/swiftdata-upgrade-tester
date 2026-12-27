#if canImport(SwiftData)
import Foundation
import Testing
import FixtureKit
import TrialRunner

private final class BundleMarker {}

/// Migrates copies of a store written by the real V1 writer, with every step in its own process.
@Suite(.timeLimit(.minutes(3))) struct SwiftDataTrialTests {
    @Test func realMigrationsLeaveTheSealedStoreUntouched() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrialRunner-\(UUID().uuidString)")
        let fixture = root.appendingPathComponent("baseline")
        let workspaces = root.appendingPathComponent("workspaces")
        for directory in [fixture, workspaces] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let probe = Bundle(for: BundleMarker.self).bundleURL
            .deletingLastPathComponent().appendingPathComponent("UpgradeProbe")
        try #require(FileManager.default.isExecutableFile(atPath: probe.path))
        let writer = try Fixture.runWriter(probe, arguments: ["seed"],
                                           environment: ["UPGRADE_TEST_ROOT": root.path],
                                           in: fixture, timeout: 60)
        let sealed = try Fixture.seal(writer, as: FixtureDescription(
            fixtureID: "notes-1.0-macos-single-r1", origin: "synthetic", schemaVersion: "1.0.0",
            writer: .init(tag: "test", commit: String(repeating: "0", count: 40),
                          build: "test", xcode: "test", os: "test"),
            dataset: .init(id: "single", revision: 1, seed: 0), store: "Notes.store",
            // Snapshot export arrives with the invariants work, so this value is a stand-in.
            expectedSnapshotDigest: String(repeating: "0", count: 64)))
        let original = try Data(contentsOf: fixture.appendingPathComponent("Notes.store"))
        let runner = TrialRunner(fixture: fixture, manifest: sealed.data, trustedDigest: sealed.digest,
                                 workspaceRoot: workspaces)

        /// Runs the probe operations in order. Returns whether the copied store's bytes changed.
        let trial: @Sendable ([String]) async throws -> Bool = { operations in
            try await runner.run { workspace in
                let sandbox = workspace.directory.deletingLastPathComponent().path
                for operation in operations {
                    try await workspace.run(probe, arguments: [operation],
                                            environment: ["UPGRADE_TEST_ROOT": sandbox], timeout: 60)
                }
                return try Data(contentsOf: workspace.store) != original
            }
        }

        // Two overlapping trials, each a migration followed by a cold reopen.
        async let first = trial(["check", "check"])
        async let second = trial(["check", "check"])
        let changed = try await [first, second]
        #expect(changed == [true, true])

        // The damaged control must fail in its own copy and nowhere else.
        let error = await #expect(throws: TrialError.self) { try await trial(["damage", "check"]) }
        guard case .childFailed(status: 1) = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        #expect(try await trial(["check"]))

        #expect(try FileManager.default.contentsOfDirectory(atPath: workspaces.path) == [])
        #expect(try Data(contentsOf: fixture.appendingPathComponent("Notes.store")) == original)
        try Fixture.verify(fixture, manifest: sealed.data, trustedDigest: sealed.digest)
    }
}
#endif
