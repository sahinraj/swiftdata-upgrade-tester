import SwiftData

enum V1: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Folder.self, Note.self] }

    @Model final class Folder {
        var code: Int
        init(code: Int) { self.code = code }
    }

    @Model final class Note {
        var code: Int
        var title: String
        var folder: Folder?

        init(code: Int, title: String, folder: Folder?) {
            self.code = code
            self.title = title
            self.folder = folder
        }
    }
}

enum V2: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(2, 0, 0) }
    static var models: [any PersistentModel.Type] { [Folder.self, Note.self] }

    @Model final class Folder {
        var code: Int
        init(code: Int) { self.code = code }
    }

    @Model final class Note {
        var code: Int
        @Attribute(originalName: "title") var heading: String
        var folder: Folder?

        init(code: Int, heading: String, folder: Folder?) {
            self.code = code
            self.heading = heading
            self.folder = folder
        }
    }
}

enum Upgrade: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [V1.self, V2.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: V1.self, toVersion: V2.self)]
    }
}
