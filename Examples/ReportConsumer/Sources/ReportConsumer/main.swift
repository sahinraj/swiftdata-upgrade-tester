import FixtureKit
import Foundation
import InvariantKit
import Reporting
import TrialRunner

// Runs four small trials and writes a report. Shell commands stand in for the app, so this shows the format
// and needs no SwiftData store. The commit and environment are fixed, which makes every run's report the same.
//
//     swift run --package-path Examples/ReportConsumer ReportConsumer <new report file>

guard CommandLine.arguments.count == 2 else {
    print("usage: ReportConsumer <new report file>")
    exit(2)
}
let shell = URL(fileURLWithPath: "/bin/sh")
let work = FileManager.default.temporaryDirectory.appendingPathComponent("Consumer-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: work) }
let baseline = work.appendingPathComponent("baseline")
try FileManager.default.createDirectory(at: baseline, withIntermediateDirectories: true)

// Seal what an old version of the app wrote.
let writer = try Fixture.runWriter(shell, arguments: ["-c", "printf First > Notes.store"], in: baseline, timeout: 30)
let sealed = try Fixture.seal(writer, as: FixtureDescription(
    fixtureID: "example-1.0-small-r1", origin: "synthetic", schemaVersion: "1.0.0",
    writer: .init(tag: "example", commit: String(repeating: "0", count: 40),
                  build: "example", xcode: "example", os: "example"),
    dataset: .init(id: "small", revision: 1, seed: 0), store: "Notes.store",
    expectedSnapshotDigest: String(repeating: "0", count: 64)))
let trials = TrialRunner(fixture: baseline, manifest: sealed.data, trustedDigest: sealed.digest, workspaceRoot: work)

/// Runs a "migration" on a fresh copy, then compares the note's title with what version 1 wrote.
@Sendable func upgrade(_ command: String, timeout: TimeInterval = 30) async throws -> [String: [Difference]] {
    func snapshot(_ title: String) -> Snapshot {
        Snapshot([LogicalRecord(RecordID("Note", 42), fields: ["title": .text(title)])])
    }
    let title = try await trials.run { workspace in
        try await Stage.migrate.run {
            try await workspace.run(shell, arguments: ["-c", command], timeout: timeout)
        }
        return try String(contentsOf: workspace.store, encoding: .utf8)
    }
    return ["title": Snapshot.compare(expected: snapshot("First"), observed: snapshot(title))]
}

let fixture = Report.Fixture(id: sealed.manifest.fixtureID, digest: sealed.digest)
var recorder = try RunRecorder(
    candidate: String(repeating: "0", count: 40),
    environment: Report.Environment(architecture: "example", os: "example", xcode: "example"),
    cases: ["clean", "damaging", "crashing", "hanging"].map { PlannedCase($0, fixture: fixture, checks: ["title"]) })
try recorder.record("clean", await RunRecorder.result { try await upgrade("true") })
try recorder.record("damaging", await RunRecorder.result { try await upgrade("printf Lost > Notes.store") })
try recorder.record("crashing", await RunRecorder.result { try await upgrade("kill -SEGV $$") })
try recorder.record("hanging", await RunRecorder.result { try await upgrade("exec sleep 60", timeout: 1) })

let report = try recorder.report()
try report.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print(report.summary)
