import FixtureKit
import Foundation
import Testing
@testable import TrialRunner

private let shell = URL(fileURLWithPath: "/bin/sh")

/// A sealed synthetic fixture beside an empty workspace root. Removed when the test ends.
private final class Scratch: Sendable {
    let root: URL
    let sealed: SealedFixture
    let original: [String: Data]
    var fixture: URL { root.appendingPathComponent("baseline") }
    var workspaces: URL { root.appendingPathComponent("workspaces") }

    init() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrialRunner-\(UUID().uuidString)")
        let fixture = root.appendingPathComponent("baseline")
        for directory in [fixture, root.appendingPathComponent("workspaces")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let writer = try Fixture.runWriter(shell, arguments: ["-c", """
            printf main > Notes.store
            printf wal > Notes.store-wal
            mkdir -p .Notes_SUPPORT/_EXTERNAL_DATA
            printf blob > .Notes_SUPPORT/_EXTERNAL_DATA/payload
            """], in: fixture, timeout: 20)
        self.root = root
        sealed = try Fixture.seal(writer, as: FixtureDescription(
            fixtureID: "notes-1.0-macos-small-r1", origin: "synthetic", schemaVersion: "1.0.0",
            writer: .init(tag: "v1.0.0", commit: String(repeating: "b", count: 40),
                          build: "1", xcode: "16F6", os: "24G84"),
            dataset: .init(id: "small", revision: 1, seed: 42), store: "Notes.store",
            expectedSnapshotDigest: String(repeating: "a", count: 64)))
        original = try contents(of: fixture)
    }

    deinit {
        _ = chmod(fixture.path, 0o700)
        try? FileManager.default.removeItem(at: root)
    }

    func runner(workspaceRoot: URL? = nil,
                copy: @escaping TrialRunner.Copy = TrialRunner.copyTree) -> TrialRunner {
        TrialRunner(fixture: fixture, manifest: sealed.data, trustedDigest: sealed.digest,
                    workspaceRoot: workspaceRoot ?? workspaces, copy: copy)
    }

    /// The two promises every trial makes, whatever its outcome.
    func expectCleanAndIntact(sourceLocation: SourceLocation = #_sourceLocation) throws {
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: workspaces.path)
        #expect(leftovers == [], "workspace was not removed", sourceLocation: sourceLocation)
        #expect(try contents(of: self.fixture) == original, "original fixture changed", sourceLocation: sourceLocation)
        #expect(throws: Never.self, "original inventory no longer matches", sourceLocation: sourceLocation) {
            try Fixture.verify(self.fixture, manifest: self.sealed.data, trustedDigest: self.sealed.digest)
        }
    }
}

/// Every regular file below `directory` with its bytes.
private func contents(of directory: URL) throws -> [String: Data] {
    var files: [String: Data] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: directory.path) {
        let file = directory.appendingPathComponent(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { continue }
        files[path] = try Data(contentsOf: file)
    }
    return files
}

/// Changes, adds and removes files the way a store migration does.
@Sendable private func migrate(_ workspace: TrialWorkspace) throws {
    try Data("migrated".utf8).write(to: workspace.store)
    try Data("new blob".utf8).write(
        to: workspace.directory.appendingPathComponent(".Notes_SUPPORT/_EXTERNAL_DATA/payload"))
    try FileManager.default.removeItem(at: workspace.directory.appendingPathComponent("Notes.store-wal"))
    try Data("shm".utf8).write(to: workspace.directory.appendingPathComponent("Notes.store-shm"))
}

/// Suspends callers until `count` of them have arrived, so trials provably overlap.
private actor Gathering {
    private let count: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) { self.count = count }

    func arrive() async {
        await withCheckedContinuation { continuation in
            waiting.append(continuation)
            guard waiting.count == count else { return }
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }
}

private struct MigrationFailure: Error, Equatable {}

@Suite(.timeLimit(.minutes(1))) struct IsolationTests {
    @Test func migrationChangesOnlyItsWorkingCopy() async throws {
        let scratch = try Scratch()
        let migrated = try await scratch.runner().run { workspace in
            #expect(try contents(of: workspace.directory) == scratch.original)
            try migrate(workspace)
            return try contents(of: workspace.directory)
        }
        #expect(migrated == [
            "Notes.store": Data("migrated".utf8),
            "Notes.store-shm": Data("shm".utf8),
            ".Notes_SUPPORT/_EXTERNAL_DATA/payload": Data("new blob".utf8)
        ])
        try scratch.expectCleanAndIntact()
    }

    @Test func repeatedTrialsStartFromTheSameBytes() async throws {
        let scratch = try Scratch()
        var directories = Set<URL>()
        for _ in 1...10 {
            directories.insert(try await scratch.runner().run { workspace in
                #expect(try contents(of: workspace.directory) == scratch.original)
                try migrate(workspace)
                return workspace.directory
            })
            try scratch.expectCleanAndIntact()
        }
        #expect(directories.count == 10)
    }

    @Test func concurrentTrialsDoNotShareAWorkspace() async throws {
        let scratch = try Scratch()
        let bothOpen = Gathering(2), bothWritten = Gathering(2)
        let trial: @Sendable (String) async throws -> URL = { marker in
            try await scratch.runner().run { workspace in
                await bothOpen.arrive()
                try Data(marker.utf8).write(to: workspace.store)
                await bothWritten.arrive()
                #expect(try Data(contentsOf: workspace.store) == Data(marker.utf8))
                return workspace.directory
            }
        }
        async let first = trial("first")
        async let second = trial("second")
        let directories = try await [first, second]
        #expect(directories[0] != directories[1])
        try scratch.expectCleanAndIntact()
    }

    @Test func readOnlyFixtureGetsAWritableCopy() async throws {
        let scratch = try Scratch()
        let store = scratch.fixture.appendingPathComponent("Notes.store")
        #expect(chmod(store.path, 0o400) == 0)
        #expect(chmod(scratch.fixture.path, 0o500) == 0)
        try await scratch.runner().run(migrate)
        try scratch.expectCleanAndIntact()
        #expect(try FileManager.default.attributesOfItem(atPath: store.path)[.posixPermissions] as? Int == 0o400)
    }
}

@Suite(.timeLimit(.minutes(1))) struct RefusalTests {
    @Test func missingSidecarStopsTheTrial() async throws {
        let scratch = try Scratch()
        try FileManager.default.removeItem(at: scratch.fixture.appendingPathComponent("Notes.store-wal"))
        await #expect(throws: FixtureError.inventoryMismatch([.missing("Notes.store-wal")])) {
            try await scratch.runner().run { _ in Issue.record("migration ran on an incomplete fixture") }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.workspaces.path) == [])
    }

    @Test func sidecarLostWhileCopyingStopsTheTrial() async throws {
        let scratch = try Scratch()
        let runner = scratch.runner { source, destination in
            try TrialRunner.copyTree(source, destination)
            try FileManager.default.removeItem(at: destination.appendingPathComponent("Notes.store-wal"))
        }
        let error = await #expect(throws: TrialError.self) {
            try await runner.run { _ in Issue.record("migration ran on an incomplete copy") }
        }
        guard case .copyRejected(.inventoryMismatch([.missing("Notes.store-wal")])) = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    @Test func interruptedCopyIsRemoved() async throws {
        let scratch = try Scratch()
        let runner = scratch.runner { source, destination in
            try TrialRunner.copyTree(source, destination)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let error = await #expect(throws: TrialError.self) {
            try await runner.run { _ in Issue.record("migration ran on an interrupted copy") }
        }
        guard case .copyFailed = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    @Test func untrustedManifestStopsTheTrial() async throws {
        let scratch = try Scratch()
        let runner = TrialRunner(fixture: scratch.fixture, manifest: scratch.sealed.data,
                                 trustedDigest: String(repeating: "0", count: 64),
                                 workspaceRoot: scratch.workspaces)
        await #expect(throws: FixtureError.untrustedManifest) {
            try await runner.run { _ in Issue.record("migration ran on an untrusted fixture") }
        }
        try scratch.expectCleanAndIntact()
    }

    @Test(arguments: ["baseline", "baseline/.Notes_SUPPORT", "alias", "alias/.Notes_SUPPORT",
                      "workspaces/../baseline"])
    func destinationInsideTheFixtureIsRefused(_ path: String) async throws {
        let scratch = try Scratch()
        try FileManager.default.createSymbolicLink(at: scratch.root.appendingPathComponent("alias"),
                                                   withDestinationURL: scratch.fixture)
        let runner = scratch.runner(workspaceRoot: scratch.root.appendingPathComponent(path))
        let error = await #expect(throws: TrialError.self) {
            try await runner.run { _ in Issue.record("migration ran inside the fixture") }
        }
        guard case .destinationInsideFixture = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    @Test func linkedPathToTheFixtureDoesNotHideContainment() async throws {
        let scratch = try Scratch()
        let link = scratch.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch.root)
        let runner = TrialRunner(fixture: link.appendingPathComponent("baseline"), manifest: scratch.sealed.data,
                                 trustedDigest: scratch.sealed.digest, workspaceRoot: scratch.fixture)
        let error = await #expect(throws: TrialError.self) {
            try await runner.run { _ in Issue.record("migration ran inside the fixture") }
        }
        guard case .destinationInsideFixture = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    /// The runner cannot stop a migration from reaching outside its copy, but it must not report success.
    @Test func damageToTheOriginalReplacesTheResult() async throws {
        let scratch = try Scratch()
        let error = await #expect(throws: TrialError.self) {
            try await scratch.runner().run { _ in
                try Data("damaged".utf8).write(to: scratch.fixture.appendingPathComponent("Notes.store"))
                throw MigrationFailure()
            }
        }
        guard case .fixtureChanged(.inventoryMismatch([.changed("Notes.store")]), let cause) = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        #expect(cause is MigrationFailure)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.workspaces.path) == [])
    }
}

@Suite(.timeLimit(.minutes(1))) struct RelativePathTests {
    /// Unlike `URL(fileURLWithPath:)`, a URL parsed from a string does not remember the directory it was
    /// relative to. This is the only test that changes the process's working directory.
    @Test func laterWorkingDirectoryChangeDoesNotRedirectPaths() async throws {
        let scratch = try Scratch()
        let original = FileManager.default.currentDirectoryPath
        defer { #expect(chdir(original) == 0) }
        let elsewhere = scratch.root.appendingPathComponent("elsewhere")
        for path in ["captured", "elsewhere"] {
            try FileManager.default.createDirectory(at: scratch.root.appendingPathComponent(path),
                                                    withIntermediateDirectories: false)
        }

        #expect(chdir(scratch.root.path) == 0)
        let writer = try Fixture.runWriter(shell, arguments: ["-c", "printf main > Notes.store"],
                                           in: #require(URL(string: "captured")), timeout: 20)
        let runner = TrialRunner(fixture: try #require(URL(string: "baseline")), manifest: scratch.sealed.data,
                                 trustedDigest: scratch.sealed.digest,
                                 workspaceRoot: try #require(URL(string: "workspaces")))
        #expect(chdir(elsewhere.path) == 0)

        let manifest = scratch.sealed.manifest
        let sealed = try Fixture.seal(writer, as: FixtureDescription(
            fixtureID: manifest.fixtureID, origin: manifest.origin, schemaVersion: manifest.schemaVersion,
            writer: manifest.writer, dataset: manifest.dataset, store: manifest.store,
            expectedSnapshotDigest: manifest.expectedSnapshotDigest))
        #expect(sealed.manifest.files.map(\.path) == ["Notes.store"])
        #expect(throws: FixtureError.manifestInsideFixture) {
            try sealed.writeManifest(to: scratch.root.appendingPathComponent("captured/manifest.json"))
        }

        let parent = try await runner.run { workspace in
            workspace.directory.deletingLastPathComponent().deletingLastPathComponent()
                .resolvingSymlinksInPath().path
        }
        #expect(parent == scratch.workspaces.resolvingSymlinksInPath().path)
        try scratch.expectCleanAndIntact()
    }
}

@Suite(.timeLimit(.minutes(1))) struct CleanupTests {
    @Test func thrownErrorCleansUp() async throws {
        let scratch = try Scratch()
        await #expect(throws: MigrationFailure()) {
            try await scratch.runner().run { workspace in
                try migrate(workspace)
                throw MigrationFailure()
            }
        }
        try scratch.expectCleanAndIntact()
    }

    @Test func cancellationCleansUp() async throws {
        let scratch = try Scratch()
        let migrated = Gathering(2)
        let trial = Task {
            try await scratch.runner().run { workspace in
                try migrate(workspace)
                await migrated.arrive()
                try await Task.sleep(for: .seconds(600))
            }
        }
        await migrated.arrive()
        trial.cancel()
        await #expect(throws: CancellationError.self) { try await trial.value }
        try scratch.expectCleanAndIntact()
    }

    @Test func migrationThatIgnoresCancellationDoesNotPass() async throws {
        let scratch = try Scratch()
        let trial = Task {
            try await scratch.runner().run { workspace in
                withUnsafeCurrentTask { $0?.cancel() }
                try migrate(workspace)
            }
        }
        await #expect(throws: CancellationError.self) { try await trial.value }
        try scratch.expectCleanAndIntact()
    }

    @Test func successfulChildWorksInsideTheCopy() async throws {
        let scratch = try Scratch()
        let store = try await scratch.runner().run { workspace in
            try await workspace.run(shell, arguments: ["-c", "printf migrated > Notes.store"], timeout: 20)
            return try Data(contentsOf: workspace.store)
        }
        #expect(store == Data("migrated".utf8))
        try scratch.expectCleanAndIntact()
    }

    @Test func crashedChildCleansUp() async throws {
        let scratch = try Scratch()
        let error = await #expect(throws: TrialError.self) {
            try await scratch.runner().run { workspace in
                try await workspace.run(shell, arguments: ["-c", "printf half > Notes.store; kill -KILL $$"],
                                        timeout: 20)
            }
        }
        guard case .childCrashed(signal: SIGKILL) = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    @Test func failedChildCleansUp() async throws {
        let scratch = try Scratch()
        let error = await #expect(throws: TrialError.self) {
            try await scratch.runner().run { workspace in
                try await workspace.run(shell, arguments: ["-c", "printf half > Notes.store; exit 3"], timeout: 20)
            }
        }
        guard case .childFailed(status: 3) = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    @Test func hungChildIsKilledAtItsTimeout() async throws {
        let scratch = try Scratch()
        let error = await #expect(throws: TrialError.self) {
            try await scratch.runner().run { workspace in
                try await workspace.run(shell, arguments: ["-c", "exec sleep 600"], timeout: 0.5)
            }
        }
        guard case .childTimedOut = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    @Test func cancellationKillsTheChildBeforeCleaningUp() async throws {
        let scratch = try Scratch()
        let report = scratch.root.appendingPathComponent("pid")
        let trial = Task {
            try await scratch.runner().run { workspace in
                try await workspace.run(shell, arguments: [
                    "-c", "echo $$ > \"$REPORT.tmp\"; mv \"$REPORT.tmp\" \"$REPORT\"; exec sleep 600"
                ], environment: ["REPORT": report.path], timeout: 600)
            }
        }
        while !FileManager.default.fileExists(atPath: report.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let text = try String(contentsOf: report, encoding: .utf8)
        let child = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        trial.cancel()
        await #expect(throws: CancellationError.self) { try await trial.value }
        #expect(kill(child, 0) == -1 && errno == ESRCH)
        try scratch.expectCleanAndIntact()
    }

    @Test func childLaunchedAfterCancellationIsKilled() async throws {
        let scratch = try Scratch()
        let trial = Task {
            try await scratch.runner().run { workspace in
                withUnsafeCurrentTask { $0?.cancel() }
                try await workspace.run(shell, arguments: ["-c", "exec sleep 600"], timeout: 600)
            }
        }
        await #expect(throws: CancellationError.self) { try await trial.value }
        try scratch.expectCleanAndIntact()
    }

    @Test(arguments: [.nan, .infinity, -1] as [TimeInterval])
    func invalidTimeoutIsRejectedBeforeLaunch(timeout: TimeInterval) async throws {
        let scratch = try Scratch()
        let error = await #expect(throws: TrialError.self) {
            try await scratch.runner().run { workspace in
                defer { #expect((try? contents(of: workspace.directory)) == scratch.original, "the child ran") }
                try await workspace.run(shell, arguments: ["-c", "printf ran > Notes.store"], timeout: timeout)
            }
        }
        guard case .invalidTimeout = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    /// A long timeout must not keep a finished child alive until it would have fired.
    @Test func finishedChildIsReleasedBeforeItsTimeout() async throws {
        weak var released: ChildProcess?
        do {
            let child = ChildProcess()
            released = child
            try await child.run(shell, arguments: ["-c", ":"], environment: [:],
                                in: FileManager.default.temporaryDirectory, timeout: 600)
        }
        for _ in 0..<500 where released != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(released == nil)
    }

    @Test func missingExecutableCleansUp() async throws {
        let scratch = try Scratch()
        let error = await #expect(throws: TrialError.self) {
            try await scratch.runner().run { workspace in
                try await workspace.run(URL(fileURLWithPath: "/nonexistent/migrator"), timeout: 20)
            }
        }
        guard case .childNotLaunched = error else {
            Issue.record("unexpected error: \(String(describing: error))")
            return
        }
        try scratch.expectCleanAndIntact()
    }

    /// A migration can leave a read-only directory, and a link back to the original must not be followed.
    @Test func awkwardLeftoversAreRemovedWithoutFollowingLinks() async throws {
        let scratch = try Scratch()
        let payload = scratch.fixture.appendingPathComponent(".Notes_SUPPORT/_EXTERNAL_DATA/payload")
        #expect(chmod(payload.path, 0o400) == 0)
        try await scratch.runner().run { workspace in
            let locked = workspace.directory.appendingPathComponent("locked")
            try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
            for (name, target) in [("fixture", scratch.fixture), ("payload", payload)] {
                try FileManager.default.createSymbolicLink(at: locked.appendingPathComponent(name),
                                                           withDestinationURL: target)
            }
            #expect(chmod(locked.path, 0o500) == 0)
        }
        try scratch.expectCleanAndIntact()
        #expect(try FileManager.default.attributesOfItem(atPath: payload.path)[.posixPermissions] as? Int == 0o400)
    }
}
