/// One way an observed snapshot departs from the expected one.
///
/// A difference names records, fields and relationships. It holds field values only when the
/// comparison was asked to reveal them.
public struct Difference: Equatable, Sendable {
    public enum Side: Sendable { case expected, observed }

    public enum Kind: Equatable, Sendable {
        case missingRecord
        case extraRecord
        /// The contents of a repeated record are not compared, because no copy is the right one.
        case duplicateRecord(copies: Int, in: Side)
        case field(String, FieldChange)
        case relationship(String, RelationshipChange)
    }

    public enum FieldChange: Sendable {
        /// The field is not in the observed record at all.
        case missing
        /// The field is not in the expected record.
        case unexpected
        case becameNull
        case becameNonNull
        case changed
    }

    public enum RelationshipChange: Equatable, Sendable {
        /// The relationship is not in the observed record at all, which is different from an empty link.
        case missing
        /// The relationship is not in the expected record.
        case unexpected
        /// For example, a to-one link where a collection was expected.
        case differentShape
        /// Links that were lost and links that should not exist. A wrong target appears in both.
        case targets(missing: [RecordID], unexpected: [RecordID])
        /// The right targets in the wrong order.
        case reordered
    }

    public struct Values: Equatable, Sendable {
        public let expected: FieldValue?
        public let observed: FieldValue?
    }

    public let record: RecordID
    public let kind: Kind
    /// Present only for a field difference from a comparison that reveals values.
    public let values: Values?

    init(_ record: RecordID, _ kind: Kind, values: Values? = nil) {
        self.record = record
        self.kind = kind
        self.values = values
    }

    /// A stable identifier for reports. Changing one breaks report consumers.
    public var code: String {
        switch kind {
        case .missingRecord: "record.missing"
        case .extraRecord: "record.extra"
        case .duplicateRecord(_, in: .observed): "record.duplicate"
        case .duplicateRecord(_, in: .expected): "record.duplicate-expected"
        case .field(_, .missing): "field.missing"
        case .field(_, .unexpected): "field.unexpected"
        case .field(_, .becameNull): "field.became-null"
        case .field(_, .becameNonNull): "field.became-non-null"
        case .field(_, .changed): "field.changed"
        case .relationship(_, .missing): "relationship.missing"
        case .relationship(_, .unexpected): "relationship.unexpected"
        case .relationship(_, .differentShape): "relationship.different-shape"
        case .relationship(_, .targets(_, unexpected: [])): "relationship.lost-target"
        case .relationship(_, .targets(missing: [], _)): "relationship.extra-target"
        case .relationship(_, .targets): "relationship.wrong-target"
        case .relationship(_, .reordered): "relationship.reordered"
        }
    }
}

extension Difference: CustomStringConvertible {
    /// One line of printable ASCII.
    public var description: String {
        var parts = ["\(code): \(record)"]
        switch kind {
        case .missingRecord, .extraRecord:
            break
        case .duplicateRecord(let copies, _):
            parts.append("\(copies) copies")
        case .field(let name, _):
            parts[0] += ".\(name.escaped)"
        case .relationship(let name, let change):
            parts[0] += ".\(name.escaped)"
            if case .targets(let missing, let unexpected) = change {
                if !missing.isEmpty { parts.append("missing \(Self.list(missing))") }
                if !unexpected.isEmpty { parts.append("unexpected \(Self.list(unexpected))") }
            }
        }
        if let values {
            parts.append("expected \(values.expected?.revealed ?? "nothing")")
            parts.append("observed \(values.observed?.revealed ?? "nothing")")
        }
        return parts.joined(separator: ", ")
    }

    private static func list(_ records: [RecordID]) -> String {
        records.map(\.description).joined(separator: " and ")
    }
}
