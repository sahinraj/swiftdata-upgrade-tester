import Foundation

/// Runs a developer tool with a minimal environment, so personal Git settings and variables set by an
/// enclosing build cannot change what is captured.
enum Tool {
    /// Returns what the tool printed, without surrounding whitespace. Its errors go to standard error.
    @discardableResult
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 60) throws -> String {
        let name = (path as NSString).lastPathComponent
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("Tool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        try Data().write(to: output, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }

        let inherited = ProcessInfo.processInfo.environment
        var environment = inherited.filter { ["HOME", "TMPDIR", "DEVELOPER_DIR"].contains($0.key) }
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_TERMINAL_PROMPT"] = "0"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { throw CaptureError.toolFailed(name) }
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            process.waitUntilExit()
            throw CaptureError.toolFailed(name)
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw CaptureError.toolFailed(name)
        }
        return String(decoding: try Data(contentsOf: output), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    static func git(_ arguments: String..., in directory: URL) throws -> String {
        try run("/usr/bin/git", ["-C", directory.path] + arguments)
    }
}
