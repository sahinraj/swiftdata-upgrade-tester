/// A stable business key, such as note 42. Never use a store-assigned identifier here, because a
/// migration may change it.
///
/// Identifiers name the records in every diagnostic, so they must be synthetic and safe to print.
/// Two identifiers are equal only when their UTF-8 is identical. Swift's own `String` equality would
/// merge keys that differ in Unicode normalization.
public struct RecordID: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let entity: String
    public let key: String

    public init(_ entity: String, _ key: String) {
        self.entity = entity
        self.key = key
    }

    public init(_ entity: String, _ key: some BinaryInteger) {
        self.init(entity, String(key))
    }

    public var description: String { "\(entity.escaped) \(key.escaped)" }

    public static func == (left: RecordID, right: RecordID) -> Bool {
        left.entity.isIdentical(to: right.entity) && left.key.isIdentical(to: right.key)
    }

    public static func < (left: RecordID, right: RecordID) -> Bool {
        left.entity.isIdentical(to: right.entity)
            ? left.key.precedes(right.key)
            : left.entity.precedes(right.entity)
    }

    public func hash(into hasher: inout Hasher) {
        for text in [entity, key] {
            for byte in text.utf8 { hasher.combine(byte) }
            hasher.combine(UInt8.max) // Never occurs in UTF-8, so it separates the two parts.
        }
    }
}

/// The records a relationship points to. Its case is part of the app's contract.
public enum Relationship: Sendable {
    /// `nil` is an explicitly empty link. A relationship that was not exported is left out of the record.
    case one(RecordID?)
    /// Order is ignored. Repeated membership is not.
    case unordered([RecordID])
    case ordered([RecordID])
}

/// One record as plain values, detached from the store it was read from.
public struct LogicalRecord: Sendable {
    public var id: RecordID
    public var fields: [String: FieldValue]
    public var relationships: [String: Relationship]

    public init(_ id: RecordID, fields: [String: FieldValue] = [:],
                relationships: [String: Relationship] = [:]) {
        self.id = id
        self.fields = fields
        self.relationships = relationships
    }
}

/// Everything read from one store, in any order. Records stay in an array so duplicates remain visible.
public struct Snapshot: Sendable {
    public var records: [LogicalRecord]

    public init(_ records: [LogicalRecord]) {
        self.records = records
    }

    /// Returns the snapshot expected after an intentional rename of a field or relationship.
    ///
    /// Only the name changes. Every value and link must still survive, and anything the rule does not
    /// name is compared as usual.
    public func renaming(_ oldName: String, to newName: String, in entity: String) throws -> Snapshot {
        var renamed = self
        for index in records.indices where records[index].id.entity.isIdentical(to: entity) {
            var record = records[index]
            let field = record.fields.removeValue(forKey: oldName)
            let relationship = record.relationships.removeValue(forKey: oldName)
            guard field != nil || relationship != nil else { continue }
            guard record.fields[newName] == nil, record.relationships[newName] == nil else {
                throw RenameError.nameInUse(record.id, newName)
            }
            record.fields[newName] = field
            record.relationships[newName] = relationship
            renamed.records[index] = record
        }
        return renamed
    }
}

public enum RenameError: Error, Equatable, Sendable {
    /// Applying the rename would overwrite another property and hide its loss.
    case nameInUse(RecordID, String)
}

extension String {
    func isIdentical(to other: String) -> Bool { utf8.elementsEqual(other.utf8) }

    func precedes(_ other: String) -> Bool { utf8.lexicographicallyPrecedes(other.utf8) }

    /// Printable ASCII, so text from a store cannot add lines to a log.
    var escaped: String { unicodeScalars.map { $0.escaped(asASCII: true) }.joined() }
}
