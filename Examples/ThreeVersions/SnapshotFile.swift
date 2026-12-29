import Foundation
import InvariantKit

/// A snapshot on disk, so the process that reads a store and the one that judges it can be separate.
///
/// It covers only what this example stores. The same snapshot always gives the same bytes.
struct SnapshotFile: Codable {
    struct ID: Codable {
        let entity: String
        let key: String
    }

    enum Value: Codable {
        case null
        case integer(Int64)
        case text(String)
    }

    enum Link: Codable {
        case one(ID?)
        case unordered([ID])
    }

    struct Record: Codable {
        let id: ID
        let fields: [String: Value]
        let relationships: [String: Link]
    }

    struct Unsupported: Error {}

    let records: [Record]

    init(_ snapshot: Snapshot) throws {
        records = try snapshot.records.sorted { $0.id < $1.id }.map { record in
            Record(
                id: ID(record.id),
                fields: try Dictionary(uniqueKeysWithValues: record.fields.map { name, value in
                    switch value {
                    case .null: (name.text, .null)
                    case .integer(let value): (name.text, .integer(value))
                    case .text(let value): (name.text, .text(value))
                    default: throw Unsupported()
                    }
                }),
                relationships: try Dictionary(uniqueKeysWithValues: record.relationships.map { name, link in
                    switch link {
                    case .one(let target): (name.text, .one(target.map(ID.init)))
                    case .unordered(let targets): (name.text, .unordered(targets.sorted().map(ID.init)))
                    case .ordered: throw Unsupported()
                    }
                }))
        }
    }

    init(contentsOf file: URL) throws {
        self = try JSONDecoder().decode(SnapshotFile.self, from: Data(contentsOf: file))
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    var snapshot: Snapshot {
        Snapshot(records.map { record in
            var result = LogicalRecord(record.id.recordID)
            for (name, value) in record.fields {
                result.fields[PropertyName(name)] = switch value {
                case .null: .null
                case .integer(let value): .integer(value)
                case .text(let value): .text(value)
                }
            }
            for (name, link) in record.relationships {
                result.relationships[PropertyName(name)] = switch link {
                case .one(let target): .one(target?.recordID)
                case .unordered(let targets): .unordered(targets.map(\.recordID))
                }
            }
            return result
        })
    }
}

extension SnapshotFile.ID {
    init(_ id: RecordID) { self.init(entity: id.entity, key: id.key) }
    var recordID: RecordID { RecordID(entity, key) }
}
