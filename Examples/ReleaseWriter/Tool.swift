import FixtureKit
import Foundation

/// Runs a developer tool without personal Git settings. See `DeveloperTool` for how it is stopped and which
/// leftover processes are only reported.
enum Tool {
    @discardableResult
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 60) throws -> String {
        do {
            return try DeveloperTool.run(path, arguments, environment: [
                "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0"
            ], timeout: timeout)
        } catch DeveloperTool.Failure.failed(let name) {
            throw CaptureError.toolFailed(name)
        } catch DeveloperTool.Failure.timedOut(let name, let leftRunning) {
            throw CaptureError.toolTimedOut(name, leftRunning: leftRunning)
        } catch DeveloperTool.Failure.leftProcesses(let name, let processes) {
            throw CaptureError.toolLeftProcesses(name, processes)
        }
    }

    @discardableResult
    static func git(_ arguments: String..., in directory: URL) throws -> String {
        try run("/usr/bin/git", ["-C", directory.path] + arguments)
    }
}
