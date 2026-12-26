import Foundation
import SwiftData

func fail(_ reason: String) -> Never {
    print("FAIL: \(reason)")
    exit(1)
}

guard CommandLine.arguments.count == 2 else { fail("expected one operation") }
let operation = CommandLine.arguments[1]
let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
guard let sandbox = ProcessInfo.processInfo.environment["UPGRADE_TEST_ROOT"],
      directory.deletingLastPathComponent().resolvingSymlinksInPath().path ==
        URL(fileURLWithPath: sandbox).resolvingSymlinksInPath().path,
      ["baseline", "damaged", "direct"].contains(directory.lastPathComponent) else {
    fail("run through scripts/verify in an isolated temporary directory")
}
let file = directory.appendingPathComponent("Notes.store")
let config = ModelConfiguration(url: file, cloudKitDatabase: .none)

switch operation {
case "seed":
    guard !FileManager.default.fileExists(atPath: file.path) else { fail("existing store") }
    let container = try ModelContainer(for: Schema(versionedSchema: V1.self), configurations: [config])
    let context = ModelContext(container)
    let folder = V1.Folder(code: 7)
    context.insert(folder)
    context.insert(V1.Note(code: 42, title: "Café", folder: folder))
    try context.save()
case "check", "damage":
    guard FileManager.default.fileExists(atPath: file.path) else { fail("missing store") }
    let container = try ModelContainer(for: Schema(versionedSchema: V2.self),
                                       migrationPlan: Upgrade.self, configurations: [config])
    let context = ModelContext(container)
    let notes = try context.fetch(FetchDescriptor<V2.Note>())
    let folders = try context.fetch(FetchDescriptor<V2.Folder>())
    guard notes.count == 1, let note = notes.first, note.code == 42,
          note.heading == "Café", folders.map(\.code) == [7] else { fail("record mismatch") }
    if operation == "damage" {
        note.folder = nil
        try context.save()
    } else {
        guard note.folder?.code == 7 else { fail("note 42 lost its folder") }
        print("PASS: note 42 retains heading and folder 7")
    }
default:
    fail("unknown operation")
}
