import Foundation

/// A typed field value. A field that was not exported is left out of the record, which is different
/// from `null` and from empty text.
///
/// Printing, interpolating or dumping a value shows only its type. Use `revealed` to read it.
public enum FieldValue: Sendable {
    case null
    case boolean(Bool)
    case integer(Int64)
    case real(Double)
    case decimal(Decimal)
    case text(String)
    case date(Date)
    case uuid(UUID)
    case data(Data)

    var isNull: Bool {
        if case .null = self { true } else { false }
    }

    private var typeName: String {
        switch self {
        case .null: "null"
        case .boolean: "boolean"
        case .integer: "integer"
        case .real: "real"
        case .decimal: "decimal"
        case .text: "text"
        case .date: "date"
        case .uuid: "uuid"
        case .data: "data"
        }
    }

    /// The type and actual value. Never write this to a shared log.
    public var revealed: String {
        switch self {
        case .null: "null"
        case .boolean(let value): "boolean \(value)"
        case .integer(let value): "integer \(value)"
        case .real(let value): "real \(value)"
        case .decimal(let value): "decimal \(value)"
        case .text(let value): "text \"\(value.escaped)\""
        case .date(let value): "date \(value.timeIntervalSince1970)"
        case .uuid(let value): "uuid \(value.uuidString)"
        case .data(let value): "data \(value.map { String(format: "%02x", $0) }.joined())"
        }
    }
}

extension FieldValue: Equatable {
    /// Exact equality. Types never match each other, text compares by UTF-8 so a normalization change
    /// is a change, and real numbers and dates compare by bit pattern.
    public static func == (left: FieldValue, right: FieldValue) -> Bool {
        switch (left, right) {
        case (.null, .null): true
        case (.boolean(let left), .boolean(let right)): left == right
        case (.integer(let left), .integer(let right)): left == right
        case (.real(let left), .real(let right)): left.bitPattern == right.bitPattern
        case (.decimal(let left), .decimal(let right)): left == right
        case (.text(let left), .text(let right)): left.isIdentical(to: right)
        case (.date(let left), .date(let right)):
            left.timeIntervalSinceReferenceDate.bitPattern == right.timeIntervalSinceReferenceDate.bitPattern
        case (.uuid(let left), .uuid(let right)): left == right
        case (.data(let left), .data(let right)): left == right
        default: false
        }
    }
}

extension FieldValue: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { isNull ? "null" : "\(typeName) (redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }
}
