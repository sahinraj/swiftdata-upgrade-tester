import SwiftData

/// Released, so it must never change. `MatrixTests` checks this file's digest.
enum V2: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(2, 0, 0) }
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
        @Attribute(originalName: "title") var heading: String
        var body: String?
        var folder: Folder?

        init(code: Int, heading: String, body: String?, folder: Folder?) {
            self.code = code
            self.heading = heading
            self.body = body
            self.folder = folder
        }
    }
}
