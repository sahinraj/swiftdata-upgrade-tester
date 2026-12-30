/// How a trial, a case or a whole run ended. The raw values are part of the report format.
///
/// The most serious comes first, and a run is as bad as its worst case. What a trial found out about the
/// app outranks what kept another trial from running.
public enum Outcome: String, Codable, CaseIterable, Sendable {
    /// The sealed fixture changed, or something reached outside the trial. Nothing from this run can be trusted.
    case integrityViolation = "integrity-violation"
    /// The migration finished, but the data is not what was expected.
    case dataRegression = "data-regression"
    /// Opening, migrating, saving or reopening the store failed.
    case migrationFailure = "migration-failure"
    case crash
    case timeout
    /// The trial could not be run or cleaned up. This says nothing about the migration.
    case infrastructure
    /// The fixture or the expectation cannot be used.
    case invalidInput = "invalid-input"
    /// Something planned was not run, or nothing was planned.
    case incomplete
    case passed

    /// What a command line tool should exit with. Crashes, timeouts and infrastructure problems share a code.
    public var exitCode: Int32 {
        switch self {
        case .passed: 0
        case .dataRegression: 1
        case .invalidInput: 2
        case .migrationFailure: 3
        case .crash, .timeout, .infrastructure: 4
        case .integrityViolation: 5
        case .incomplete: 6
        }
    }

    static func worst(of outcomes: [Outcome]) -> Outcome {
        allCases.first(where: outcomes.contains) ?? .passed
    }
}

/// The step of a trial that failed.
public enum Stage: String, Codable, Sendable {
    case open, migrate, save, reopen, compare

    /// Runs one step, so that a report can say where a trial failed. In nested steps, the inner one counts.
    public func run<Success: Sendable>(_ step: @Sendable () async throws -> Success) async throws -> Success {
        do {
            return try await step()
        } catch let error as StageError {
            throw error
        } catch {
            throw StageError(stage: self, underlying: error)
        }
    }
}

public struct StageError: Error {
    public let stage: Stage
    public let underlying: any Error
}
