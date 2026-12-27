import FixtureKit
import Foundation

/// One verified, writable copy of a fixture. It exists only while its migration runs.
public struct TrialWorkspace: Sendable {
    public let id: UUID
    /// The copied fixture directory. It keeps the name of the original.
    public let directory: URL
    /// The main store inside `directory`.
    public let store: URL

    /// Runs a child process inside the copy and waits until it has exited.
    ///
    /// Cancelling the task or reaching `timeout` kills the child. The child inherits no environment
    /// beyond `environment`, and its output is discarded because it could contain record values.
    /// It must not leave its own background processes behind, because those are not tracked.
    public func run(_ executable: URL, arguments: [String] = [], environment: [String: String] = [:],
                    timeout: TimeInterval) async throws {
        try await ChildProcess().run(executable, arguments: arguments, environment: environment,
                                     in: directory, timeout: timeout)
    }
}
