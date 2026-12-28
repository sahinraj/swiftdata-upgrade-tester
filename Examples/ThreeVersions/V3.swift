import SwiftData

/// The current schema. It adds a priority to every note.
enum V3: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(3, 0, 0) }
    static var models: [any PersistentModel.Type] { [Folder.self, Note.self] }

    @Model final class Folder {
        var code: Int
        var name: String
        @Relationship(deleteRule: .nullify, inverse: \Note.folder) var notes: [Note] = []

        init(code: Int, name: String) {
            self.code = code
            self.name = name
        }
    }

    @Model final class Note {
        var code: Int
        var heading: String
        var body: String?
        /// Nil for a new note. Notes that existed before this version are given 1.
        var priority: Int?
        var folder: Folder?

        init(code: Int, heading: String, body: String?, folder: Folder?) {
            self.code = code
            self.heading = heading
            self.body = body
            self.folder = folder
        }
    }
}
