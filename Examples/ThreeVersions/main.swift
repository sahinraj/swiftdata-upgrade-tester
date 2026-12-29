import Foundation

/// Runs one operation of one build on the store in the current directory, then exports what it can read.
///
///     ThreeVersions seed|open|edit 1|2|3|broken
///
/// `MATRIX_ROOT` must name the directory that holds the current one, so a stray run cannot touch another
/// store. `MATRIX_EXPORT` is a new file for the snapshot.
func fail(_ reason: String) -> Never {
    print("FAIL: \(reason)")
    exit(1)
}

let environment = ProcessInfo.processInfo.environment
let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
guard CommandLine.arguments.count == 3 else { fail("expected an operation and a version") }
guard let root = environment["MATRIX_ROOT"], let export = environment["MATRIX_EXPORT"],
      directory.deletingLastPathComponent().resolvingSymlinksInPath().path ==
        URL(fileURLWithPath: root).resolvingSymlinksInPath().path else {
    fail("run through MatrixTests in an isolated temporary directory")
}
let operation = CommandLine.arguments[1]
let store = directory.appendingPathComponent("Notes.store")

let snapshot = switch CommandLine.arguments[2] {
case "1": try Release<V1.Note>(schema: V1.self, plan: nil).run(operation, on: store)
case "2": try Release<V2.Note>(schema: V2.self, plan: PlanToV2.self).run(operation, on: store)
case "3": try Release<V3.Note>(schema: V3.self, plan: PlanToV3.self).run(operation, on: store)
case "broken": try Release<BrokenV2.Note>(schema: BrokenV2.self, plan: BrokenPlan.self).run(operation, on: store)
default: fail("unknown version")
}
try SnapshotFile(snapshot).data().write(to: URL(fileURLWithPath: export), options: .withoutOverwriting)
