import Foundation
import Testing
@testable import FixtureKit

private let shell = URL(fileURLWithPath: "/bin/sh")
private let digest = String(repeating: "a", count: 64)

/// Writes a main store, a sidecar and an external payload, then exits.
private let writeStore = """
printf main > Notes.store
printf wal > Notes.store-wal
mkdir -p .Notes_SUPPORT/_EXTERNAL_DATA
printf blob > .Notes_SUPPORT/_EXTERNAL_DATA/payload
"""

private func description(store: String = "Notes.store") -> FixtureDescription {
    FixtureDescription(
        fixtureID: "notes-1.0-macos-small-r1", origin: "synthetic", schemaVersion: "1.0.0",
        writer: .init(tag: "v1.0.0", commit: String(repeating: "b", count: 40),
                      build: "1", xcode: "16F6", os: "24G84"),
        dataset: .init(id: "small", revision: 1, seed: 42),
        store: store, expectedSnapshotDigest: digest)
}

/// A unique temporary root holding an empty `data` directory. Removed when the test ends.
private final class Scratch {
    let root: URL
    var data: URL { root.appendingPathComponent("data") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FixtureKit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("data"),
                                                withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func file(_ path: String) -> URL { data.appendingPathComponent(path) }

    @discardableResult
    func seal(_ script: String = writeStore, as description: FixtureDescription = description(),
              limits: FixtureLimits = .init()) throws -> SealedFixture {
        let writer = try Fixture.runWriter(shell, arguments: ["-c", script], in: data, timeout: 20)
        return try Fixture.seal(writer, as: description, limits: limits)
    }

    @discardableResult
    func verify(_ sealed: SealedFixture, limits: FixtureLimits = .init()) throws -> FixtureManifest {
        try Fixture.verify(data, manifest: sealed.data, trustedDigest: sealed.digest, limits: limits)
    }

    /// Verifies an edited manifest whose digest is trusted, so only its content can be at fault.
    func verify(editing sealed: SealedFixture, _ edit: (inout FixtureManifest) -> Void) throws {
        var manifest = sealed.manifest
        edit(&manifest)
        let data = try manifest.canonicalData()
        try Fixture.verify(self.data, manifest: data, trustedDigest: Fixture.sha256(data))
    }
}

@Suite struct CaptureTests {
    @Test func cleanFixtureSealsAndVerifiesRepeatedly() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        #expect(sealed.manifest.files.map(\.path) == [
            ".Notes_SUPPORT/_EXTERNAL_DATA/payload", "Notes.store", "Notes.store-wal"
        ])
        #expect(sealed.manifest.files[1] == .init(
            path: "Notes.store", bytes: 4,
            sha256: "0d6e4079e36703ebd37c00722f5891d28b0e2811dc114b129215123adcce3605"))
        #expect(try scratch.verify(sealed) == sealed.manifest)
        #expect(try scratch.verify(sealed) == sealed.manifest)
    }

    @Test func sameContentSealsToSameDigest() throws {
        #expect(try Scratch().seal().digest == Scratch().seal().digest)
    }

    @Test func fixtureWithoutSidecarIsValid() throws {
        let scratch = try Scratch()
        try scratch.verify(scratch.seal("printf main > Notes.store"))
    }

    @Test func failedWriterIsRejected() throws {
        let scratch = try Scratch()
        #expect(throws: FixtureError.writerFailed(status: 3)) { try scratch.seal(writeStore + "\nexit 3") }
    }

    @Test func crashedWriterIsNotReportedAsAnExitStatus() throws {
        #expect(throws: FixtureError.writerCrashed(signal: SIGKILL)) { try Scratch().seal("kill -KILL $$") }
        #expect(throws: FixtureError.writerFailed(status: SIGKILL)) { try Scratch().seal("exit \(SIGKILL)") }
    }

    @Test(arguments: [.nan, .infinity, -1] as [TimeInterval])
    func invalidTimeoutIsRejectedBeforeLaunch(timeout: TimeInterval) throws {
        let scratch = try Scratch()
        #expect(throws: FixtureError.invalidTimeout) {
            try Fixture.runWriter(shell, arguments: ["-c", writeStore], in: scratch.data, timeout: timeout)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.data.path) == [])
    }

    /// These writers exit as soon as they are told to stop, one by signal and one with status zero.
    @Test(arguments: ["exec sleep 30", "trap 'exit 0' TERM; while :; do sleep 0.01; done"])
    func writerThatExitsAtItsTimeoutIsStillTimedOut(script: String) throws {
        let scratch = try Scratch()
        for _ in 1...20 {
            #expect(throws: FixtureError.writerTimedOut) {
                try Fixture.runWriter(shell, arguments: ["-c", script], in: scratch.data, timeout: 0.05)
            }
        }
    }

    @Test func writerThatIgnoresTerminationIsKilled() throws {
        let scratch = try Scratch()
        #expect(throws: FixtureError.writerTimedOut) {
            try Fixture.runWriter(shell, arguments: ["-c", "trap '' TERM; while :; do sleep 0.1; done"],
                                  in: scratch.data, timeout: 0.5)
        }
    }

    @Test func writerNeedsARealDirectory() throws {
        let scratch = try Scratch()
        let alias = scratch.root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: scratch.data)
        let file = scratch.root.appendingPathComponent("file")
        try Data().write(to: file)
        for (location, error) in [(alias, FixtureError.linkedEntry(".")), (file, .specialEntry(".")),
                                  (scratch.root.appendingPathComponent("absent"), .unreadable("."))] {
            #expect(throws: error) {
                try Fixture.runWriter(shell, arguments: ["-c", writeStore], in: location, timeout: 20)
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.data.path) == [])
    }

    @Test func unfinishedWriterIsStoppedAndRejected() throws {
        let scratch = try Scratch()
        #expect(throws: FixtureError.writerTimedOut) {
            try Fixture.runWriter(shell, arguments: ["-c", "printf main > Notes.store; exec sleep 30"],
                                  in: scratch.data, timeout: 0.5)
        }
    }

    /// The launched writer exits, but another process still has the store open in WAL mode.
    @Test func unclosedWriterIsRejected() throws {
        let scratch = try Scratch()
        let writer = try Fixture.runWriter(shell, arguments: ["-c", ":"], in: scratch.data, timeout: 20)

        let holder = Process()
        let input = Pipe(), output = Pipe()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        holder.arguments = [scratch.file("Notes.store").path]
        holder.standardInput = input
        holder.standardOutput = output
        try holder.run()
        defer {
            if holder.isRunning { holder.terminate() }
            holder.waitUntilExit()
        }
        input.fileHandleForWriting.write(Data("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE demo(id INTEGER);
        INSERT INTO demo VALUES (42);
        SELECT 'ready';

        """.utf8))
        var seen = Data()
        while !String(decoding: seen, as: UTF8.self).contains("ready") {
            let chunk = output.fileHandleForReading.availableData
            try #require(!chunk.isEmpty, "sqlite3 exited before the store was ready")
            seen.append(chunk)
        }

        #expect(throws: FixtureError.writerStillOpen("Notes.store")) {
            try Fixture.seal(writer, as: description())
        }
        try input.fileHandleForWriting.close()
        holder.waitUntilExit()
        try scratch.verify(Fixture.seal(writer, as: description()))
    }

    @Test func writerMustStartFromAnEmptyDirectory() throws {
        let scratch = try Scratch()
        try Data("old".utf8).write(to: scratch.file("Notes.store"))
        #expect(throws: FixtureError.directoryNotEmpty) { try scratch.seal() }
        #expect(try Data(contentsOf: scratch.file("Notes.store")) == Data("old".utf8))
    }

    @Test func declaredStoreMustExist() throws {
        let scratch = try Scratch()
        #expect(throws: FixtureError.invalidField("store")) {
            try scratch.seal(as: description(store: "Other.store"))
        }
    }

    @Test func manifestIsPublishedOnceAndOutsideTheFixture() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        let destination = scratch.root.appendingPathComponent("manifest.json")
        try sealed.writeManifest(to: destination)
        #expect(try Data(contentsOf: destination) == sealed.data)
        #expect(throws: FixtureError.manifestExists) { try sealed.writeManifest(to: destination) }

        #expect(throws: FixtureError.manifestInsideFixture) {
            try sealed.writeManifest(to: scratch.file("manifest.json"))
        }
        let alias = scratch.root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: scratch.file(".Notes_SUPPORT"))
        #expect(throws: FixtureError.manifestInsideFixture) {
            try sealed.writeManifest(to: alias.appendingPathComponent("manifest.json"))
        }
        try scratch.verify(sealed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.root.path).sorted()
                == ["alias", "data", "manifest.json"])
    }
}

@Suite struct InventoryTests {
    @Test func missingSidecarIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        try FileManager.default.removeItem(at: scratch.file("Notes.store-wal"))
        #expect(throws: FixtureError.inventoryMismatch([.missing("Notes.store-wal")])) { try scratch.verify(sealed) }
    }

    @Test func missingExternalPayloadIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        try FileManager.default.removeItem(at: scratch.file(".Notes_SUPPORT"))
        #expect(throws: FixtureError.inventoryMismatch([.missing(".Notes_SUPPORT/_EXTERNAL_DATA/payload")])) {
            try scratch.verify(sealed)
        }
    }

    @Test(arguments: ["WAL", "longer"])
    func changedContentIsRejected(replacement: String) throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        try Data(replacement.utf8).write(to: scratch.file("Notes.store-wal"))
        #expect(throws: FixtureError.inventoryMismatch([.changed("Notes.store-wal")])) { try scratch.verify(sealed) }
    }

    @Test func unexpectedFileIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        try Data().write(to: scratch.file("Notes.store-shm"))
        #expect(throws: FixtureError.inventoryMismatch([.unexpected("Notes.store-shm")])) {
            try scratch.verify(sealed)
        }
    }

    @Test func everyDifferenceIsReportedInPathOrder() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        try Data("MAIN".utf8).write(to: scratch.file("Notes.store"))
        try FileManager.default.removeItem(at: scratch.file("Notes.store-wal"))
        try Data().write(to: scratch.file("Extra"))
        #expect(throws: FixtureError.inventoryMismatch([
            .unexpected("Extra"), .changed("Notes.store"), .missing("Notes.store-wal")
        ])) { try scratch.verify(sealed) }
    }

    /// The link target has identical bytes, so only the link check can catch it.
    @Test func symlinkIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        let outside = scratch.root.appendingPathComponent("outside")
        try FileManager.default.moveItem(at: scratch.file("Notes.store-wal"), to: outside)
        try FileManager.default.createSymbolicLink(at: scratch.file("Notes.store-wal"), withDestinationURL: outside)
        #expect(throws: FixtureError.linkedEntry("Notes.store-wal")) { try scratch.verify(sealed) }
    }

    @Test func symlinkedDirectoryIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        let outside = scratch.root.appendingPathComponent("outside")
        try FileManager.default.moveItem(at: scratch.file(".Notes_SUPPORT"), to: outside)
        try FileManager.default.createSymbolicLink(at: scratch.file(".Notes_SUPPORT"), withDestinationURL: outside)
        #expect(throws: FixtureError.linkedEntry(".Notes_SUPPORT")) { try scratch.verify(sealed) }
    }

    @Test func symlinkedRootIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        let alias = scratch.root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: scratch.data)
        #expect(throws: FixtureError.linkedEntry(".")) {
            try Fixture.verify(alias, manifest: sealed.data, trustedDigest: sealed.digest)
        }
    }

    @Test func hardLinkIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        try FileManager.default.linkItem(at: scratch.file("Notes.store"),
                                         to: scratch.root.appendingPathComponent("outside"))
        #expect(throws: FixtureError.linkedEntry("Notes.store")) { try scratch.verify(sealed) }
    }

    /// Runs `change` after the directory has been listed but before any content is read.
    private func files(in scratch: Scratch, changing change: () throws -> Void) throws {
        _ = try Inventory.files(in: scratch.data, limits: .init(), afterWalk: change)
    }

    /// The replacement has the same name, size and bytes, so only its identity gives it away.
    @Test func fileReplacedAfterListingIsRejected() throws {
        let scratch = try Scratch()
        try scratch.seal()
        #expect(throws: FixtureError.changedDuringCapture) {
            try files(in: scratch) {
                let copy = scratch.root.appendingPathComponent("copy")
                try FileManager.default.copyItem(at: scratch.file("Notes.store"), to: copy)
                #expect(rename(copy.path, scratch.file("Notes.store").path) == 0)
            }
        }
    }

    @Test func fileLinkedAfterListingIsRejected() throws {
        let scratch = try Scratch()
        try scratch.seal()
        #expect(throws: FixtureError.linkedEntry("Notes.store")) {
            try files(in: scratch) {
                try FileManager.default.linkItem(at: scratch.file("Notes.store"),
                                                 to: scratch.root.appendingPathComponent("outside"))
            }
        }
    }

    /// The link leads to the original files, so their identities match and only refusing the link helps.
    @Test(arguments: [".Notes_SUPPORT", ".Notes_SUPPORT/_EXTERNAL_DATA", "Notes.store"])
    func entrySwappedForALinkAfterListingIsRejected(path: String) throws {
        let scratch = try Scratch()
        try scratch.seal()
        #expect(throws: FixtureError.changedDuringCapture) {
            try files(in: scratch) {
                let outside = scratch.root.appendingPathComponent("outside")
                try FileManager.default.moveItem(at: scratch.file(path), to: outside)
                try FileManager.default.createSymbolicLink(at: scratch.file(path), withDestinationURL: outside)
            }
        }
    }

    /// Swift sees a slash followed by a combining mark as one character, which is not a slash.
    @Test func directoryIsNotFollowedWhenAFileNameStartsWithACombiningMark() throws {
        let scratch = try Scratch()
        try scratch.seal("printf main > Notes.store; mkdir sub; printf x > sub/\u{301}f")
        #expect(throws: FixtureError.changedDuringCapture) {
            try files(in: scratch) {
                let outside = scratch.root.appendingPathComponent("outside")
                try FileManager.default.moveItem(at: scratch.file("sub"), to: outside)
                try FileManager.default.createSymbolicLink(at: scratch.file("sub"), withDestinationURL: outside)
            }
        }
    }

    /// Some filesystems give the pipe the inode of the file it replaces, so identity alone is not enough.
    @Test func emptyFileReplacedByAPipeIsRejected() throws {
        for _ in 1...20 {
            let scratch = try Scratch()
            try scratch.seal("printf main > Notes.store; : > empty")
            #expect(throws: FixtureError.changedDuringCapture) {
                try files(in: scratch) {
                    #expect(unlink(scratch.file("empty").path) == 0)
                    #expect(mkfifo(scratch.file("empty").path, 0o600) == 0)
                }
            }
        }
    }

    /// The inventory keeps reading the directory it opened, not whatever now has its name.
    @Test func rootSwappedAfterListingIsNotFollowed() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        let decoy = scratch.root.appendingPathComponent("decoy")
        try FileManager.default.createDirectory(at: decoy, withIntermediateDirectories: false)
        let files = try Inventory.files(in: scratch.data, limits: .init(), afterWalk: {
            try FileManager.default.moveItem(at: scratch.data, to: scratch.root.appendingPathComponent("moved"))
            try FileManager.default.createSymbolicLink(at: scratch.data, withDestinationURL: decoy)
        })
        #expect(files == sealed.manifest.files)
    }

    @Test func interruptedCallsAreRetriedAndOtherFailuresAreNot() {
        for (code, attempts, outcome) in [(EINTR, 3, 7), (EIO, 1, -1), (EACCES, 1, -1)] {
            var calls = 0
            let result = retryingInterruptedCall { () -> Int in
                calls += 1
                errno = code
                return calls < 3 ? -1 : 7
            }
            #expect(calls == attempts)
            #expect(result == outcome)
        }
    }

    @Test func namedPipeIsRejectedWithoutOpeningIt() throws {
        let scratch = try Scratch()
        #expect(throws: FixtureError.specialEntry("pipe")) { try scratch.seal(writeStore + "\nmkfifo pipe") }
    }

    @Test func limitsAreEnforcedOnDisk() throws {
        #expect(throws: FixtureError.limitExceeded("totalBytes")) {
            try Scratch().seal(limits: .init(totalBytes: 10))
        }
        #expect(throws: FixtureError.limitExceeded("entries")) { try Scratch().seal(limits: .init(entries: 3)) }
        #expect(throws: FixtureError.limitExceeded("depth")) { try Scratch().seal(limits: .init(depth: 2)) }
    }
}

@Suite struct ManifestTests {
    @Test func untrustedDigestIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        #expect(throws: FixtureError.untrustedManifest) {
            try Fixture.verify(scratch.data, manifest: sealed.data, trustedDigest: digest)
        }
    }

    @Test(arguments: ["../outside", "/etc/hosts", "a/../b", "./a", "a//b", "a/", "", "a\\b", "a\u{0}b", "a\nb",
                      "../\u{301}outside", "a/../\u{301}b"])
    func pathTraversalIsRejected(path: String) throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        #expect(throws: FixtureError.unsafePath(path)) {
            try scratch.verify(editing: sealed) { $0.files[0].path = path }
        }
    }

    @Test(arguments: ["NOTES.store", "Notes.STORE"])
    func caseCollisionIsRejected(path: String) throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal("printf main > Notes.store")
        #expect(throws: FixtureError.collidingPaths("Notes.store")) {
            try scratch.verify(editing: sealed) {
                $0.files.insert(.init(path: path, bytes: 0, sha256: digest), at: 0)
            }
        }
    }

    @Test(arguments: ["production", "Synthetic", ""])
    func onlySyntheticOriginIsAccepted(origin: String) throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        #expect(throws: FixtureError.invalidField("origin")) {
            try scratch.verify(editing: sealed) { $0.origin = origin }
        }
        var stated = description()
        stated.origin = origin
        #expect(throws: FixtureError.invalidField("origin")) { try Scratch().seal(as: stated) }
    }

    @Test func omittedOriginIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        let text = String(decoding: sealed.data, as: UTF8.self)
            .replacingOccurrences(of: #""origin":"synthetic","#, with: "")
        let data = Data(text.utf8)
        #expect(data != sealed.data)
        #expect(throws: FixtureError.malformedManifest) {
            try Fixture.verify(scratch.data, manifest: data, trustedDigest: Fixture.sha256(data))
        }
    }

    @Test func unknownFieldIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        let text = String(decoding: sealed.data, as: UTF8.self).dropLast() + #","zz":1}"#
        let data = Data(text.utf8)
        #expect(throws: FixtureError.malformedManifest) {
            try Fixture.verify(scratch.data, manifest: data, trustedDigest: Fixture.sha256(data))
        }
    }

    @Test func futureFormatIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        #expect(throws: FixtureError.unsupportedFormat(2)) {
            try scratch.verify(editing: sealed) { $0.format = 2 }
        }
    }

    @Test func incompleteProvenanceIsRejected() throws {
        let edits: [(String, @Sendable (inout FixtureDescription) -> Void)] = [
            ("fixtureID", { $0.fixtureID = "../notes" }),
            ("schemaVersion", { $0.schemaVersion = "1.0" }),
            ("writer.tag", { $0.writer.tag = "" }),
            ("writer.commit", { $0.writer.commit = "<full-commit>" }),
            ("writer.build", { $0.writer.build = "<build-id>" }),
            ("writer.xcode", { $0.writer.xcode = " " }),
            ("writer.os", { $0.writer.os = "<runtime-build>" }),
            ("dataset.id", { $0.dataset.id = "" }),
            ("dataset.revision", { $0.dataset.revision = 0 }),
            ("expectedSnapshotDigest", { $0.expectedSnapshotDigest = "abc" })
        ]
        for (field, edit) in edits {
            var changed = description()
            edit(&changed)
            #expect(throws: FixtureError.invalidField(field)) { try Scratch().seal(as: changed) }
        }
    }

    @Test func unsortedOrOversizedInventoryIsRejected() throws {
        let scratch = try Scratch()
        let sealed = try scratch.seal()
        #expect(throws: FixtureError.invalidField("files")) {
            try scratch.verify(editing: sealed) { $0.files.reverse() }
        }
        #expect(throws: FixtureError.limitExceeded("totalBytes")) {
            try scratch.verify(editing: sealed) {
                $0.files[0].bytes = .max
                $0.files[1].bytes = .max
            }
        }
        #expect(throws: FixtureError.invalidField("files.bytes")) {
            try scratch.verify(editing: sealed) { $0.files[0].bytes = -1 }
        }
    }
}

private final class Signals: @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [(target: pid_t, reserved: Bool)] = []

    func add(_ target: pid_t, whileReserved reserved: Bool) { lock.withLock { sent.append((target, reserved)) } }
    var targets: [pid_t] { lock.withLock { sent.map(\.target) } }
    var allReserved: Bool { lock.withLock { sent.allSatisfy(\.reserved) } }
}

@Suite struct SupervisedProcessTests {
    private func launch(_ script: String) throws -> SupervisedProcess {
        try SupervisedProcess(launching: shell, arguments: ["-c", script], environment: [:],
                              in: FileManager.default.temporaryDirectory)
    }

    @Test func exitStatusAndSignalAreDistinct() throws {
        #expect(try launch("exit 0").wait() == .status(0))
        #expect(try launch("exit 255").wait() == .status(255))
        #expect(try launch("kill -KILL $$").wait() == .signal(SIGKILL))
    }

    /// After reaping, the identifier may belong to another process.
    @Test func reapedChildIsNeverSignalled() throws {
        let process = try launch(":")
        #expect(process.wait() == .status(0))
        #expect(!process.send(0))
    }

    /// The child is gone long before the reason is noted, but `wait` must not return until it is.
    @Test func reasonForASignalIsRecordedBeforeWaitReturns() throws {
        let process = try launch("exec sleep 30")
        let recorded = DispatchSemaphore(value: 0)
        process.schedule(after: 0) {
            process.send(SIGTERM) {
                Thread.sleep(forTimeInterval: 0.3)
                recorded.signal()
            }
        }
        #expect(process.wait() == .signal(SIGTERM))
        #expect(recorded.wait(timeout: .now()) == .success)
    }

    /// A script that signals its whole group, as cleanup traps do, must not reach this process.
    @Test func childHasItsOwnProcessGroup() throws {
        let process = try launch("exec sleep 30")
        let group = getpgid(process.identifier)
        process.send(SIGKILL)
        #expect(process.wait() == .signal(SIGKILL))
        // Without its own group, the next child would end this test run.
        try #require(group == process.identifier)
        #expect(try launch("kill -TERM 0; sleep 30").wait() == .signal(SIGTERM))
    }

    /// A process that a tool started can exit after it is found, and an unrelated process can then get its
    /// identifier. Here that has already happened when cleanup looks at the list.
    @Test func cleanupNeverSignalsAProcessThatTookOverAnIdentifier() throws {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("Output-\(UUID().uuidString)")
        try Data().write(to: output)
        defer { try? FileManager.default.removeItem(at: output) }
        let replacement = try launch("exec sleep 30")
        let signals = Signals()
        let tool = try SupervisedProcess(
            launching: shell, arguments: ["-c", "exit 0"], environment: [:],
            in: FileManager.default.temporaryDirectory, mode: .tool(output: output),
            system: ProcessSystem(signal: { target, signal in
                // The tool's own identifier must still be taken, or its group could be someone else's.
                signals.add(target, whileReserved: kill(abs(target), 0) == 0)
                return kill(target, signal)
            }, session: { _ in [replacement.identifier] }))

        #expect(tool.wait() == .status(0))
        #expect(signals.targets == [-tool.identifier])
        #expect(signals.allReserved)
        #expect(tool.leftRunning == [replacement.identifier])
        // The replacement still reacts to this, so nothing else ended it.
        #expect(replacement.send(SIGTERM))
        #expect(replacement.wait() == .signal(SIGTERM))
    }

    /// Threads that belong to a pool often block signals, which a child would otherwise inherit.
    @Test func childDoesNotInheritBlockedSignals() throws {
        var blocked = sigset_t(), previous = sigset_t()
        sigemptyset(&blocked)
        sigaddset(&blocked, SIGTERM)
        #expect(pthread_sigmask(SIG_BLOCK, &blocked, &previous) == 0)
        defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }
        let process = try launch("exec sleep 5")
        #expect(process.send(SIGTERM))
        #expect(process.wait() == .signal(SIGTERM))
    }

    @Test func childGetsOnlyTheGivenEnvironmentAndDirectory() throws {
        let scratch = try Scratch()
        let process = try SupervisedProcess(
            launching: shell, arguments: ["-c", #"[ "$GIVEN" = yes ] && [ -z "$HOME" ] && : > here"#],
            environment: ["GIVEN": "yes"], in: scratch.data)
        #expect(process.wait() == .status(0))
        #expect(FileManager.default.fileExists(atPath: scratch.file("here").path))
    }
}
