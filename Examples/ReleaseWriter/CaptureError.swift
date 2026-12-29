/// Why a release could not be captured, or why an archive was refused.
enum CaptureError: Error, Equatable {
    // Capture
    case notATag(String)
    /// The tag pointed somewhere else by the time its source was fetched.
    case tagMoved(String)
    case buildFailed
    /// The old build did not store the data that was specified for it.
    case unexpectedData
    /// Stores must never be committed, so they are not written inside a Git working tree.
    case destinationInsideGit
    case destinationExists
    case toolFailed(String)
    case toolTimedOut(String)

    // Replay
    /// The archive is genuine but comes from another release. Names the field that differs.
    case mismatchedProvenance(String)
    case expectedDataChanged
}
