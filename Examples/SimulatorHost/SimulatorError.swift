enum SimulatorError: Error, Equatable {
    /// Xcode has no installed iOS runtime that can run what its SDK builds.
    case noUsableRuntime
    /// simctl answered with something other than what was asked for.
    case unexpectedOutput(String)
    /// The app launched and reported this error.
    case appFailed(String)
    /// The app launched but reported nothing in time.
    case appDidNotReport
}
