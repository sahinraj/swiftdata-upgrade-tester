import Foundation

/// A single supervised child. Whatever ends the wait, the child has exited by the time `run` returns.
final class ChildProcess: @unchecked Sendable {
    private enum Stop { case cancelled, timedOut }

    // `lock` guards these because cancellation, the timer and the exit arrive on different threads.
    private let lock = NSLock()
    private var identifier: pid_t?
    private var exited = false
    private var stop: Stop?

    func run(_ executable: URL, arguments: [String], environment: [String: String],
             in directory: URL, timeout: TimeInterval) async throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let (reason, status) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { process in
                    self.finished()
                    continuation.resume(returning: (process.terminationReason, process.terminationStatus))
                }
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: TrialError.childNotLaunched)
                    return
                }
                started(process.processIdentifier)
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { self.kill(for: .timedOut) }
            }
        } onCancel: {
            kill(for: .cancelled)
        }

        switch lock.withLock({ stop }) {
        case .cancelled: throw CancellationError()
        case .timedOut: throw TrialError.childTimedOut
        case nil: break
        }
        guard reason == .exit else { throw TrialError.childCrashed(signal: status) }
        guard status == 0 else { throw TrialError.childFailed(status: status) }
    }

    private func started(_ identifier: pid_t) {
        lock.withLock {
            self.identifier = identifier
            // Cancellation can arrive before there is a process to kill.
            if stop != nil { killIfRunning() }
        }
    }

    private func finished() {
        lock.withLock { exited = true }
    }

    /// Uses SIGKILL because the store being abandoned is a disposable copy.
    private func kill(for reason: Stop) {
        lock.withLock {
            guard !exited, stop == nil else { return }
            stop = reason
            killIfRunning()
        }
    }

    private func killIfRunning() {
        guard let identifier, !exited else { return }
        _ = Foundation.kill(identifier, SIGKILL)
    }
}
