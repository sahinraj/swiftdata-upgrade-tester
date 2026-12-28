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
        entity.hashExactly(into: &hasher)
        key.hashExactly(into: &hasher)
    }
}

/// The name of a field or relationship. Like identifiers, two names are equal only when their UTF-8
/// is identical, so `caf\u{E9}` and `cafe\u{301}` can both appear in one record.
public struct PropertyName: Hashable, Comparable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let text: String

    public init(_ text: String) {
        self.text = text
    }

    public init(stringLiteral text: String) {
        self.init(text)
    }

    public var description: String { text.escaped }

    public static func == (left: PropertyName, right: PropertyName) -> Bool {
        left.text.isIdentical(to: right.text)
    }

    public static func < (left: PropertyName, right: PropertyName) -> Bool {
        left.text.precedes(right.text)
    }

    public func hash(into hasher: inout Hasher) {
        text.hashExactly(into: &hasher)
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
    public var fields: [PropertyName: FieldValue]
    public var relationships: [PropertyName: Relationship]

    public init(_ id: RecordID, fields: [PropertyName: FieldValue] = [:],
                relationships: [PropertyName: Relationship] = [:]) {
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
    public func renaming(_ oldName: PropertyName, to newName: PropertyName,
                         in entity: String) throws -> Snapshot {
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
    case nameInUse(RecordID, PropertyName)
}

extension String {
    func isIdentical(to other: String) -> Bool { utf8.elementsEqual(other.utf8) }

    func precedes(_ other: String) -> Bool { utf8.lexicographicallyPrecedes(other.utf8) }

    func hashExactly(into hasher: inout Hasher) {
        for byte in utf8 { hasher.combine(byte) }
        hasher.combine(UInt8.max) // Never occurs in UTF-8, so it separates this text from the next.
    }

    /// Printable ASCII, so text from a store cannot add lines to a log.
    var escaped: String { unicodeScalars.map { $0.escaped(asASCII: true) }.joined() }
}
