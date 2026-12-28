import FixtureKit
import Foundation

/// Runs migrations against disposable copies of one sealed fixture.
///
/// Runs share nothing but the read-only original, so they can overlap.
public struct TrialRunner: Sendable {
    typealias Copy = @Sendable (_ source: URL, _ destination: URL) throws -> Void

    private let fixture: URL
    private let manifest: Data
    private let trustedDigest: String
    private let limits: FixtureLimits
    private let workspaceRoot: URL
    private let copy: Copy

    /// - Parameters:
    ///   - manifest: The sealed manifest, read from outside the fixture directory.
    ///   - trustedDigest: The manifest digest from a trusted registry.
    ///   - workspaceRoot: An existing directory outside the fixture. Each trial adds and removes its own
    ///     subdirectory.
    public init(fixture: URL, manifest: Data, trustedDigest: String, limits: FixtureLimits = .init(),
                workspaceRoot: URL = FileManager.default.temporaryDirectory) {
        self.init(fixture: fixture, manifest: manifest, trustedDigest: trustedDigest, limits: limits,
                  workspaceRoot: workspaceRoot, copy: Self.copyTree)
    }

    /// Lets tests damage or interrupt the copy.
    init(fixture: URL, manifest: Data, trustedDigest: String, limits: FixtureLimits = .init(),
         workspaceRoot: URL, copy: @escaping Copy) {
        self.fixture = fixture.standardizedFileURL
        self.manifest = manifest
        self.trustedDigest = trustedDigest
        self.limits = limits
        // A relative URL would otherwise follow later changes of the working directory.
        self.workspaceRoot = workspaceRoot.standardizedFileURL
        self.copy = copy
    }

    /// Copies the fixture, verifies the copy, then hands it to `migration`.
    ///
    /// However the migration ends, the workspace is removed and the original is verified again before this
    /// returns or throws. A cancelled trial always throws, even if the migration finished anyway.
    /// Cancellation is cooperative: code that never suspends or checks for it delays cleanup until it ends.
    /// Everything that has the store open must be closed when `migration` returns.
    public func run<Result: Sendable>(
        _ migration: @Sendable (TrialWorkspace) async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        let root = try destination()
        // Checked before copying so that links and oversized trees are never copied at all.
        let store = try verify(fixture).store

        let id = UUID()
        let container = root.appendingPathComponent("Trial-\(id.uuidString)")
        do {
            try FileManager.default.createDirectory(at: container, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw TrialError.destinationUnavailable
        }
        let directory = container.appendingPathComponent(fixture.lastPathComponent)
        let workspace = TrialWorkspace(id: id, directory: directory, store: directory.appendingPathComponent(store))

        let outcome = await attempt(migration, in: workspace)
        let removed = Self.remove(container)

        var migrationError: (any Error)?
        if case .failure(let error) = outcome { migrationError = error }
        do {
            try verify(fixture)
        } catch let error as FixtureError {
            throw TrialError.fixtureChanged(error, migrationError: migrationError)
        }
        guard removed else { throw TrialError.workspaceNotRemoved(migrationError: migrationError) }
        return try outcome.get()
    }

    private func attempt<Success: Sendable>(
        _ migration: @Sendable (TrialWorkspace) async throws -> Success, in workspace: TrialWorkspace
    ) async -> Result<Success, any Error> {
        do {
            do { try copy(fixture, workspace.directory) } catch { throw TrialError.copyFailed }
            do {
                try verify(workspace.directory)
            } catch let error as FixtureError {
                throw TrialError.copyRejected(error)
            }
            try Task.checkCancellation()
            let result = try await migration(workspace)
            try Task.checkCancellation()
            return .success(result)
        } catch {
            return .failure(error)
        }
    }

    @discardableResult
    private func verify(_ directory: URL) throws -> FixtureManifest {
        try Fixture.verify(directory, manifest: manifest, trustedDigest: trustedDigest, limits: limits)
    }

    /// The real location of `workspaceRoot`, refused if it is the fixture or anywhere below it.
    private func destination() throws -> URL {
        guard let resolved = realpath(workspaceRoot.path, nil) else { throw TrialError.destinationUnavailable }
        defer { free(resolved) }
        let root = String(cString: resolved)

        // Compares file identity rather than spelling, so aliases and letter case cannot hide containment.
        var source = stat()
        guard stat(fixture.path, &source) == 0 else { throw FixtureError.unreadable(".") }
        var path = root
        while true {
            var current = stat()
            guard stat(path, &current) == 0 else { throw TrialError.destinationUnavailable }
            guard (current.st_dev, current.st_ino) != (source.st_dev, source.st_ino) else {
                throw TrialError.destinationInsideFixture
            }
            if path == "/" { break }
            path = (path as NSString).deletingLastPathComponent
        }
        return URL(fileURLWithPath: root, isDirectory: true)
    }

    static func copyTree(_ source: URL, _ destination: URL) throws {
        try FileManager.default.copyItem(at: source, to: destination)
        // A fixture may be kept read-only, but a migration has to write to its copy.
        makeWritable(destination.path)
    }

    /// Removes a workspace this runner created. Links inside it are removed, never followed.
    private static func remove(_ container: URL) -> Bool {
        if (try? FileManager.default.removeItem(at: container)) != nil { return true }
        // A migration can leave read-only directories behind.
        makeWritable(container.path)
        return (try? FileManager.default.removeItem(at: container)) != nil
    }

    /// Best effort: whatever stays unwritable surfaces as a failed migration or a failed removal.
    private static func makeWritable(_ path: String) {
        var status = stat()
        guard lstat(path, &status) == 0 else { return }
        let isDirectory = status.st_mode & S_IFMT == S_IFDIR
        guard isDirectory || status.st_mode & S_IFMT == S_IFREG else { return }
        #if canImport(Darwin)
        // Clears Finder's "Locked" flag, which copying preserves and which blocks both writing and removal.
        if status.st_flags != 0 { _ = lchflags(path, 0) }
        #endif
        _ = chmod(path, status.st_mode & 0o7777 | (isDirectory ? 0o700 : 0o600))
        guard isDirectory, let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        for name in names { makeWritable(path + "/" + name) }
    }
}
