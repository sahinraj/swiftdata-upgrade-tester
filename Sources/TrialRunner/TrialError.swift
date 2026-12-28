import FixtureKit

/// Why a trial did not produce a result. Cases never carry absolute paths, child output or record values.
///
/// A fixture that is rejected before anything is copied throws `FixtureError` unchanged. An error thrown
/// by the migration, including `CancellationError`, also passes through unchanged.
public enum TrialError: Error, Sendable {
    // Workspace
    case destinationUnavailable
    case destinationInsideFixture
    case copyFailed
    case copyRejected(FixtureError)

    // Child process
    case invalidTimeout
    case childNotLaunched
    case childFailed(status: Int32)
    case childCrashed(signal: Int32)
    case childTimedOut

    // After the migration. Both replace the migration's own result, which is kept when it was an error.
    /// The original no longer matches its seal. Discard every result from it and quarantine it.
    case fixtureChanged(FixtureError, migrationError: (any Error)?)
    case workspaceNotRemoved(migrationError: (any Error)?)
}
