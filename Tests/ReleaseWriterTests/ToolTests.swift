import Foundation
import Testing
@testable import ReleaseWriter

/// Starts a process that ignores SIGTERM and waits until it is running. It writes its identifier into
/// `directory` and ends by itself after a minute.
private func starting(_ name: String, inOwnGroup: Bool = false, in directory: URL) -> String {
    """
    /usr/bin/perl -e '$SIG{TERM} = "IGNORE"; setpgrp(0, 0) if $ARGV[1]; open(F, ">", $ARGV[0]); print F $$; \
    close F; sleep 60' '\(directory.path)/\(name)' \(inOwnGroup ? 1 : 0) &
    while ! [ -s '\(directory.path)/\(name)' ]; do sleep 0.01; done
    """
}

private func identifier(_ name: String, in directory: URL) throws -> pid_t {
    let text = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    return try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
}

/// Waits briefly, because the system reaps orphans.
private func hasEnded(_ process: pid_t) -> Bool {
    for _ in 0..<200 {
        if kill(process, 0) == -1, errno == ESRCH { return true }
        usleep(10_000)
    }
    return false
}

@Suite struct ToolTests {
    /// Stands in for a build that hangs: neither the driver nor what it started reacts to SIGTERM.
    @Test func hungBuildIsStoppedAndStrayProcessesAreReported() throws {
        let scratch = try Scratch()
        let sample = try SampleRepository(in: scratch)
        let archives = scratch.url.appendingPathComponent("archives")
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: false)
        let swift = scratch.url.appendingPathComponent("swift")
        try Data("""
            #!/bin/sh
            trap '' TERM
            echo $$ > '\(scratch.url.path)/driver'
            \(starting("helper", in: scratch.url))
            \(starting("compiler", inOwnGroup: true, in: scratch.url))
            while :; do sleep 0.1; done
            """.utf8).write(to: swift)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: swift.path)

        let started = Date()
        #expect {
            try Capture.run(tag: "v1.0.0", of: sample.url, schema: 1, expected: Data(),
                            to: Archive(at: archives.appendingPathComponent("one")),
                            swift: swift.path, buildTimeout: 3)
        } throws: { error in
            let compiler = try identifier("compiler", in: scratch.url)
            return error as? CaptureError == .toolTimedOut("swift", leftRunning: [compiler])
        }
        #expect(Date().timeIntervalSince(started) < 20)
        let compiler = try identifier("compiler", in: scratch.url)
        #expect(kill(compiler, SIGKILL) == 0, "It was signalled although the tool does not own it")
        #expect(hasEnded(try identifier("driver", in: scratch.url)))
        #expect(hasEnded(try identifier("helper", in: scratch.url)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: archives.path) == [])
    }

    @Test func groupDoesNotOutliveAToolThatFinishes() throws {
        let scratch = try Scratch()
        let output = try Tool.run("/bin/sh", ["-c", starting("helper", in: scratch.url) + "\necho done"])
        #expect(output == "done")
        #expect(hasEnded(try identifier("helper", in: scratch.url)))
    }

    @Test func toolThatLeavesAStrayProcessIsRefused() throws {
        let scratch = try Scratch()
        #expect {
            try Tool.run("/bin/sh", ["-c", starting("compiler", inOwnGroup: true, in: scratch.url)])
        } throws: { error in
            let compiler = try identifier("compiler", in: scratch.url)
            return error as? CaptureError == .toolLeftProcesses("sh", [compiler])
        }
        let compiler = try identifier("compiler", in: scratch.url)
        #expect(kill(compiler, SIGKILL) == 0, "It was signalled although the tool does not own it")
    }

    @Test func failingToolIsNamed() throws {
        #expect(throws: CaptureError.toolFailed("sh")) { try Tool.run("/bin/sh", ["-c", "exit 3"]) }
        #expect(throws: CaptureError.toolFailed("missing")) { try Tool.run("/usr/bin/missing", []) }
    }
}
