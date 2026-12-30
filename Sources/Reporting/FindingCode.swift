/// The kinds of difference a report can hold. The raw values are part of the report format.
///
/// These are the values of `Difference.code` in InvariantKit. They are listed here as well, so that a new
/// kind there cannot slip into format 1.
public enum FindingCode: String, Codable, CaseIterable, Sendable {
    case recordMissing = "record.missing"
    case recordExtra = "record.extra"
    case recordDuplicate = "record.duplicate"
    case recordDuplicateExpected = "record.duplicate-expected"

    case fieldMissing = "field.missing"
    case fieldUnexpected = "field.unexpected"
    case fieldBecameNull = "field.became-null"
    case fieldBecameNonNull = "field.became-non-null"
    case fieldChanged = "field.changed"

    case relationshipMissing = "relationship.missing"
    case relationshipUnexpected = "relationship.unexpected"
    case relationshipDifferentShape = "relationship.different-shape"
    case relationshipLostTarget = "relationship.lost-target"
    case relationshipExtraTarget = "relationship.extra-target"
    case relationshipWrongTarget = "relationship.wrong-target"
    case relationshipReordered = "relationship.reordered"

    /// Whether the difference is in a field or relationship, which the finding then has to name.
    public var isInProperty: Bool {
        switch self {
        case .recordMissing, .recordExtra, .recordDuplicate, .recordDuplicateExpected: false
        case .fieldMissing, .fieldUnexpected, .fieldBecameNull, .fieldBecameNonNull, .fieldChanged,
             .relationshipMissing, .relationshipUnexpected, .relationshipDifferentShape, .relationshipLostTarget,
             .relationshipExtraTarget, .relationshipWrongTarget, .relationshipReordered: true
        }
    }

    /// A record that is repeated in the expected data is a mistake in the test, not in the app.
    public var outcome: Outcome { self == .recordDuplicateExpected ? .invalidInput : .dataRegression }
}
