import FixtureKit
import TrialRunner

/// Why a trial ended without a comparison. The raw values are part of the report format.
///
/// A code never says which file or value was involved. The error itself has that detail.
public enum FailureCode: String, Codable, CaseIterable, Sendable {
    case directoryNotEmpty = "fixture.directory-not-empty"
    case invalidWriterTimeout = "fixture.invalid-timeout"
    case writerFailed = "fixture.writer-failed"
    case writerCrashed = "fixture.writer-crashed"
    case writerTimedOut = "fixture.writer-timed-out"
    case writerStillOpen = "fixture.writer-still-open"
    case changedDuringCapture = "fixture.changed-during-capture"
    case untrustedManifest = "fixture.untrusted-manifest"
    case malformedManifest = "fixture.malformed-manifest"
    case unsupportedFormat = "fixture.unsupported-format"
    case invalidField = "fixture.invalid-field"
    case manifestInsideFixture = "fixture.manifest-inside-fixture"
    case manifestExists = "fixture.manifest-exists"
    case unsafePath = "fixture.unsafe-path"
    case linkedEntry = "fixture.linked-entry"
    case specialEntry = "fixture.special-entry"
    case collidingPaths = "fixture.colliding-paths"
    case unreadable = "fixture.unreadable"
    case limitExceeded = "fixture.limit-exceeded"
    case inventoryMismatch = "fixture.inventory-mismatch"

    case destinationUnavailable = "trial.destination-unavailable"
    case destinationInsideFixture = "trial.destination-inside-fixture"
    case copyFailed = "trial.copy-failed"
    case copyRejected = "trial.copy-rejected"
    case invalidTimeout = "trial.invalid-timeout"
    case childNotLaunched = "trial.child-not-launched"
    case childFailed = "trial.child-failed"
    case childCrashed = "trial.child-crashed"
    case childTimedOut = "trial.child-timed-out"
    case fixtureChanged = "trial.fixture-changed"
    case workspaceNotRemoved = "trial.workspace-not-removed"

    /// An error of the app's own. Its description could hold record values, so it is left out.
    case migrationFailed = "migration.failed"
    case cancelled = "run.cancelled"
    /// The trial finished without doing every planned check.
    case missingCheck = "run.missing-check"

    public var outcome: Outcome {
        switch self {
        case .untrustedManifest, .unsafePath, .linkedEntry, .specialEntry, .inventoryMismatch,
             .destinationInsideFixture, .fixtureChanged:
            .integrityViolation
        case .childFailed, .migrationFailed:
            .migrationFailure
        case .writerCrashed, .childCrashed:
            .crash
        case .writerTimedOut, .childTimedOut:
            .timeout
        case .writerFailed, .unreadable, .destinationUnavailable, .copyFailed, .copyRejected, .childNotLaunched,
             .workspaceNotRemoved:
            .infrastructure
        case .directoryNotEmpty, .invalidWriterTimeout, .writerStillOpen, .changedDuringCapture, .malformedManifest,
             .unsupportedFormat, .invalidField, .manifestInsideFixture, .manifestExists, .collidingPaths,
             .limitExceeded, .invalidTimeout:
            .invalidInput
        case .cancelled, .missingCheck:
            .incomplete
        }
    }

    /// Every code that describes `error`, starting with the error itself. When cleaning up also failed,
    /// that must not hide what the migration did.
    static func codes(for error: any Error) -> [FailureCode] {
        switch error {
        case let error as StageError: codes(for: error.underlying)
        case let error as FixtureError: [code(for: error)]
        case let error as TrialError: codes(for: error)
        case is CancellationError: [.cancelled]
        default: [.migrationFailed]
        }
    }

    private static func codes(for error: TrialError) -> [FailureCode] {
        switch error {
        case .destinationUnavailable: [.destinationUnavailable]
        case .destinationInsideFixture: [.destinationInsideFixture]
        case .copyFailed: [.copyFailed]
        case .copyRejected: [.copyRejected]
        case .invalidTimeout: [.invalidTimeout]
        case .childNotLaunched: [.childNotLaunched]
        case .childFailed: [.childFailed]
        case .childCrashed: [.childCrashed]
        case .childTimedOut: [.childTimedOut]
        case .fixtureChanged(_, let cause): [.fixtureChanged] + (cause.map(codes) ?? [])
        case .workspaceNotRemoved(let cause): [.workspaceNotRemoved] + (cause.map(codes) ?? [])
        }
    }

    private static func code(for error: FixtureError) -> FailureCode {
        switch error {
        case .directoryNotEmpty: .directoryNotEmpty
        case .invalidTimeout: .invalidWriterTimeout
        case .writerFailed: .writerFailed
        case .writerCrashed: .writerCrashed
        case .writerTimedOut: .writerTimedOut
        case .writerStillOpen: .writerStillOpen
        case .changedDuringCapture: .changedDuringCapture
        case .untrustedManifest: .untrustedManifest
        case .malformedManifest: .malformedManifest
        case .unsupportedFormat: .unsupportedFormat
        case .invalidField: .invalidField
        case .manifestInsideFixture: .manifestInsideFixture
        case .manifestExists: .manifestExists
        case .unsafePath: .unsafePath
        case .linkedEntry: .linkedEntry
        case .specialEntry: .specialEntry
        case .collidingPaths: .collidingPaths
        case .unreadable: .unreadable
        case .limitExceeded: .limitExceeded
        case .inventoryMismatch: .inventoryMismatch
        }
    }
}

extension Stage {
    /// The stage recorded in `error`, also when cleanup failed afterwards.
    static func failed(in error: any Error) -> Stage? {
        switch error {
        case let error as StageError: error.stage
        case TrialError.fixtureChanged(_, let cause?), TrialError.workspaceNotRemoved(let cause?): failed(in: cause)
        default: nil
        }
    }
}
