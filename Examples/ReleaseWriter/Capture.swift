import FixtureKit
import Foundation

/// Builds the `ThreeVersions` example as it was at a tag and archives a store written by that build.
///
/// This runs code from the tag, so use it only with a repository you trust.
enum Capture {
    static func run(tag: String, of repository: URL, schema: Int, expected: Data,
                    to archive: Archive) throws -> (release: Release, digest: String) {
        try archive.checkDestination()
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Release-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }

        let source = work.appendingPathComponent("source")
        let release = try checkOut(tag, of: repository, into: source)
        let writer = try build("ThreeVersions", in: source, products: work.appendingPathComponent("build"))
        let xcode = try Tool.run("/usr/bin/xcodebuild", ["-version"])
        let description = FixtureDescription(
            fixtureID: "three-versions-\(tag)-schema-\(schema)-macos-small-r1", origin: "synthetic",
            schemaVersion: "\(schema).0.0",
            writer: .init(tag: release.tag, commit: release.commit,
                          build: "sha256:" + Archive.digest(try Data(contentsOf: writer)),
                          xcode: xcode.split(separator: "\n").joined(separator: ", "),
                          os: "macOS " + (try Tool.run("/usr/bin/sw_vers", ["-buildVersion"]))),
            dataset: .init(id: "small", revision: 1, seed: 0), store: "Notes.store",
            expectedSnapshotDigest: Archive.digest(expected))

        let digest = try archive.publish(expected: expected, describedBy: { description }) { fixture in
            let export = work.appendingPathComponent("written.json")
            let completed = try Fixture.runWriter(
                writer, arguments: ["seed", "\(schema)"],
                environment: ["MATRIX_ROOT": fixture.deletingLastPathComponent().path, "MATRIX_EXPORT": export.path],
                in: fixture, timeout: 60)
            guard try canonical(Data(contentsOf: export)) == canonical(expected) else {
                throw CaptureError.unexpectedData
            }
            return completed
        }
        return (release, digest)
    }

    /// Fetches only the tagged commit into a new repository, so uncommitted changes cannot leak in.
    static func checkOut(_ tag: String, of repository: URL, into source: URL) throws -> Release {
        let repository = URL(fileURLWithPath: repository.path)
        let reference = "refs/tags/\(tag)"
        let commit: String
        do {
            commit = try Tool.git("rev-parse", "--verify", "--quiet", "\(reference)^{commit}", in: repository)
        } catch {
            throw CaptureError.notATag(tag)
        }
        try Tool.run("/usr/bin/git", ["init", "--quiet", source.path])
        try Tool.git("fetch", "--quiet", "--no-tags", repository.path, reference, in: source)
        try Tool.git("checkout", "--quiet", "--detach", "FETCH_HEAD", in: source)
        guard try Tool.git("rev-parse", "HEAD", in: source) == commit else { throw CaptureError.tagMoved(tag) }
        return Release(tag: tag, commit: commit)
    }

    private static func build(_ product: String, in source: URL, products: URL) throws -> URL {
        do {
            try Tool.run("/usr/bin/swift", ["build", "--package-path", source.path, "--scratch-path", products.path,
                                            "--configuration", "release", "--product", product], timeout: 300)
        } catch {
            throw CaptureError.buildFailed
        }
        return products.appendingPathComponent("release").appendingPathComponent(product)
    }

    /// Ignores layout and key order, so the specification can be formatted for people.
    private static func canonical(_ json: Data) throws -> Data {
        try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: json), options: .sortedKeys)
    }
}
