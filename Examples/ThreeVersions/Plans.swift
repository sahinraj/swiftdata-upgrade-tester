import SwiftData

/// The plan that shipped with V2.
enum PlanToV2: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [V1.self, V2.self] }
    static var stages: [MigrationStage] { [.lightweight(fromVersion: V1.self, toVersion: V2.self)] }
}

/// The current plan. A store from V1 passes through both stages in one launch.
enum PlanToV3: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [V1.self, V2.self, V3.self] }
    static var stages: [MigrationStage] {
        PlanToV2.stages + [.custom(fromVersion: V2.self, toVersion: V3.self, willMigrate: nil) { context in
            for note in try context.fetch(FetchDescriptor<V3.Note>()) { note.priority = 1 }
            try context.save()
        }]
    }
}

enum BrokenPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [V1.self, BrokenV2.self] }
    static var stages: [MigrationStage] { [.lightweight(fromVersion: V1.self, toVersion: BrokenV2.self)] }
}
