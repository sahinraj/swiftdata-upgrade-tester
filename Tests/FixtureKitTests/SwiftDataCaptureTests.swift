#if canImport(SwiftData)
import Foundation
import Testing
import FixtureKit

private final class BundleMarker {}

/// Seals a store written by the real V1 writer in its own process.
@Suite struct SwiftDataCaptureTests {
    @Test func realStoreSealsAfterItsWriterCloses() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FixtureKit-\(UUID().uuidString)")
        let data = root.appendingPathComponent("baseline")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let probe = Bundle(for: BundleMarker.self).bundleURL
            .deletingLastPathComponent().appendingPathComponent("UpgradeProbe")
        try #require(FileManager.default.isExecutableFile(atPath: probe.path))
        let writer = try Fixture.runWriter(probe, arguments: ["seed"],
                                           environment: ["UPGRADE_TEST_ROOT": root.path],
                                           in: data, timeout: 60)
        let sealed = try Fixture.seal(writer, as: FixtureDescription(
            fixtureID: "notes-1.0-macos-single-r1", origin: "synthetic", schemaVersion: "1.0.0",
            writer: .init(tag: "test", commit: String(repeating: "0", count: 40),
                          build: "test", xcode: "test", os: "test"),
            dataset: .init(id: "single", revision: 1, seed: 0), store: "Notes.store",
            // Snapshot export arrives with the invariants work, so this value is a stand-in.
            expectedSnapshotDigest: String(repeating: "0", count: 64)))

        let names = try FileManager.default.subpathsOfDirectory(atPath: data.path).filter {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: data.appendingPathComponent($0).path,
                                                  isDirectory: &isDirectory) && !isDirectory.boolValue
        }
        #expect(Set(sealed.manifest.files.map(\.path)) == Set(names))
        for _ in 1...2 {
            try Fixture.verify(data, manifest: sealed.data, trustedDigest: sealed.digest)
        }

        let store = data.appendingPathComponent("Notes.store")
        var bytes = try Data(contentsOf: store)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: store)
        #expect(throws: FixtureError.inventoryMismatch([.changed("Notes.store")])) {
            try Fixture.verify(data, manifest: sealed.data, trustedDigest: sealed.digest)
        }
    }
}
#endif
