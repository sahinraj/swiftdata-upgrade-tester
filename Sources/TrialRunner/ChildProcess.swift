import FixtureKit
import Foundation

/// A single supervised child. Whatever ends the wait, the child has exited by the time `run` returns.
final class ChildProcess: @unchecked Sendable {
    private enum Stop { case cancelled, timedOut }

    // `lock` guards these because cancellation, the timer and the exit arrive on different threads.
    private let lock = NSLock()
    private var process: SupervisedProcess?
    private var stop: Stop?

    func run(_ executable: URL, arguments: [String], environment: [String: String],
             in directory: URL, timeout: TimeInterval) async throws {
        guard SupervisedProcess.isValid(timeout: timeout) else { throw TrialError.invalidTimeout }
        let exit = try await withTaskCancellationHandler {
            guard let process = try? SupervisedProcess(launching: executable, arguments: arguments,
                                                       environment: environment, in: directory) else {
                throw TrialError.childNotLaunched
            }
            started(process)
            process.schedule(after: timeout) { [weak self] in self?.kill(for: .timedOut) }
            return await withCheckedContinuation { continuation in
                // Waiting blocks, so it gets its own thread instead of one from a shared pool.
                Thread.detachNewThread { continuation.resume(returning: process.wait()) }
            }
        } onCancel: {
            kill(for: .cancelled)
        }

        switch lock.withLock({ stop }) {
        case .cancelled: throw CancellationError()
        case .timedOut: throw TrialError.childTimedOut
        case nil: break
        }
        switch exit {
        case .status(0): break
        case .status(let status): throw TrialError.childFailed(status: status)
        case .signal(let signal): throw TrialError.childCrashed(signal: signal)
        }
    }

    private func started(_ process: SupervisedProcess) {
        lock.withLock {
            self.process = process
            // Cancellation can arrive before there is a process to kill.
            if stop != nil { process.send(SIGKILL) }
        }
    }

    /// Uses SIGKILL because the store being abandoned is a disposable copy.
    private func kill(for reason: Stop) {
        lock.withLock {
            guard stop == nil else { return }
            // A child that has already been reaped finished on its own, so its result stands.
            if let process, !process.send(SIGKILL) { return }
            stop = reason
        }
    }
}
