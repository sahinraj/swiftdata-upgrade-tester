#if canImport(SwiftData)
import FixtureKit
import Foundation
import InvariantKit
import Testing
import TrialRunner
@testable import ReleaseWriter
@testable import ThreeVersions

private final class BundleMarker {}

private let project = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func expectedV1() throws -> Data {
    try Data(contentsOf: project.appendingPathComponent("Examples/ReleaseWriter/ExpectedV1.json"))
}

private extension SampleRepository {
    /// The example app as a package of its own, tagged v1.0.0.
    static func app(in scratch: Scratch) throws -> SampleRepository {
        try SampleRepository(in: scratch) { url in
            for (from, to) in [("Sources/InvariantKit", "InvariantKit"), ("Examples/ThreeVersions", "ThreeVersions")] {
                try FileManager.default.copyItem(at: project.appendingPathComponent(from),
                                                 to: url.appendingPathComponent(to))
            }
            try Data("""
                // swift-tools-version: 6.0
                import PackageDescription
                let package = Package(name: "Sample", platforms: [.macOS(.v14)], targets: [
                    .target(name: "InvariantKit", path: "InvariantKit"),
                    .executableTarget(name: "ThreeVersions", dependencies: ["InvariantKit"], path: "ThreeVersions")
                ])
                """.utf8).write(to: url.appendingPathComponent("Package.swift"))
        }
    }

    /// Tags a version that does not compile.
    func breakBuild(tag: String) throws {
        try Data("not Swift".utf8).write(to: url.appendingPathComponent("ThreeVersions/V1.swift"))
        try commit("Broken")
        try Tool.git("tag", tag, in: url)
    }
}

@Suite(.serialized, .timeLimit(.minutes(6))) struct ReleaseCaptureTests {
    /// The newest source no longer builds when the capture runs, and all of it is gone before the replay.
    @Test func archivedReleaseReplaysWithoutItsSource() async throws {
        let scratch = try Scratch()
        let sample = try SampleRepository.app(in: scratch)
        let commit = try Tool.git("rev-parse", "HEAD", in: sample.url)
        try sample.breakBuild(tag: "v1.0.1")

        let archives = scratch.url.appendingPathComponent("archives")
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: false)
        let archive = Archive(at: archives.appendingPathComponent("v1.0.0"))
        let captured = try Capture.run(tag: "v1.0.0", of: sample.url, schema: 1, expected: expectedV1(), to: archive)
        #expect(captured.release == Release(tag: "v1.0.0", commit: commit))
        #expect(throws: CaptureError.buildFailed) {
            try Capture.run(tag: "v1.0.1", of: sample.url, schema: 1, expected: expectedV1(),
                            to: Archive(at: archives.appendingPathComponent("v1.0.1")))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: archives.path) == ["v1.0.0"])
        try FileManager.default.removeItem(at: sample.url)

        let contents = try archive.open(trustedDigest: captured.digest,
                                        writtenBy: Release(tag: "v1.0.0", commit: commit))
        let writer = contents.manifest.writer
        #expect(writer.build.hasPrefix("sha256:"))
        #expect(writer.xcode.hasPrefix("Xcode "))
        #expect(writer.os.hasPrefix("macOS "))

        let written = try JSONDecoder().decode(SnapshotFile.self, from: contents.expected).snapshot
        var upgraded = try written.renaming("title", to: "heading", in: "Note")
        for index in upgraded.records.indices where upgraded.records[index].id.entity == "Note" {
            upgraded.records[index].fields["priority"] = .integer(1)
        }
        let candidate = Bundle(for: BundleMarker.self).bundleURL
            .deletingLastPathComponent().appendingPathComponent("ThreeVersions")
        let runner = TrialRunner(fixture: archive.fixture, manifest: contents.manifestData,
                                 trustedDigest: captured.digest, workspaceRoot: scratch.url)
        let exports = (1...2).map { scratch.url.appendingPathComponent("opened-\($0).json") }
        try await runner.run { workspace in
            for export in exports {
                try await workspace.run(candidate, arguments: ["open", "3"], environment: [
                    "MATRIX_ROOT": workspace.directory.deletingLastPathComponent().path, "MATRIX_EXPORT": export.path
                ], timeout: 60)
            }
        }
        for export in exports {
            let observed = try SnapshotFile(contentsOf: export).snapshot
            #expect(Snapshot.compare(expected: upgraded, observed: observed).map(\.description) == [])
        }
    }
}
#endif
