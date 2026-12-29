import Foundation
import Testing
@testable import ReleaseWriter

/// Starts a process that ignores SIGTERM in its own process group, as SwiftPM does with compilers, and
/// waits until it is running. Each process writes its identifier into `directory`.
private func startingDescendant(in directory: URL) -> String {
    """
    /usr/bin/perl -e '$SIG{TERM} = "IGNORE"; setpgrp(0, 0); open(F, ">", $ARGV[0]); print F $$; close F; \
    sleep 600' '\(directory.path)/descendant' &
    while ! [ -s '\(directory.path)/descendant' ]; do sleep 0.01; done
    """
}

/// Checks that a process a script recorded is gone. Waits briefly, because the system reaps orphans.
private func hasEnded(_ name: String, in directory: URL) throws -> Bool {
    let text = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    let process = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
    for _ in 0..<200 {
        if kill(process, 0) == -1, errno == ESRCH { return true }
        usleep(10_000)
    }
    kill(process, SIGKILL)
    return false
}

@Suite struct ToolTests {
    /// Stands in for a build that hangs: neither the driver nor its compiler reacts to SIGTERM.
    @Test func hungBuildIsStoppedWithEverythingItStarted() throws {
        let scratch = try Scratch()
        let sample = try SampleRepository(in: scratch)
        let archives = scratch.url.appendingPathComponent("archives")
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: false)
        let swift = scratch.url.appendingPathComponent("swift")
        try Data("""
            #!/bin/sh
            trap '' TERM
            echo $$ > '\(scratch.url.path)/driver'
            \(startingDescendant(in: scratch.url))
            while :; do sleep 0.1; done
            """.utf8).write(to: swift)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: swift.path)

        let started = Date()
        #expect(throws: CaptureError.toolTimedOut("swift")) {
            try Capture.run(tag: "v1.0.0", of: sample.url, schema: 1, expected: Data(),
                            to: Archive(at: archives.appendingPathComponent("one")),
                            swift: swift.path, buildTimeout: 2)
        }
        #expect(Date().timeIntervalSince(started) < 15)
        #expect(try hasEnded("driver", in: scratch.url))
        #expect(try hasEnded("descendant", in: scratch.url))
        #expect(try FileManager.default.contentsOfDirectory(atPath: archives.path) == [])
    }

    @Test func descendantsDoNotOutliveAToolThatFinishes() throws {
        let scratch = try Scratch()
        let output = try Tool.run("/bin/sh", ["-c", startingDescendant(in: scratch.url) + "\necho done"])
        #expect(output == "done")
        #expect(try hasEnded("descendant", in: scratch.url))
    }

    @Test func failingToolIsNamed() throws {
        #expect(throws: CaptureError.toolFailed("sh")) { try Tool.run("/bin/sh", ["-c", "exit 3"]) }
        #expect(throws: CaptureError.toolFailed("missing")) { try Tool.run("/usr/bin/missing", []) }
    }
}
