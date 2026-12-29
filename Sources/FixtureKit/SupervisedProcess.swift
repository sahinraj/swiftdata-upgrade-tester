import Foundation

/// A child process whose identifier cannot be signalled once the system is free to reuse it.
///
/// `Foundation.Process` reaps a child before it reports the exit, so a signal sent in between could reach
/// an unrelated process. Here reaping and signalling share a lock: until `wait` reaps the child, its
/// identifier still belongs to it.
///
/// The child gets only the given environment and its own process group, and its input is the null device.
/// Call `wait` exactly once, or the child is never reaped.
package final class SupervisedProcess: @unchecked Sendable {
    package enum Exit: Equatable, Sendable {
        case status(Int32)
        case signal(Int32)
    }

    /// What becomes of the child's output, and of processes it leaves behind.
    package enum Mode: Sendable {
        /// Discards everything the child prints. Processes it starts are its own business.
        case isolated
        /// For developer tools. Output goes to an existing file and errors to this process's own. `wait` ends
        /// every process the tool started, even those in other process groups, as SwiftPM's compilers are.
        case tool(output: URL)
    }

    let identifier: pid_t
    private let ownsSession: Bool
    // `lock` guards these because timers, cancellation and the exit arrive on different threads.
    private let lock = NSLock()
    private var reaped = false
    private var timers: [any DispatchSourceTimer] = []

    /// Timer arithmetic is undefined for values that are not numbers, and an infinite wait is not supervision.
    package static func isValid(timeout: TimeInterval) -> Bool { timeout.isFinite && timeout >= 0 }

    package init(launching executable: URL, arguments: [String], environment: [String: String],
                 in directory: URL, mode: Mode = .isolated) throws {
        if case .tool = mode { ownsSession = true } else { ownsSession = false }
        identifier = try Self.spawn(executable.path, arguments: arguments, environment: environment,
                                    in: directory.path, mode: mode)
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
        if ownsSession { endSession() }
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

    /// Kills what is left of the child's session. The child must have exited but not been reaped: until then
    /// the system cannot give its session identifier to anything else.
    ///
    /// These processes belong to other parents, so one could exit between the check and the signal. The two
    /// calls are adjacent to keep that window as small as the system allows. A process that started a session
    /// of its own is not found.
    private func endSession() {
        let deadline = Date(timeIntervalSinceNow: 2)
        while true {
            var found = false
            for process in Self.allProcesses() where process != identifier && getsid(process) == identifier {
                kill(process, SIGKILL)
                found = true
            }
            // Another pass finds processes that were started during this one.
            guard found, Date() < deadline else { return }
            usleep(10_000)
        }
    }

    private static func allProcesses() -> [pid_t] {
        #if canImport(Darwin)
        // Spare room, because processes can start between the two calls.
        var processes = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
        let count = proc_listallpids(&processes, Int32(processes.count * MemoryLayout<pid_t>.stride))
        return processes.prefix(max(0, Int(count))).filter { $0 > 0 }
        #else
        return ((try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []).compactMap { pid_t($0) }
        #endif
    }

    private static func spawn(_ path: String, arguments: [String], environment: [String: String],
                              in directory: String, mode: Mode) throws -> pid_t {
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
        switch mode {
        case .isolated:
            for descriptor in [STDOUT_FILENO, STDERR_FILENO] {
                try check(posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_WRONLY, 0))
            }
        case .tool(let output):
            try check(posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, output.path, O_WRONLY, 0))
            try check(posix_spawn_file_actions_adddup2(&actions, STDERR_FILENO, STDERR_FILENO))
        }

        // Dispatch and cooperative threads block signals, and a child would inherit that.
        var signals = sigset_t()
        sigemptyset(&signals)
        try check(posix_spawnattr_setsigmask(&attributes, &signals))
        sigfillset(&signals)
        sigdelset(&signals, SIGKILL)
        sigdelset(&signals, SIGSTOP)
        try check(posix_spawnattr_setsigdefault(&attributes, &signals))
        var flags = Int32(POSIX_SPAWN_SETSIGMASK) | Int32(POSIX_SPAWN_SETSIGDEF)
        // Scripts signal their whole group to clean up, which must not include this process.
        // A new session comes with a new group.
        switch mode {
        case .isolated:
            try check(posix_spawnattr_setpgroup(&attributes, 0))
            flags |= Int32(POSIX_SPAWN_SETPGROUP)
        case .tool:
            #if canImport(Darwin)
            flags |= Int32(POSIX_SPAWN_SETSID)
            #else
            flags |= 0x80 // Glibc declares POSIX_SPAWN_SETSID only as a GNU extension, which Swift cannot see.
            #endif
        }
        #if canImport(Darwin)
        // Keeps descriptors opened elsewhere in this process out of the child.
        flags |= Int32(POSIX_SPAWN_CLOEXEC_DEFAULT)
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
