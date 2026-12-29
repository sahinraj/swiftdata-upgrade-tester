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
        /// For developer tools. Output goes to an existing file and errors to this process's own.
        ///
        /// When the tool exits, `wait` kills what remains of its process group. Processes that the tool moved
        /// to another group, as SwiftPM does with compilers, cannot be signalled safely. They are left alone
        /// and listed in `leftRunning`. One that started a session of its own is not even listed.
        case tool(output: URL)
    }

    let identifier: pid_t
    private let ownsSession: Bool
    private let system: ProcessSystem
    // `lock` guards these because timers, cancellation and the exit arrive on different threads.
    private let lock = NSLock()
    private var reaped = false
    private var timers: [any DispatchSourceTimer] = []
    private var survivors: [pid_t] = []

    /// Processes a tool left behind that could not be stopped safely. Complete once `wait` has returned.
    /// Use these identifiers only to tell a person, because any of them may be reused later.
    package var leftRunning: [pid_t] { lock.withLock { survivors } }

    /// Timer arithmetic is undefined for values that are not numbers, and an infinite wait is not supervision.
    package static func isValid(timeout: TimeInterval) -> Bool { timeout.isFinite && timeout >= 0 }

    package convenience init(launching executable: URL, arguments: [String], environment: [String: String],
                             in directory: URL, mode: Mode = .isolated) throws {
        try self.init(launching: executable, arguments: arguments, environment: environment, in: directory,
                      mode: mode, system: ProcessSystem())
    }

    /// Lets tests observe cleanup.
    init(launching executable: URL, arguments: [String], environment: [String: String], in directory: URL,
         mode: Mode, system: ProcessSystem) throws {
        self.system = system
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
        let waited = retryingInterruptedCall { waitid(P_PID, id_t(identifier), &information, WEXITED | WNOWAIT) }
        // This fails if the host ignores SIGCHLD. The identifier is then already free, so nothing is signalled.
        let survivors = ownsSession && waited == 0 ? endGroup() : []
        return lock.withLock {
            self.survivors = survivors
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

    /// Kills what is left of the child's process group, then lists what is left of its session.
    ///
    /// The child must have exited but not been reaped. Until then the system cannot give its identifier to
    /// another process, group or session, so the group signal cannot reach a stranger. A process outside the
    /// group has no such protection: it can exit and be replaced at any moment. It is only listed.
    private func endGroup() -> [pid_t] {
        _ = system.signal(-identifier, SIGKILL)
        // Killed processes take a moment to disappear.
        let deadline = Date(timeIntervalSinceNow: 2)
        while true {
            let remaining = system.session(identifier).filter { $0 != identifier }
            guard !remaining.isEmpty, Date() < deadline else { return remaining }
            usleep(10_000)
        }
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

/// The system calls used to clean up after a tool.
struct ProcessSystem: Sendable {
    var signal: @Sendable (_ target: pid_t, _ signal: Int32) -> Int32 = { kill($0, $1) }

    /// Every process in the session led by the given one, including the leader.
    var session: @Sendable (_ leader: pid_t) -> [pid_t] = { leader in
        #if canImport(Darwin)
        // Spare room, because processes can start between the two calls.
        var processes = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
        let count = proc_listallpids(&processes, Int32(processes.count * MemoryLayout<pid_t>.stride))
        processes = processes.prefix(max(0, Int(count))).filter { $0 > 0 }
        #else
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []
        let processes = entries.compactMap { pid_t($0) }
        #endif
        return processes.filter { getsid($0) == leader }.sorted()
    }
}
