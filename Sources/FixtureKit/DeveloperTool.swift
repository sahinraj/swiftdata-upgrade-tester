import Foundation

/// Runs developer tools such as Git, Swift and simctl with a minimal environment, so that variables set by
/// an enclosing build cannot change what they do.
package enum DeveloperTool {
    package enum Failure: Error, Equatable {
        case failed(String)
        /// `leftRunning` lists processes the tool started that could not be stopped safely.
        case timedOut(String, leftRunning: [Int32])
        /// The tool ended by itself but left these processes running, so its result is not used.
        case leftProcesses(String, [Int32])
    }

    /// Returns what the tool printed, without surrounding whitespace. Its errors go to standard error.
    ///
    /// A tool that runs too long is asked to stop and killed two seconds later. However it ends, what remains
    /// of its process group is killed too.
    ///
    /// Processes the tool moved to other groups are not signalled, because their identifiers could belong to
    /// something else by then. Compilers started by SwiftPM are an example. SwiftPM stops them itself when it
    /// is asked to stop, but not when it is killed. Any that remain are named in the error, so that a person
    /// can check and stop them. A process that starts a session of its own is not noticed at all.
    @discardableResult
    package static func run(_ path: String, _ arguments: [String], environment additions: [String: String] = [:],
                            timeout: TimeInterval = 60) throws -> String {
        let name = (path as NSString).lastPathComponent
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("Tool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        try Data().write(to: output, options: .withoutOverwriting)

        var environment = ProcessInfo.processInfo.environment
            .filter { ["HOME", "TMPDIR", "DEVELOPER_DIR"].contains($0.key) }
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        environment.merge(additions) { $1 }

        guard let process = try? SupervisedProcess(
            launching: URL(fileURLWithPath: path), arguments: arguments, environment: environment,
            in: FileManager.default.temporaryDirectory, mode: .tool(output: output)
        ) else { throw Failure.failed(name) }
        let timedOut = DispatchSemaphore(value: 0)
        process.schedule(after: timeout) { [weak process] in
            process?.send(SIGTERM) { timedOut.signal() }
        }
        process.schedule(after: timeout + 2) { [weak process] in process?.send(SIGKILL) }
        let exit = process.wait()

        guard timedOut.wait(timeout: .now()) == .timedOut else {
            throw Failure.timedOut(name, leftRunning: process.leftRunning)
        }
        guard process.leftRunning.isEmpty else { throw Failure.leftProcesses(name, process.leftRunning) }
        guard exit == .status(0) else { throw Failure.failed(name) }
        return String(decoding: try Data(contentsOf: output), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
