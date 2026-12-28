import Foundation
import InvariantKit
import SwiftData

/// What the operations need from a folder in any schema version.
protocol StoredFolder: PersistentModel {
    var code: Int { get }
    var name: String { get }
    var noteCodes: [Int] { get }
    init(code: Int, name: String)
}

/// What the operations need from a note in any schema version.
protocol StoredNote: PersistentModel {
    associatedtype Owner: StoredFolder
    /// The name this version gives to the note's text.
    static var textName: PropertyName { get }
    var code: Int { get }
    var text: String { get set }
    var body: String? { get }
    var folder: Owner? { get }
    /// Fields that only some versions have.
    var addedFields: [PropertyName: FieldValue] { get }
    init(code: Int, text: String, body: String?, folder: Owner?)
    /// Undoes what the migration filled in, as a user might.
    func clearBackfill()
}

extension StoredNote {
    var addedFields: [PropertyName: FieldValue] { [:] }
    func clearBackfill() {}
}

extension V1.Folder: StoredFolder { var noteCodes: [Int] { notes.map(\.code) } }
extension V2.Folder: StoredFolder { var noteCodes: [Int] { notes.map(\.code) } }
extension V3.Folder: StoredFolder { var noteCodes: [Int] { notes.map(\.code) } }
extension BrokenV2.Folder: StoredFolder { var noteCodes: [Int] { notes.map(\.code) } }

extension V1.Note: StoredNote {
    static var textName: PropertyName { "title" }
    var text: String { get { title } set { title = newValue } }
    convenience init(code: Int, text: String, body: String?, folder: V1.Folder?) {
        self.init(code: code, title: text, body: body, folder: folder)
    }
}

extension V2.Note: StoredNote {
    static var textName: PropertyName { "heading" }
    var text: String { get { heading } set { heading = newValue } }
    convenience init(code: Int, text: String, body: String?, folder: V2.Folder?) {
        self.init(code: code, heading: text, body: body, folder: folder)
    }
}

extension V3.Note: StoredNote {
    static var textName: PropertyName { "heading" }
    var text: String { get { heading } set { heading = newValue } }
    var addedFields: [PropertyName: FieldValue] {
        ["priority": priority.map { .integer(Int64($0)) } ?? .null]
    }
    convenience init(code: Int, text: String, body: String?, folder: V3.Folder?) {
        self.init(code: code, heading: text, body: body, folder: folder)
    }
    func clearBackfill() { priority = nil }
}

extension BrokenV2.Note: StoredNote {
    static var textName: PropertyName { "heading" }
    var text: String { get { heading } set { heading = newValue } }
    convenience init(code: Int, text: String, body: String?, folder: BrokenV2.Folder?) {
        self.init(code: code, heading: text, body: body, folder: folder)
    }
}

/// One build of the app: its schema, its migration plan and the few things a user can do in it.
struct Release<Note: StoredNote> {
    let schema: any VersionedSchema.Type
    let plan: (any SchemaMigrationPlan.Type)?

    /// Opens the store, migrating it if an older build wrote it.
    func open(_ store: URL) throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(versionedSchema: schema), migrationPlan: plan,
            configurations: [ModelConfiguration(url: store, cloudKitDatabase: .none)]))
    }

    /// Titles repeat, one is empty, and two differ only in Unicode normalization. One note has no folder
    /// and one folder has no notes.
    func seed(_ context: ModelContext) throws {
        let work = Note.Owner(code: 7, name: "Work")
        let home = Note.Owner(code: 8, name: "Home")
        for folder in [work, home, Note.Owner(code: 9, name: "Empty")] { context.insert(folder) }
        for note in [
            Note(code: 42, text: "Caf\u{E9}", body: "First", folder: work),
            Note(code: 43, text: "Caf\u{E9}", body: nil, folder: home),
            Note(code: 44, text: "", body: "", folder: nil),
            Note(code: 45, text: "Cafe\u{301}", body: nil, folder: work)
        ] { context.insert(note) }
        try context.save()
    }

    /// Changes one note and adds another.
    func edit(_ context: ModelContext) throws {
        for note in try context.fetch(FetchDescriptor<Note>()) where note.code == 42 {
            note.text = "Edited"
            note.clearBackfill()
        }
        let home = try context.fetch(FetchDescriptor<Note.Owner>()).first { $0.code == 8 }
        context.insert(Note(code: 46, text: "Added", body: nil, folder: home))
        try context.save()
    }

    /// Reads the whole store as plain values, including both ends of the relationship.
    func snapshot(_ context: ModelContext) throws -> Snapshot {
        let folders = try context.fetch(FetchDescriptor<Note.Owner>()).map { folder in
            LogicalRecord(RecordID("Folder", folder.code), fields: ["name": .text(folder.name)],
                          relationships: ["notes": .unordered(folder.noteCodes.map { RecordID("Note", $0) })])
        }
        let notes = try context.fetch(FetchDescriptor<Note>()).map { note in
            var fields = note.addedFields
            fields[Note.textName] = .text(note.text)
            fields["body"] = note.body.map { .text($0) } ?? .null
            return LogicalRecord(RecordID("Note", note.code), fields: fields,
                                 relationships: ["folder": .one(note.folder.map { RecordID("Folder", $0.code) })])
        }
        return Snapshot(folders + notes)
    }

    func run(_ operation: String, on store: URL) throws -> Snapshot {
        let exists = FileManager.default.fileExists(atPath: store.path)
        guard exists == (operation != "seed") else { throw OperationError.wrongStartingPoint }
        let context = try open(store)
        switch operation {
        case "seed": try seed(context)
        case "edit": try edit(context)
        case "open": break
        default: throw OperationError.unknown
        }
        return try snapshot(context)
    }
}

enum OperationError: Error {
    case unknown
    /// Seeding needs an empty directory, and everything else needs a store. Opening a missing store would
    /// create an empty one and hide its loss.
    case wrongStartingPoint
}
