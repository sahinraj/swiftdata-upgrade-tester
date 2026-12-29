import Foundation
import Testing
@testable import ReleaseWriter

/// A repository whose tag v1.0.0 holds `released.txt`, followed by a newer commit and an uncommitted edit.
struct SampleRepository {
    let url: URL

    init(in scratch: Scratch, fill: (URL) throws -> Void = { try Data("old".utf8).write(to: $0.released) }) throws {
        url = scratch.url.appendingPathComponent("sample")
        try Tool.run("/usr/bin/git", ["init", "--quiet", "--initial-branch=main", url.path])
        try fill(url)
        try commit("First")
        try Tool.git("tag", "v1.0.0", in: url)
    }

    func commit(_ message: String) throws {
        try Tool.git("add", "--all", in: url)
        try Tool.git("-c", "user.name=Sample", "-c", "user.email=sample@example.invalid",
                     "commit", "--quiet", "--message", message, in: url)
    }
}

private extension URL {
    var released: URL { appendingPathComponent("released.txt") }
}

@Suite struct CheckOutTests {
    @Test func sourceComesFromTheTagAlone() throws {
        let scratch = try Scratch()
        let sample = try SampleRepository(in: scratch)
        let tagged = try Tool.git("rev-parse", "HEAD", in: sample.url)
        try Data("newer".utf8).write(to: sample.url.released)
        try sample.commit("Second")
        try Data("uncommitted".utf8).write(to: sample.url.released)
        // A branch with the same name must not win over the tag.
        try Tool.git("branch", "v1.0.0", in: sample.url)

        let source = scratch.url.appendingPathComponent("source")
        let release = try Capture.checkOut("v1.0.0", of: sample.url, into: source)
        #expect(release == Release(tag: "v1.0.0", commit: tagged))
        #expect(try String(contentsOf: source.released, encoding: .utf8) == "old")
    }

    @Test func annotatedTagIsRecordedByItsCommit() throws {
        let scratch = try Scratch()
        let sample = try SampleRepository(in: scratch)
        try Tool.git("-c", "user.name=Sample", "-c", "user.email=sample@example.invalid",
                     "tag", "--annotate", "--message", "Notes", "v1.0.1", in: sample.url)
        let release = try Capture.checkOut("v1.0.1", of: sample.url, into: scratch.url.appendingPathComponent("source"))
        #expect(release.commit == (try Tool.git("rev-parse", "HEAD", in: sample.url)))
    }

    @Test(arguments: ["main", "v9.9.9", "HEAD", ""]) func onlyATagNamesARelease(name: String) throws {
        let scratch = try Scratch()
        let sample = try SampleRepository(in: scratch)
        #expect(throws: CaptureError.notATag(name)) {
            try Capture.checkOut(name, of: sample.url, into: scratch.url.appendingPathComponent("source"))
        }
    }
}
