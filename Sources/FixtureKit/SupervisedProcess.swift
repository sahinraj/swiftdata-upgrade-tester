import Foundation

/// A child process whose identifier cannot be signalled once the system is free to reuse it.
///
/// `Foundation.Process` reaps a child before it reports the exit, so a signal sent in between could reach
/// an unrelated process. Here reaping and signalling share a lock: until `wait` reaps the child, its
/// identifier still belongs to it.
///
/// The child gets only the given environment and its own process group, and its input and output are the
/// null device. Call `wait`
/// exactly once, or the child is never reaped.
package final class SupervisedProcess: @unchecked Sendable {
    package enum Exit: Equatable, Sendable {
        case status(Int32)
        case signal(Int32)
    }

    let identifier: pid_t
    // `lock` guards these because timers, cancellation and the exit arrive on different threads.
    private let lock = NSLock()
    private var reaped = false
    private var timers: [any DispatchSourceTimer] = []

    /// Timer arithmetic is undefined for values that are not numbers, and an infinite wait is not supervision.
    package static func isValid(timeout: TimeInterval) -> Bool { timeout.isFinite && timeout >= 0 }

    package init(launching executable: URL, arguments: [String], environment: [String: String],
                 in directory: URL) throws {
        identifier = try Self.spawn(executable.path, arguments: arguments, environment: environment,
                                    in: directory.path)
    }

    /// Runs `action` after `delay` unless the child has been reaped by then.
    package func schedule(after delay: TimeInterval, _ action: @escaping @Sendable () -> Void) {
        let timer = DispatchSource.makeTimerSource()
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler(handler: action)
        lock.withLock {
            if !reaped { timers.append(timer) }
            // An inactive source must not be released, so it is activated even when it is cancelled at once.
            timer.activate()
            if reaped { timer.cancel() }
        }
    }

    /// Returns false, without sending anything, once the child has been reaped.
    ///
    /// - Parameter record: Runs only if the signal was sent, and always before `wait` can return. Note the
    ///   reason for the signal here, because the child may exit before this method does.
    @discardableResult
    package func send(_ signal: Int32, record: () -> Void = {}) -> Bool {
        lock.withLock {
            guard !reaped, kill(identifier, signal) == 0 else { return false }
            record()
            return true
        }
    }

    /// Blocks the calling thread until the child has exited, then reaps it and drops every timer.
    package func wait() -> Exit {
        // WNOWAIT leaves the child unreaped, so the lock is not held while blocked.
        var information = siginfo_t()
        _ = retryingInterruptedCall { waitid(P_PID, id_t(identifier), &information, WEXITED | WNOWAIT) }
        return lock.withLock {
            var status: Int32 = 0
            let result = retryingInterruptedCall { waitpid(identifier, &status, 0) }
            reaped = true
            timers.forEach { $0.cancel() }
            timers = []
            // The status is lost if the host ignores SIGCHLD. That must not look like success.
            guard result == identifier else { return .status(-1) }
            let signal = status & 0x7f
            return signal == 0 ? .status((status >> 8) & 0xff) : .signal(signal)
        }
    }

    private static func spawn(_ path: String, arguments: [String], environment: [String: String],
                              in directory: String) throws -> pid_t {
        func check(_ code: Int32) throws {
            guard code == 0 else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        }
        #if canImport(Darwin)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        #else
        var actions = posix_spawn_file_actions_t()
        var attributes = posix_spawnattr_t()
        #endif
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }

        try check(posix_spawn_file_actions_addchdir_np(&actions, directory))
        try check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
        for descriptor in [STDOUT_FILENO, STDERR_FILENO] {
            try check(posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_WRONLY, 0))
        }

        // Dispatch and cooperative threads block signals, and a child would inherit that.
        var signals = sigset_t()
        sigemptyset(&signals)
        try check(posix_spawnattr_setsigmask(&attributes, &signals))
        sigfillset(&signals)
        sigdelset(&signals, SIGKILL)
        sigdelset(&signals, SIGSTOP)
        try check(posix_spawnattr_setsigdefault(&attributes, &signals))
        // Scripts signal their whole group to clean up, which must not include this process.
        try check(posix_spawnattr_setpgroup(&attributes, 0))
        var flags = POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETPGROUP
        #if canImport(Darwin)
        // Keeps descriptors opened elsewhere in this process out of the child.
        flags |= POSIX_SPAWN_CLOEXEC_DEFAULT
        #endif
        try check(posix_spawnattr_setflags(&attributes, Int16(flags)))

        var argv = ([path] + arguments).map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var identifier: pid_t = 0
        try check(posix_spawn(&identifier, path, &actions, &attributes, &argv, &envp))
        return identifier
    }
}
