enum SimulatorError: Error, Equatable {
    /// Xcode has no installed iOS runtime that can run what its SDK builds.
    case noUsableRuntime
    /// simctl answered with something other than what was asked for.
    case unexpectedOutput(String)
    /// The app launched and reported this error.
    case appFailed(String)
    /// The app launched but reported nothing in time. It could be terminated only if it was still running.
    case appDidNotReport(terminated: Bool)
    /// The simulator could not be deleted and may still be running. Its device set was kept at this path.
    case notDeleted(set: String, trialError: String?)
}
