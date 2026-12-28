import CryptoKit
import Foundation

/// Reads a fixture directory without following links or opening anything but regular files.
///
/// Everything is opened by name relative to its parent's descriptor, so replacing a directory with a link
/// while the inventory runs cannot lead it outside the fixture.
struct Inventory {
    /// Tells one file from another even when both have the same name.
    private struct Identity: Equatable {
        let device: dev_t
        let number: ino_t

        init(_ status: stat) {
            device = status.st_dev
            number = status.st_ino
        }
    }

    private struct Entry {
        let path: String
        let bytes: Int64
        let identity: Identity
    }

    private let root: Int32
    private let limits: FixtureLimits
    private var entries: [Entry] = []
    private var visited = 0
    private var totalBytes: Int64 = 0

    /// Every regular file below `directory`, hashed and sorted by path.
    ///
    /// - Parameters:
    ///   - rejectingOpenFiles: Also refuse files on which another process holds a record lock.
    ///   - afterWalk: Lets tests change the directory between listing it and reading it.
    static func files(in directory: URL, limits: FixtureLimits, rejectingOpenFiles: Bool = false,
                      afterWalk: () throws -> Void = {}) throws -> [FixtureManifest.File] {
        let root = try openRoot(directory)
        defer { close(root) }
        var inventory = Inventory(root: root, limits: limits)
        // The whole tree is checked against the limits before any content is read.
        try inventory.walk(root, "", depth: 1)
        try afterWalk()
        return try inventory.entries
            .sorted { FixturePath.precedes($0.path, $1.path) }
            .map { try inventory.hash($0, rejectingOpenFiles: rejectingOpenFiles) }
    }

    static func isEmpty(_ directory: URL) throws -> Bool {
        let root = try openRoot(directory)
        defer { close(root) }
        return try names(in: root, path: ".", limit: 0) != nil
    }

    private init(root: Int32, limits: FixtureLimits) {
        self.root = root
        self.limits = limits
    }

    private static func openRoot(_ directory: URL) throws -> Int32 {
        var status = stat()
        guard lstat(directory.path, &status) == 0 else { throw FixtureError.unreadable(".") }
        guard status.st_mode & S_IFMT != S_IFLNK else { throw FixtureError.linkedEntry(".") }
        guard status.st_mode & S_IFMT == S_IFDIR else { throw FixtureError.specialEntry(".") }
        return try open(directory.path, in: AT_FDCWD, flags: O_DIRECTORY, expecting: Identity(status), path: ".").0
    }

    /// Opens `name` without following a link, and refuses anything but the file that was seen earlier.
    private static func open(_ name: String, in parent: Int32, flags: Int32, expecting identity: Identity?,
                             path: String) throws -> (Int32, stat) {
        // O_NONBLOCK keeps a file swapped for a pipe from hanging the open.
        let descriptor = retryingInterruptedCall {
            openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | flags)
        }
        guard descriptor >= 0 else {
            // The entry was there a moment ago, so it has been removed or replaced.
            let replaced = [ENOENT, ELOOP, ENOTDIR].contains(errno)
            throw replaced ? FixtureError.changedDuringCapture : .unreadable(path)
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            close(descriptor)
            throw FixtureError.unreadable(path)
        }
        guard identity == nil || identity == Identity(status) else {
            close(descriptor)
            throw FixtureError.changedDuringCapture
        }
        return (descriptor, status)
    }

    /// The names in an open directory, or nil if there are more than `limit`.
    private static func names(in directory: Int32, path: String, limit: Int) throws -> [String]? {
        // A separate descriptor, because the stream takes ownership of the one it is given.
        let copy = try open(".", in: directory, flags: O_DIRECTORY, expecting: nil, path: path).0
        guard let stream = fdopendir(copy) else {
            close(copy)
            throw FixtureError.unreadable(path)
        }
        defer { closedir(stream) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                guard errno == 0 else { throw FixtureError.unreadable(path) }
                return names
            }
            let name = try withUnsafePointer(to: &entry.pointee.d_name) { field in
                try field.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: field.pointee)) {
                    let name = String(cString: $0)
                    // Decoding repairs invalid UTF-8, and the repaired name would be another file's.
                    guard strcmp(name, $0) == 0 else { throw FixtureError.unsafePath(name) }
                    return name
                }
            }
            guard name != ".", name != ".." else { continue }
            guard names.count < limit else { return nil }
            names.append(name)
        }
    }

    private mutating func walk(_ directory: Int32, _ directoryPath: String, depth: Int) throws {
        guard depth <= limits.depth else { throw FixtureError.limitExceeded("depth") }
        guard let names = try Self.names(in: directory, path: directoryPath.isEmpty ? "." : directoryPath,
                                         limit: limits.entries - visited) else {
            throw FixtureError.limitExceeded("entries")
        }
        visited += names.count

        for name in names.sorted(by: FixturePath.precedes) {
            let path = directoryPath.isEmpty ? name : directoryPath + "/" + name
            try FixturePath.validate(path, limits: limits)
            var status = stat()
            guard fstatat(directory, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw FixtureError.unreadable(path)
            }
            switch status.st_mode & S_IFMT {
            case S_IFLNK:
                throw FixtureError.linkedEntry(path)
            case S_IFDIR:
                let child = try Self.open(name, in: directory, flags: O_DIRECTORY,
                                          expecting: Identity(status), path: path).0
                defer { close(child) }
                try walk(child, path, depth: depth + 1)
            case S_IFREG:
                // A second hard link would let the content change from outside the fixture.
                guard status.st_nlink == 1 else { throw FixtureError.linkedEntry(path) }
                let bytes = Int64(status.st_size)
                guard bytes <= limits.totalBytes - totalBytes else {
                    throw FixtureError.limitExceeded("totalBytes")
                }
                totalBytes += bytes
                entries.append(Entry(path: path, bytes: bytes, identity: Identity(status)))
            default:
                throw FixtureError.specialEntry(path)
            }
        }
    }

    /// Opens the file that the walk recorded, one path component at a time.
    private func open(_ entry: Entry) throws -> (Int32, stat) {
        var parent = root
        defer { if parent != root { close(parent) } }
        let parts = FixturePath.components(entry.path)
        for part in parts.dropLast() {
            // The file's own identity is checked below, so its directories need no separate check.
            let child = try Self.open(part, in: parent, flags: O_DIRECTORY, expecting: nil, path: entry.path).0
            if parent != root { close(parent) }
            parent = child
        }
        return try Self.open(parts[parts.count - 1], in: parent, flags: 0, expecting: entry.identity, path: entry.path)
    }

    private func hash(_ entry: Entry, rejectingOpenFiles: Bool) throws -> FixtureManifest.File {
        let (descriptor, status) = try open(entry)
        defer { close(descriptor) }
        // A replacement can be given the inode of the file it replaced.
        guard status.st_mode & S_IFMT == S_IFREG else { throw FixtureError.changedDuringCapture }
        guard status.st_nlink == 1 else { throw FixtureError.linkedEntry(entry.path) }
        if rejectingOpenFiles, try isLocked(descriptor, path: entry.path) {
            throw FixtureError.writerStillOpen(entry.path)
        }

        var hasher = SHA256()
        var count: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let length = retryingInterruptedCall { read(descriptor, &buffer, buffer.count) }
            guard length >= 0 else { throw FixtureError.unreadable(entry.path) }
            if length == 0 { break }
            count += Int64(length)
            guard count <= entry.bytes else { throw FixtureError.changedDuringCapture }
            hasher.update(data: buffer[..<length])
        }
        guard count == entry.bytes else { throw FixtureError.changedDuringCapture }
        return .init(path: entry.path, bytes: count, sha256: hasher.finalize().hexadecimal)
    }

    /// SQLite holds shared record locks on a store for as long as a WAL connection is open.
    /// `F_GETLK` only asks about conflicts, so this never takes a lock itself.
    private func isLocked(_ descriptor: Int32, path: String) throws -> Bool {
        var lock = flock()
        let result = retryingInterruptedCall {
            // An interrupted call may have written to the structure.
            lock = flock()
            lock.l_type = Int16(F_WRLCK)
            lock.l_whence = Int16(SEEK_SET)
            return fcntl(descriptor, F_GETLK, &lock)
        }
        guard result == 0 else { throw FixtureError.unreadable(path) }
        return lock.l_type != Int16(F_UNLCK)
    }
}

extension SHA256.Digest {
    var hexadecimal: String {
        map { byte in (byte < 16 ? "0" : "") + String(byte, radix: 16) }.joined()
    }
}

/// Repeats a system call that a signal interrupted. Every other failure is returned to the caller.
func retryingInterruptedCall<Result: SignedInteger>(_ call: () -> Result) -> Result {
    while true {
        let result = call()
        if result != -1 || errno != EINTR { return result }
    }
}
