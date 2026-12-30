#if canImport(SwiftData)
import CryptoKit
import Foundation
import Testing
import FixtureKit
import InvariantKit
import Reporting
import TrialRunner
@testable import ThreeVersions

private final class BundleMarker {}

// The expected data is written out here by hand. None of it comes from the program under test.

private func folder(_ code: Int, _ name: String, notes: [Int]) -> LogicalRecord {
    LogicalRecord(RecordID("Folder", code), fields: ["name": .text(name)],
                  relationships: ["notes": .unordered(notes.map { RecordID("Note", $0) })])
}

private func note(_ code: Int, _ text: String, as name: PropertyName, body: FieldValue,
                  in folder: Int?) -> LogicalRecord {
    LogicalRecord(RecordID("Note", code), fields: [name: .text(text), "body": body],
                  relationships: ["folder": .one(folder.map { RecordID("Folder", $0) })])
}

private let expectedV1 = Snapshot([
    folder(7, "Work", notes: [42, 45]), folder(8, "Home", notes: [43]), folder(9, "Empty", notes: []),
    note(42, "Caf\u{E9}", as: "title", body: .text("First"), in: 7),
    note(43, "Caf\u{E9}", as: "title", body: .null, in: 8),
    note(44, "", as: "title", body: .text(""), in: nil),
    note(45, "Cafe\u{301}", as: "title", body: .null, in: 7)
])

private func expectedV2() throws -> Snapshot { try expectedV1.renaming("title", to: "heading", in: "Note") }

private extension Snapshot {
    /// Every note gains a priority: 1 if it existed before V3, or null if V3 created it.
    func addingPriority(_ value: FieldValue) -> Snapshot {
        var result = self
        for index in records.indices where records[index].id.entity == "Note" {
            result.records[index].fields["priority"] = value
        }
        return result
    }

    /// Note 42 gets a new heading, and note 46 is added to folder 8.
    func edited() -> Snapshot {
        var result = self
        for index in records.indices {
            switch records[index].id {
            case RecordID("Note", 42):
                result.records[index].fields["heading"] = .text("Edited")
            case RecordID("Folder", 8):
                result.records[index].relationships["notes"] = .unordered([RecordID("Note", 43), RecordID("Note", 46)])
            default: break
            }
        }
        result.records.append(note(46, "Added", as: "heading", body: .null, in: 8))
        return result
    }
}

private func lines(_ expected: Snapshot, _ observed: Snapshot) -> [String] {
    Snapshot.compare(expected: expected, observed: observed).map(\.description)
}

/// A sealed store written by one version of the app. Removed when the test ends.
private final class Capture: Sendable {
    private let root: URL
    private let probe: URL
    private let runner: TrialRunner
    /// How a report names the sealed store.
    let fixture: Report.Fixture

    /// Also checks that the writer itself could read back exactly what the test expects.
    init(version: Int, expecting expected: Snapshot) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Matrix-\(UUID().uuidString)")
        probe = Bundle(for: BundleMarker.self).bundleURL
            .deletingLastPathComponent().appendingPathComponent("ThreeVersions")
        let fixture = root.appendingPathComponent("baseline")
        let workspaces = root.appendingPathComponent("workspaces")
        for directory in [fixture, workspaces] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try #require(FileManager.default.isExecutableFile(atPath: probe.path))
        let export = root.appendingPathComponent("written.json")
        let writer = try Fixture.runWriter(probe, arguments: ["seed", "\(version)"],
                                           environment: ["MATRIX_ROOT": root.path, "MATRIX_EXPORT": export.path],
                                           in: fixture, timeout: 60)
        try #require(lines(expected, SnapshotFile(contentsOf: export).snapshot) == [])

        let digest = SHA256.hash(data: try SnapshotFile(expected).data())
        let sealed = try Fixture.seal(writer, as: FixtureDescription(
            fixtureID: "three-versions-\(version).0-macos-small-r1", origin: "synthetic",
            schemaVersion: "\(version).0.0",
            writer: .init(tag: "test", commit: String(repeating: "0", count: 40),
                          build: "test", xcode: "test", os: "test"),
            dataset: .init(id: "small", revision: 1, seed: 0), store: "Notes.store",
            expectedSnapshotDigest: digest.map { String(format: "%02x", $0) }.joined()))
        self.fixture = Report.Fixture(id: sealed.manifest.fixtureID, digest: sealed.digest)
        runner = TrialRunner(fixture: fixture, manifest: sealed.data, trustedDigest: sealed.digest,
                             workspaceRoot: workspaces)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// Runs each step in its own process on one fresh copy. Returns what each process could read.
    /// The runner checks afterwards that the sealed store is unchanged.
    func run(_ steps: String...) async throws -> [Snapshot] {
        try await runner.run { [root, probe] workspace in
            var snapshots: [Snapshot] = []
            for step in steps {
                let export = root.appendingPathComponent("\(UUID().uuidString).json")
                try await workspace.run(probe, arguments: step.split(separator: " ").map(String.init), environment: [
                    "MATRIX_ROOT": workspace.directory.deletingLastPathComponent().path, "MATRIX_EXPORT": export.path
                ], timeout: 60)
                snapshots.append(try SnapshotFile(contentsOf: export).snapshot)
            }
            return snapshots
        }
    }
}

@Suite(.timeLimit(.minutes(5))) struct UpgradeMatrixTests {
    /// The user skips V2, so both stages run in one launch.
    @Test func directUpgradeFromV1KeepsEverything() async throws {
        let expected = try expectedV2().addingPriority(.integer(1))
        let seen = try await Capture(version: 1, expecting: expectedV1).run("open 3", "open 3")
        #expect(seen.map { lines(expected, $0) } == [[], []])
    }

    @Test func upgradeFromV2KeepsEverything() async throws {
        let expected = try expectedV2().addingPriority(.integer(1))
        let seen = try await Capture(version: 2, expecting: expectedV2()).run("open 3", "open 3")
        #expect(seen.map { lines(expected, $0) } == [[], []])
    }

    @Test func sequentialUpgradeMatchesTheDirectOne() async throws {
        let capture = try Capture(version: 1, expecting: expectedV1)
        let sequential = try await capture.run("open 2", "open 2", "open 3", "open 3")
        let v2 = try expectedV2(), v3 = v2.addingPriority(.integer(1))
        #expect(zip([v2, v2, v3, v3], sequential).map(lines) == [[], [], [], []])

        let direct = try await capture.run("open 3")
        #expect(lines(direct[0], sequential[3]) == [])
    }

    @Test func editsMadeInV2SurviveTheNextUpgrade() async throws {
        let v2 = try expectedV2().edited(), v3 = v2.addingPriority(.integer(1))
        let seen = try await Capture(version: 1, expecting: expectedV1).run("edit 2", "open 2", "open 3", "open 3")
        #expect(zip([v2, v2, v3, v3], seen).map(lines) == [[], [], [], []])
    }

    /// Clearing a filled-in priority must last. A second backfill would bring it back.
    @Test func reopeningV3DoesNotRepeatTheBackfill() async throws {
        var expected = try expectedV2().addingPriority(.integer(1)).edited()
        for index in expected.records.indices
        where [RecordID("Note", 42), RecordID("Note", 46)].contains(expected.records[index].id) {
            expected.records[index].fields["priority"] = .null
        }
        let seen = try await Capture(version: 1, expecting: expectedV1).run("open 3", "edit 3", "open 3", "open 3")
        #expect(seen.dropFirst().map { lines(expected, $0) } == [[], [], []])
    }

    /// Nothing is migrated here, so no note has a priority. That tells this control apart from an upgrade.
    @Test func cleanInstallOfV3Works() async throws {
        let expected = try expectedV2().addingPriority(.null)
        let seen = try await Capture(version: 3, expecting: expected).run("open 3", "open 3")
        #expect(seen.map { lines(expected, $0) } == [[], []])
    }
}

@Suite(.timeLimit(.minutes(5))) struct MatrixControlTests {
    /// Every record and link survives this migration, so only comparing values can catch it.
    /// Note 44 had an empty title, which is what the wrong mapping leaves behind.
    @Test func forgottenRenameIsReportedForEachNoteItDamaged() async throws {
        let seen = try await Capture(version: 1, expecting: expectedV1).run("open broken", "open broken")
        let damage = [42, 43, 45].map { "field.changed: Note \($0).heading" }
        #expect(try seen.map { try lines(expectedV2(), $0) } == [damage, damage])
    }

    /// The report has to name the defect without giving away the titles it lost, and has to be the same
    /// when the same store is tested again.
    @Test func reportOfRealUpgradesNamesTheDefectAndCanBeReproduced() async throws {
        let capture = try Capture(version: 1, expecting: expectedV1)
        let v2 = try expectedV2()
        func run() async throws -> Report {
            var recorder = try RunRecorder(
                candidate: String(repeating: "0", count: 40),
                environment: Report.Environment(architecture: "test", os: "test", xcode: "test"),
                cases: ["correct", "broken"].map {
                    PlannedCase($0, fixture: capture.fixture, checks: ["migrated", "reopened"])
                })
            for (name, step) in [("correct", "open 2"), ("broken", "open broken")] {
                try recorder.record(name, await RunRecorder.result {
                    let seen = try await Stage.migrate.run { try await capture.run(step, step) }
                    return ["migrated": Snapshot.compare(expected: v2, observed: seen[0]),
                            "reopened": Snapshot.compare(expected: v2, observed: seen[1])]
                })
            }
            return try recorder.report()
        }

        let report = try await run()
        #expect(report.cases.map { "\($0.id): \($0.outcome.rawValue)" } == ["broken: data-regression", "correct: passed"])
        #expect(report.outcome.exitCode == 1)
        for check in report.cases[0].attempts[0].checks {
            #expect(check.findings.map { "\($0.code.rawValue) \($0.entity).\($0.property ?? "") \($0.count)" }
                    == ["field.changed Note.heading 3"])
        }
        #expect(!String(decoding: try report.data(), as: UTF8.self).contains("Caf"))
        #expect(try await run().data() == report.data())
    }

    /// A released schema describes stores that already exist, so changing one makes every test above
    /// meaningless. Add a new version instead of updating a digest.
    @Test(arguments: [
        ("V1.swift", "e452e1d152830b950a0850d74cd4e86d4be59f4d4b749c7503d4dc71ad62d0ba"),
        ("V2.swift", "00d180179ff7a1d51512826ff34845d838669898761ab31ef6b52f007986a3db")
    ])
    func releasedSchemasAreFrozen(file: String, digest: String) throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/ThreeVersions").appendingPathComponent(file)
        let actual = SHA256.hash(data: try Data(contentsOf: source)).map { String(format: "%02x", $0) }.joined()
        #expect(actual == digest)
    }
}
#endif
