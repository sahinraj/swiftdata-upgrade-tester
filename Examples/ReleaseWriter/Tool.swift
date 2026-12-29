import FixtureKit
import Foundation

/// Runs a developer tool with a minimal environment, so personal Git settings and variables set by an
/// enclosing build cannot change what is captured.
enum Tool {
    /// Returns what the tool printed, without surrounding whitespace. Its errors go to standard error.
    ///
    /// A tool that runs too long is asked to stop and killed two seconds later. Either way, and also when it
    /// succeeds, nothing it started is still running when this returns or throws.
    @discardableResult
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 60) throws -> String {
        let name = (path as NSString).lastPathComponent
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("Tool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        try Data().write(to: output, options: .withoutOverwriting)

        let inherited = ProcessInfo.processInfo.environment
        var environment = inherited.filter { ["HOME", "TMPDIR", "DEVELOPER_DIR"].contains($0.key) }
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_TERMINAL_PROMPT"] = "0"

        guard let process = try? SupervisedProcess(
            launching: URL(fileURLWithPath: path), arguments: arguments, environment: environment,
            in: FileManager.default.temporaryDirectory, mode: .tool(output: output)
        ) else { throw CaptureError.toolFailed(name) }
        let timedOut = DispatchSemaphore(value: 0)
        process.schedule(after: timeout) { [weak process] in
            process?.send(SIGTERM) { timedOut.signal() }
        }
        process.schedule(after: timeout + 2) { [weak process] in process?.send(SIGKILL) }
        let exit = process.wait()

        guard timedOut.wait(timeout: .now()) == .timedOut else { throw CaptureError.toolTimedOut(name) }
        guard exit == .status(0) else { throw CaptureError.toolFailed(name) }
        return String(decoding: try Data(contentsOf: output), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    static func git(_ arguments: String..., in directory: URL) throws -> String {
        try run("/usr/bin/git", ["-C", directory.path] + arguments)
    }
}
