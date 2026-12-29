import CryptoKit
import FixtureKit
import Foundation

/// The release that wrote a store.
struct Release: Equatable, Sendable {
    let tag: String
    let commit: String
}

/// A directory that holds one sealed store and all that is needed to replay it without the release's source.
///
///     fixture/        what the release wrote
///     manifest.json   its inventory and provenance
///     expected.json   the logical data it should contain, specified independently of the release
///
/// The manifest's digest is not in here. Keep it somewhere else, because it is what makes a swapped archive
/// detectable.
struct Archive: Sendable {
    struct Contents: Sendable {
        let manifest: FixtureManifest
        let manifestData: Data
        let expected: Data
    }

    let directory: URL

    init(at directory: URL) {
        self.directory = URL(fileURLWithPath: directory.path).standardizedFileURL
    }

    var fixture: URL { directory.appendingPathComponent("fixture") }
    private var manifest: URL { directory.appendingPathComponent("manifest.json") }
    private var expected: URL { directory.appendingPathComponent("expected.json") }

    /// Lets `write` fill an empty directory, seals it, and publishes the archive in one step.
    ///
    /// Nothing is left behind on failure, and an existing archive is never replaced.
    /// - Returns: The manifest digest, to be stored away from the archive.
    func publish(expected data: Data, describedBy describe: () throws -> FixtureDescription,
                 write: (_ fixture: URL) throws -> CompletedWriter) throws -> String {
        try checkDestination()
        let staging = Archive(at: directory.deletingLastPathComponent()
            .appendingPathComponent(".archive-\(UUID().uuidString)"))
        try FileManager.default.createDirectory(at: staging.directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging.directory) }
        try FileManager.default.createDirectory(at: staging.fixture, withIntermediateDirectories: false)

        let writer = try write(staging.fixture)
        let sealed = try Fixture.seal(writer, as: describe())
        try sealed.writeManifest(to: staging.manifest)
        try data.write(to: staging.expected, options: .withoutOverwriting)
        do {
            try FileManager.default.moveItem(at: staging.directory, to: directory)
        } catch CocoaError.fileWriteFileExists {
            throw CaptureError.destinationExists
        }
        return sealed.digest
    }

    /// Checks that this is the archive the digest was recorded for, and that `release` wrote it.
    /// Call this before replaying it.
    func open(trustedDigest: String, writtenBy release: Release) throws -> Contents {
        let data = try Data(contentsOf: manifest)
        let manifest = try Fixture.verify(fixture, manifest: data, trustedDigest: trustedDigest)
        guard manifest.writer.tag == release.tag else { throw CaptureError.mismatchedProvenance("tag") }
        guard manifest.writer.commit == release.commit else { throw CaptureError.mismatchedProvenance("commit") }
        let expected = try Data(contentsOf: expected)
        guard Self.digest(expected) == manifest.expectedSnapshotDigest else {
            throw CaptureError.expectedDataChanged
        }
        return Contents(manifest: manifest, manifestData: data, expected: expected)
    }

    /// Call this before a long build, so a bad destination fails at once.
    func checkDestination() throws {
        guard !FileManager.default.fileExists(atPath: directory.path) else { throw CaptureError.destinationExists }
        // Follows links, so a link to a directory in a working tree is refused too.
        var parent = directory.deletingLastPathComponent().resolvingSymlinksInPath()
        while true {
            guard !FileManager.default.fileExists(atPath: parent.appendingPathComponent(".git").path) else {
                throw CaptureError.destinationInsideGit
            }
            if parent.path == "/" { return }
            parent.deleteLastPathComponent()
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
