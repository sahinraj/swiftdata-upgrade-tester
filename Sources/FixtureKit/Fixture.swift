import CryptoKit
import Foundation

/// Proof that a writer launched by `Fixture.runWriter` exited successfully.
/// Only that function can create one, so a fixture cannot be sealed on a caller's word.
public struct CompletedWriter: Sendable {
    let directory: URL
}

/// A manifest and the digest that must be kept separately from both the manifest and the fixture.
public struct SealedFixture: Sendable {
    public let manifest: FixtureManifest
    public let data: Data
    public let digest: String
    let directory: URL

    /// Publishes the manifest in one step. Never replaces an existing file or writes inside the fixture.
    public func writeManifest(to destination: URL) throws {
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        guard !Self.contains(directory, parent) else { throw FixtureError.manifestInsideFixture }

        let temporary = parent.appendingPathComponent(".manifest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        // link(2) fails if the destination exists, unlike rename(2), which would replace it.
        let target = parent.appendingPathComponent(destination.lastPathComponent)
        guard link(temporary.path, target.path) == 0 else {
            if errno == EEXIST { throw FixtureError.manifestExists }
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Compares file identity rather than spelling, so aliases and letter case cannot hide containment.
    private static func contains(_ directory: URL, _ candidate: URL) -> Bool {
        var fixture = stat()
        guard stat(directory.path, &fixture) == 0 else { return false }
        var path = candidate.path
        while true {
            var current = stat()
            if stat(path, &current) == 0,
               current.st_dev == fixture.st_dev, current.st_ino == fixture.st_ino { return true }
            let parent = (path as NSString).deletingLastPathComponent
            if parent == path || parent.isEmpty { return false }
            path = parent
        }
    }
}

/// Captures synthetic stores and verifies them before anything opens them.
public enum Fixture {
    /// Runs a writer in an empty directory and waits for it to exit with status zero.
    ///
    /// The writer inherits no environment beyond `environment`, and its output is discarded
    /// because it could contain record values. The directory is left in place on failure.
    public static func runWriter(_ executable: URL, arguments: [String], environment: [String: String] = [:],
                                 in directory: URL, timeout: TimeInterval) throws -> CompletedWriter {
        guard try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty else {
            throw FixtureError.directoryNotEmpty
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()

        guard exited.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                exited.wait()
            }
            throw FixtureError.writerTimedOut
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw FixtureError.writerFailed(status: process.terminationStatus)
        }
        return CompletedWriter(directory: directory)
    }

    /// Inventories everything the writer left behind: main store, sidecars and external storage.
    public static func seal(_ writer: CompletedWriter, as description: FixtureDescription,
                            limits: FixtureLimits = .init()) throws -> SealedFixture {
        let files = try Inventory.files(in: writer.directory, limits: limits, rejectingOpenFiles: true)
        let manifest = FixtureManifest(description, files: files)
        try manifest.validate(limits: limits)
        // A second pass catches a process that is still writing without holding a lock.
        guard try Inventory.files(in: writer.directory, limits: limits, rejectingOpenFiles: true) == files else {
            throw FixtureError.changedDuringCapture
        }
        let data = try manifest.canonicalData()
        return SealedFixture(manifest: manifest, data: data, digest: sha256(data), directory: writer.directory)
    }

    /// Checks a fixture directory against its manifest. Call this before opening or copying the store.
    ///
    /// - Parameter trustedDigest: The manifest digest from a trusted registry. A digest that travels
    ///   with the fixture only shows that the bundle agrees with itself.
    @discardableResult
    public static func verify(_ directory: URL, manifest data: Data, trustedDigest: String,
                              limits: FixtureLimits = .init()) throws -> FixtureManifest {
        guard sha256(data) == trustedDigest else { throw FixtureError.untrustedManifest }
        let manifest = try FixtureManifest.decode(data, limits: limits)
        let actual = try Inventory.files(in: directory, limits: limits)
        let differences = differences(expected: manifest.files, actual: actual)
        guard differences.isEmpty else { throw FixtureError.inventoryMismatch(differences) }
        return manifest
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).hexadecimal
    }

    private static func differences(expected: [FixtureManifest.File],
                                    actual: [FixtureManifest.File]) -> [InventoryDifference] {
        let expectedByPath = Dictionary(uniqueKeysWithValues: expected.map { ($0.path, $0) })
        let actualByPath = Dictionary(uniqueKeysWithValues: actual.map { ($0.path, $0) })
        return Set(expectedByPath.keys).union(actualByPath.keys)
            .sorted(by: FixturePath.precedes)
            .compactMap { path in
                switch (expectedByPath[path], actualByPath[path]) {
                case (_?, nil): .missing(path)
                case (nil, _?): .unexpected(path)
                case let (before, after): before == after ? nil : .changed(path)
                }
            }
    }
}
