import FixtureKit
import Foundation
import Testing
@testable import ReleaseWriter

private let release = Release(tag: "v1.0.0", commit: String(repeating: "a", count: 40))

/// A temporary directory outside any repository. Removed when the test ends.
final class Scratch: Sendable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("Archives-\(UUID().uuidString)")

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
    deinit { try? FileManager.default.removeItem(at: url) }

    var names: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() } }

    /// Archives a stand-in store, which is enough for everything except reading it.
    func archive(_ name: String, storing text: String = "store", from release: Release = release)
        throws -> (Archive, digest: String) {
        let archive = Archive(at: url.appendingPathComponent(name))
        let expected = Data("{\"records\":[]}".utf8)
        let digest = try archive.publish(expected: expected, describedBy: {
            FixtureDescription(
                fixtureID: archive.directory.lastPathComponent, origin: "synthetic", schemaVersion: "1.0.0",
                writer: .init(tag: release.tag, commit: release.commit, build: "b", xcode: "x", os: "o"),
                dataset: .init(id: "small", revision: 1, seed: 0), store: "Notes.store",
                expectedSnapshotDigest: Archive.digest(expected))
        }, write: { fixture in
            try Fixture.runWriter(URL(fileURLWithPath: "/bin/sh"),
                                  arguments: ["-c", "printf %s \"$0\" > Notes.store", text], in: fixture, timeout: 10)
        })
        return (archive, digest)
    }
}

@Suite struct ArchiveTests {
    @Test func untouchedArchiveOpens() throws {
        let scratch = try Scratch()
        let (archive, digest) = try scratch.archive("one")
        let contents = try archive.open(trustedDigest: digest, writtenBy: release)
        #expect(contents.manifest.writer.tag == "v1.0.0")
        #expect(contents.expected == Data("{\"records\":[]}".utf8))
        #expect(try scratch.names == ["one"])
    }

    /// Every bundle is valid by itself here. Only the digest that was kept elsewhere tells them apart.
    @Test func substitutedBundleIsRefused() throws {
        let scratch = try Scratch()
        let (_, digest) = try scratch.archive("one")
        let (other, _) = try scratch.archive("two")
        #expect(throws: FixtureError.untrustedManifest) {
            try other.open(trustedDigest: digest, writtenBy: release)
        }
    }

    @Test func substitutedStoreIsRefused() throws {
        let scratch = try Scratch()
        let (archive, digest) = try scratch.archive("one")
        let (other, _) = try scratch.archive("two", storing: "STORE")
        try FileManager.default.removeItem(at: archive.fixture)
        try FileManager.default.copyItem(at: other.fixture, to: archive.fixture)
        #expect(throws: FixtureError.inventoryMismatch([.changed("Notes.store")])) {
            try archive.open(trustedDigest: digest, writtenBy: release)
        }
    }

    @Test func editedExpectedDataIsRefused() throws {
        let scratch = try Scratch()
        let (archive, digest) = try scratch.archive("one")
        try Data("{\"records\":[ ]}".utf8).write(to: archive.directory.appendingPathComponent("expected.json"))
        #expect(throws: CaptureError.expectedDataChanged) {
            try archive.open(trustedDigest: digest, writtenBy: release)
        }
    }

    /// Genuine archives with the right digest, but not from the release that was asked for.
    @Test(arguments: [
        (Release(tag: "v1.0.1", commit: release.commit), "tag"),
        (Release(tag: release.tag, commit: String(repeating: "b", count: 40)), "commit")
    ])
    func archiveFromAnotherReleaseIsRefused(writer: Release, field: String) throws {
        let scratch = try Scratch()
        let (archive, digest) = try scratch.archive("one", from: writer)
        #expect(throws: CaptureError.mismatchedProvenance(field)) {
            try archive.open(trustedDigest: digest, writtenBy: release)
        }
    }

    @Test func existingArchiveIsNeverReplaced() throws {
        let scratch = try Scratch()
        let (archive, digest) = try scratch.archive("one")
        #expect(throws: CaptureError.destinationExists) { try scratch.archive("one", storing: "other") }
        _ = try archive.open(trustedDigest: digest, writtenBy: release)
        #expect(try scratch.names == ["one"])
    }

    /// `.git` is a directory in a clone and a file in a linked working tree.
    @Test(arguments: [true, false]) func storesAreNotWrittenInsideGit(clone: Bool) throws {
        let scratch = try Scratch()
        let nested = scratch.url.appendingPathComponent("repository/nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let marker = scratch.url.appendingPathComponent("repository/.git")
        if clone {
            try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        } else {
            try Data("gitdir: elsewhere".utf8).write(to: marker)
        }
        try FileManager.default.createSymbolicLink(at: scratch.url.appendingPathComponent("alias"),
                                                   withDestinationURL: nested)
        #expect(throws: CaptureError.destinationInsideGit) { try scratch.archive("repository/nested/one") }
        #expect(throws: CaptureError.destinationInsideGit) { try scratch.archive("alias/one") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: nested.path) == [])
    }

    @Test func failedWriterLeavesNothingBehind() throws {
        let scratch = try Scratch()
        let archive = Archive(at: scratch.url.appendingPathComponent("one"))
        #expect(throws: CaptureError.unexpectedData) {
            try archive.publish(expected: Data(), describedBy: { throw CaptureError.buildFailed }, write: { _ in
                throw CaptureError.unexpectedData
            })
        }
        #expect(try scratch.names == [])
    }
}
