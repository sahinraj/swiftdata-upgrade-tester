import FixtureKit
import Foundation
import InvariantKit
import Testing
import TrialRunner
@testable import Reporting

private let commit = String(repeating: "a", count: 40)
private let environment = Report.Environment(architecture: "x86_64", os: "macOS 15.5", xcode: "Xcode 16.4")
private let fixture = Report.Fixture(id: "notes-1.0-small-r1", digest: String(repeating: "b", count: 64))

private func recorder(_ cases: [String] = ["upgrade"], checks: [String] = ["migrated"]) throws -> RunRecorder {
    try RunRecorder(candidate: commit, environment: environment,
                    cases: cases.map { PlannedCase($0, fixture: fixture, checks: checks) })
}

/// The report of a run with one case that ended with `error`.
private func report(of error: any Error) throws -> Report {
    var recorder = try recorder()
    try recorder.record("upgrade", .failure(error))
    return try recorder.report()
}

private func note(_ key: Int, _ title: String) -> LogicalRecord {
    LogicalRecord(RecordID("Note", key), fields: ["title": .text(title)])
}

private let changedTitle = Snapshot.compare(expected: Snapshot([note(42, "First")]),
                                            observed: Snapshot([note(42, "Secret")]), revealingValues: true)

private struct AppError: Error { let path = "/Users/someone/Notes.store" }

@Suite struct OutcomeTests {
    @Test func exitCodesFollowThePlan() {
        let codes = Outcome.allCases.map { "\($0.rawValue) \($0.exitCode)" }
        #expect(codes == ["integrity-violation 5", "data-regression 1", "migration-failure 3", "crash 4", "timeout 4",
                          "infrastructure 4", "invalid-input 2", "incomplete 6", "passed 0"])
    }

    @Test(arguments: [
        (TrialError.childCrashed(signal: 11), Outcome.crash, "trial.child-crashed"),
        (TrialError.childTimedOut, .timeout, "trial.child-timed-out"),
        (TrialError.childFailed(status: 1), .migrationFailure, "trial.child-failed"),
        (TrialError.childNotLaunched, .infrastructure, "trial.child-not-launched"),
        (TrialError.destinationInsideFixture, .integrityViolation, "trial.destination-inside-fixture"),
        (FixtureError.unsupportedFormat(2), .invalidInput, "fixture.unsupported-format"),
        (FixtureError.inventoryMismatch([.changed("Notes.store")]), .integrityViolation, "fixture.inventory-mismatch"),
        (FixtureError.untrustedManifest, .integrityViolation, "fixture.untrusted-manifest"),
        (CancellationError(), .incomplete, "run.cancelled"),
        (AppError(), .migrationFailure, "migration.failed")
    ] as [(any Error, Outcome, String)])
    func eachKindOfFailureHasItsOwnOutcome(error: any Error, outcome: Outcome, code: String) throws {
        let report = try report(of: error)
        #expect(report.outcome == outcome)
        #expect(report.cases[0].attempts[0].failures.map(\.rawValue) == [code])
    }

    /// A problem while cleaning up must not hide the crash that came before it.
    @Test func cleanupFailureKeepsTheMigrationsOwnResult() throws {
        let crash = StageError(stage: .reopen, underlying: TrialError.childCrashed(signal: 11))
        let dirty = try report(of: TrialError.workspaceNotRemoved(migrationError: crash))
        #expect(dirty.outcome == .crash)
        #expect(dirty.cases[0].attempts[0].stage == .reopen)
        #expect(dirty.cases[0].attempts[0].failures == [.workspaceNotRemoved, .childCrashed])
        #expect(try report(of: TrialError.workspaceNotRemoved(migrationError: nil)).outcome == .infrastructure)

        let changed = try report(of: TrialError.fixtureChanged(.unreadable("."), migrationError: crash))
        #expect(changed.outcome == .integrityViolation)
        #expect(changed.cases[0].attempts[0].failures == [.fixtureChanged, .childCrashed])
    }

    @Test func innermostStageIsReported() async throws {
        var recorder = try recorder()
        try recorder.record("upgrade", await RunRecorder.result {
            try await Stage.migrate.run { try await Stage.save.run { throw AppError() } }
        })
        #expect(try recorder.report().cases[0].attempts[0].stage == .save)
    }

    /// The expected data was wrong, so this says nothing about the app.
    @Test func mistakeInTheExpectationIsInvalidInput() throws {
        let twice = Snapshot([note(42, "First"), note(42, "First")])
        var recorder = try recorder()
        try recorder.record("upgrade", .success([
            "migrated": Snapshot.compare(expected: twice, observed: Snapshot([note(42, "First")]))
        ]))
        #expect(try recorder.report().outcome == .invalidInput)
    }
}

@Suite struct CompletenessTests {
    @Test func runWithoutCasesIsIncomplete() throws {
        let report = try recorder([]).report()
        #expect(report.outcome == .incomplete)
        #expect(report.outcome.exitCode == 6)
    }

    @Test func caseThatNeverRanIsIncomplete() throws {
        var recorder = try recorder(["first", "second"])
        try recorder.record("first", .success(["migrated": []]))
        let report = try recorder.report()
        #expect(report.cases.map(\.outcome) == [.passed, .incomplete])
        #expect(report.outcome == .incomplete)
    }

    @Test func skippedCheckIsIncomplete() throws {
        var recorder = try recorder(checks: ["migrated", "reopened"])
        try recorder.record("upgrade", .success(["migrated": []]))
        let report = try recorder.report()
        #expect(report.outcome == .incomplete)
        #expect(report.cases[0].attempts[0].failures == [.missingCheck])
    }

    @Test func caseThatChecksNothingIsRefused() {
        #expect(throws: ReportError.invalidField("plannedChecks")) { try recorder(checks: []) }
    }

    @Test func unplannedResultsAreRefused() throws {
        var recorder = try recorder()
        #expect(throws: ReportError.unknownCase("other")) { try recorder.record("other", .success([:])) }
        #expect(throws: ReportError.unplannedCheck("other")) {
            try recorder.record("upgrade", .success(["migrated": [], "other": []]))
        }
        #expect(try recorder.report().cases[0].attempts == [])
    }

    @Test func retryDoesNotEraseATimeout() throws {
        var recorder = try recorder()
        try recorder.record("upgrade", .failure(TrialError.childTimedOut))
        try recorder.record("upgrade", .success(["migrated": []]))
        let report = try recorder.report()
        #expect(report.cases[0].attempts.map(\.outcome) == [.timeout, .passed])
        #expect(report.outcome == .timeout)
    }

    @Test func passingRunPasses() throws {
        var recorder = try recorder()
        try recorder.record("upgrade", .success(["migrated": []]))
        #expect(try recorder.report().outcome == .passed)
    }
}

@Suite struct RedactionTests {
    @Test func pathsKeysAndValuesAreLeftOut() throws {
        let secret = LogicalRecord(RecordID("/Users/someone", "key-7"), fields: ["my title": .text("Secret")])
        var recorder = try recorder(["differs", "fails"])
        try recorder.record("differs", .success([
            "migrated": changedTitle + Snapshot.compare(expected: Snapshot([secret]), observed: Snapshot([]))
        ]))
        try recorder.record("fails", .failure(AppError()))
        let report = try recorder.report()
        #expect(report.cases[0].attempts[0].checks[0].findings == [
            Report.Finding(code: "field.changed", entity: "Note", property: "title", count: 1),
            Report.Finding(code: "record.missing", entity: "redacted", property: nil, count: 1)
        ])
        for text in [String(decoding: try report.data(), as: UTF8.self), report.summary] {
            for hidden in ["Secret", "First", "someone", "42", "key-7", "AppError"] {
                #expect(!text.contains(hidden), "\(hidden) is in \(text)")
            }
        }
    }

    @Test func similarFindingsAreCounted() throws {
        let keys = [42, 43, 44]
        let lost = Snapshot.compare(expected: Snapshot(keys.map { note($0, "First") }),
                                    observed: Snapshot(keys.map { note($0, "") }))
        #expect(Report.Check(name: "migrated", differences: lost).findings == [
            Report.Finding(code: "field.changed", entity: "Note", property: "title", count: 3)
        ])
    }

    @Test(arguments: ["/Users/someone", "~someone", "", "two\nlines", "a | b"])
    func environmentCannotHoldAPath(text: String) {
        #expect(throws: ReportError.invalidField("environment.xcode")) {
            try RunRecorder(candidate: commit, environment: .init(architecture: "arm64", os: "macOS 15", xcode: text),
                            cases: [])
        }
    }

    @Test func candidateMustBeAFullCommit() {
        #expect(throws: ReportError.invalidField("candidate")) {
            try RunRecorder(candidate: "main", environment: environment, cases: [])
        }
    }
}

@Suite struct ReportFileTests {
    private func sample() throws -> Report {
        var recorder = try recorder(["b", "a"], checks: ["migrated", "reopened"])
        try recorder.record("a", .success(["reopened": changedTitle, "migrated": []]))
        try recorder.record("b", .failure(StageError(stage: .open, underlying: TrialError.childCrashed(signal: 11))))
        return try recorder.report()
    }

    @Test func orderOfTrialsDoesNotMatter() throws {
        var other = try recorder(["a", "b"], checks: ["reopened", "migrated"])
        try other.record("b", .failure(StageError(stage: .open, underlying: TrialError.childCrashed(signal: 6))))
        try other.record("a", .success(["migrated": [], "reopened": changedTitle]))
        #expect(try other.report().data() == sample().data())
    }

    @Test func reportSurvivesARoundTrip() throws {
        let report = try sample()
        #expect(try Report(reading: report.data()) == report)
    }

    @Test(arguments: [
        ("\"outcome\":\"crash\"", "\"outcome\":\"passed\""),
        ("\"count\":1", "\"count\":0"),
        ("\"count\":1", "\"count\":1,\"value\":\"Secret\""),
        ("trial.child-crashed", "trial.unknown"),
        ("\"entity\":\"Note\"", "\"entity\":\"/Users/someone\""),
        ("\"format\":1", "\"format\": 1")
    ])
    func alteredReportIsRefused(original: String, replacement: String) throws {
        let text = String(decoding: try sample().data(), as: UTF8.self)
        let altered = text.replacingOccurrences(of: original, with: replacement)
        try #require(altered != text)
        #expect(throws: ReportError.malformedReport) { try Report(reading: Data(altered.utf8)) }
    }

    /// Someone could empty a failed run's list of cases and call it a pass.
    @Test func emptyRunCannotClaimToPass() throws {
        let text = String(decoding: try recorder([]).report().data(), as: UTF8.self)
        let altered = text.replacingOccurrences(of: "incomplete", with: "passed")
        try #require(altered != text)
        #expect(throws: ReportError.malformedReport) { try Report(reading: Data(altered.utf8)) }
    }

    @Test func newerFormatIsNamed() {
        #expect(throws: ReportError.unsupportedFormat(2)) { try Report(reading: Data("{\"format\":2}".utf8)) }
    }

    @Test func existingReportIsNeverReplaced() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Report-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("report.json")
        let report = try sample()
        try report.write(to: file)
        #expect(throws: ReportError.reportExists) { try recorder([]).report().write(to: file) }
        #expect(try Data(contentsOf: file) == report.data())
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["report.json"])
    }

    @Test func summaryNamesEachProblem() throws {
        #expect(try sample().summary == """
            # Upgrade report: data-regression

            Commit `\(commit)` on macOS 15.5 (x86_64), Xcode 16.4.

            | Case | Outcome | Details |
            | --- | --- | --- |
            | a | data-regression | reopened: field.changed Note.title ×1 |
            | b | crash | trial.child-crashed (open) |

            """)
    }
}
