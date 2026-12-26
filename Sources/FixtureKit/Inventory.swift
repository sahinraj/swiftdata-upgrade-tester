import CryptoKit
import Foundation

/// Reads a fixture directory without following links or opening anything but regular files.
struct Inventory {
    private struct Entry {
        let path: String
        let bytes: Int64
    }

    private let root: URL
    private let limits: FixtureLimits
    private var entries: [Entry] = []
    private var visited = 0
    private var totalBytes: Int64 = 0

    /// Every regular file below `directory`, hashed and sorted by path.
    ///
    /// - Parameter rejectingOpenFiles: Also refuse files on which another process holds a record lock.
    static func files(in directory: URL, limits: FixtureLimits,
                      rejectingOpenFiles: Bool = false) throws -> [FixtureManifest.File] {
        var inventory = Inventory(root: directory, limits: limits)
        guard try inventory.status(of: "").st_mode & S_IFMT == S_IFDIR else {
            throw FixtureError.specialEntry(".")
        }
        // The whole tree is checked against the limits before any content is read.
        try inventory.walk("", depth: 1)
        return try inventory.entries
            .sorted { FixturePath.precedes($0.path, $1.path) }
            .map { try inventory.hash($0, rejectingOpenFiles: rejectingOpenFiles) }
    }

    private init(root: URL, limits: FixtureLimits) {
        self.root = root
        self.limits = limits
    }

    private func location(_ path: String) -> String {
        path.isEmpty ? root.path : root.path + "/" + path
    }

    private func status(of path: String) throws -> stat {
        var status = stat()
        let name = path.isEmpty ? "." : path
        guard lstat(location(path), &status) == 0 else { throw FixtureError.unreadable(name) }
        guard status.st_mode & S_IFMT != S_IFLNK else { throw FixtureError.linkedEntry(name) }
        return status
    }

    private mutating func walk(_ directory: String, depth: Int) throws {
        guard depth <= limits.depth else { throw FixtureError.limitExceeded("depth") }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: location(directory)) else {
            throw FixtureError.unreadable(directory.isEmpty ? "." : directory)
        }
        visited += names.count
        guard visited <= limits.entries else { throw FixtureError.limitExceeded("entries") }

        for name in names.sorted(by: FixturePath.precedes) {
            let path = directory.isEmpty ? name : directory + "/" + name
            try FixturePath.validate(path, limits: limits)
            let status = try status(of: path)
            switch status.st_mode & S_IFMT {
            case S_IFDIR:
                try walk(path, depth: depth + 1)
            case S_IFREG:
                // A second hard link would let the content change from outside the fixture.
                guard status.st_nlink == 1 else { throw FixtureError.linkedEntry(path) }
                let bytes = Int64(status.st_size)
                guard bytes <= limits.totalBytes - totalBytes else {
                    throw FixtureError.limitExceeded("totalBytes")
                }
                totalBytes += bytes
                entries.append(Entry(path: path, bytes: bytes))
            default:
                throw FixtureError.specialEntry(path)
            }
        }
    }

    private func hash(_ entry: Entry, rejectingOpenFiles: Bool) throws -> FixtureManifest.File {
        // O_NONBLOCK keeps a file swapped for a pipe after the walk from hanging the open.
        let descriptor = open(location(entry.path), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw FixtureError.unreadable(entry.path) }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
            throw FixtureError.unreadable(entry.path)
        }
        if rejectingOpenFiles, try isLocked(descriptor, path: entry.path) {
            throw FixtureError.writerStillOpen(entry.path)
        }

        var hasher = SHA256()
        var count: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let length = read(descriptor, &buffer, buffer.count)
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
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        guard fcntl(descriptor, F_GETLK, &lock) == 0 else { throw FixtureError.unreadable(path) }
        return lock.l_type != Int16(F_UNLCK)
    }
}

extension SHA256.Digest {
    var hexadecimal: String {
        map { byte in (byte < 16 ? "0" : "") + String(byte, radix: 16) }.joined()
    }
}
