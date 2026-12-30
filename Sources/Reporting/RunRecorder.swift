import FixtureKit
import InvariantKit

/// A case that has to be run, and what each of its trials has to check.
public struct PlannedCase: Sendable {
    public let id: String
    public let fixture: Report.Fixture
    public let checks: [String]

    /// - Parameters:
    ///   - id: Lowercase letters, digits, dots and hyphens, such as `v1-to-v3`. The same goes for `checks`.
    ///   - checks: At least one, such as `migrated` and `reopened`.
    public init(_ id: String, fixture: Report.Fixture, checks: [String]) {
        self.id = id
        self.fixture = fixture
        self.checks = checks
    }
}

/// Collects the results of a run whose cases were all named beforehand, so that one that never ran shows.
public struct RunRecorder: Sendable {
    /// The differences that each check found, or the error that ended the trial.
    public typealias TrialResult = Result<[String: [Difference]], any Error>

    private let candidate: String
    private let environment: Report.Environment
    private let cases: [PlannedCase]
    private var attempts: [String: [Report.Attempt]] = [:]

    /// - Parameter candidate: The full commit hash of the app under test.
    public init(candidate: String, environment: Report.Environment, cases: [PlannedCase]) throws {
        self.candidate = candidate
        self.environment = environment
        self.cases = cases
        // Finds unusable names before any trial has run.
        _ = try report()
    }

    /// Adds the result of one trial.
    /// Recording a case again adds an attempt. The case is as bad as its worst attempt.
    public mutating func record(_ id: String, _ result: TrialResult) throws {
        guard let planned = cases.first(where: { $0.id == id }) else { throw ReportError.unknownCase(id) }
        let attempt: Report.Attempt
        switch result {
        case .success(let checks):
            if let unplanned = checks.keys.sorted().first(where: { !planned.checks.contains($0) }) {
                throw ReportError.unplannedCheck(unplanned)
            }
            attempt = try Report.Attempt(
                stage: nil, failures: checks.count < planned.checks.count ? [.missingCheck] : [],
                checks: checks.map { try Report.Check(name: $0.key, differences: $0.value) })
        case .failure(let error):
            attempt = try Report.Attempt(stage: .failed(in: error), failures: FailureCode.codes(for: error), checks: [])
        }
        attempts[id, default: []].append(attempt)
    }

    /// Runs one trial and returns how it ended, ready for `record`.
    public static func result(of trial: @Sendable () async throws -> [String: [Difference]]) async -> TrialResult {
        do { return .success(try await trial()) } catch { return .failure(error) }
    }

    /// The report so far. A case without a result makes it `incomplete`, and so does a run without cases.
    public func report() throws -> Report {
        try Report(candidate: candidate, environment: environment, cases: cases.map {
            try Report.Case(id: $0.id, fixture: $0.fixture, plannedChecks: $0.checks, attempts: attempts[$0.id] ?? [])
        })
    }
}
