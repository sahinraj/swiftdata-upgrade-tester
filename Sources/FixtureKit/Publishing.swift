import Foundation

package extension Data {
    /// Creates a file in one step, so nobody can see part of it.
    /// - Returns: `false` if the destination exists. It is never replaced.
    func publish(to destination: URL) throws -> Bool {
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".new-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try write(to: temporary, options: .withoutOverwriting)
        // link(2) fails if the destination exists, unlike rename(2), which would replace it.
        guard link(temporary.path, destination.path) != 0 else { return true }
        guard errno == EEXIST else { throw CocoaError(.fileWriteUnknown) }
        return false
    }
}
