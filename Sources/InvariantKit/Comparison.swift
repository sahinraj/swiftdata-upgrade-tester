extension Snapshot {
    /// Compares two snapshots by stable identifier. An empty result means every record, field and
    /// relationship matched.
    ///
    /// The order depends only on identifiers and names, never on fetch order. Field values are left out
    /// unless `revealingValues` is true, which is meant for local debugging of synthetic data.
    public static func compare(expected: Snapshot, observed: Snapshot,
                               revealingValues: Bool = false) -> [Difference] {
        let expectedRecords = Dictionary(grouping: expected.records, by: \.id)
        let observedRecords = Dictionary(grouping: observed.records, by: \.id)
        return Set(expectedRecords.keys).union(observedRecords.keys).sorted().flatMap { id in
            differences(id, expectedRecords[id] ?? [], observedRecords[id] ?? [], revealingValues)
        }
    }

    private static func differences(_ id: RecordID, _ expected: [LogicalRecord], _ observed: [LogicalRecord],
                                    _ revealingValues: Bool) -> [Difference] {
        if expected.count == 1, observed.count == 1 {
            return fieldDifferences(id, expected[0].fields, observed[0].fields, revealingValues)
                + relationshipDifferences(id, expected[0].relationships, observed[0].relationships)
        }
        var result: [Difference] = []
        if observed.isEmpty { result.append(Difference(id, .missingRecord)) }
        if expected.isEmpty { result.append(Difference(id, .extraRecord)) }
        for (records, side) in [(expected, Difference.Side.expected), (observed, .observed)]
        where records.count > 1 {
            result.append(Difference(id, .duplicateRecord(copies: records.count, in: side)))
        }
        return result
    }

    private static func fieldDifferences(_ id: RecordID, _ expected: [PropertyName: FieldValue],
                                         _ observed: [PropertyName: FieldValue],
                                         _ revealingValues: Bool) -> [Difference] {
        names(expected, observed).compactMap { name in
            let change: Difference.FieldChange
            switch (expected[name], observed[name]) {
            case (let old?, let new?):
                if old == new { return nil }
                change = new.isNull ? .becameNull : old.isNull ? .becameNonNull : .changed
            case (_?, nil): change = .missing
            case (nil, _): change = .unexpected
            }
            let values = Difference.Values(expected: expected[name], observed: observed[name])
            return Difference(id, .field(name, change), values: revealingValues ? values : nil)
        }
    }

    private static func relationshipDifferences(_ id: RecordID, _ expected: [PropertyName: Relationship],
                                                _ observed: [PropertyName: Relationship]) -> [Difference] {
        names(expected, observed).compactMap { name in
            let change: Difference.RelationshipChange?
            switch (expected[name], observed[name]) {
            case (let old?, let new?): change = relationshipChange(old, new)
            case (_?, nil): change = .missing
            case (nil, _): change = .unexpected
            }
            return change.map { Difference(id, .relationship(name, $0)) }
        }
    }

    private static func relationshipChange(_ expected: Relationship,
                                           _ observed: Relationship) -> Difference.RelationshipChange? {
        switch (expected, observed) {
        case (.one(let old), .one(let new)):
            return targetChange(old.map { [$0] } ?? [], new.map { [$0] } ?? [])
        case (.unordered(let old), .unordered(let new)):
            return targetChange(old, new)
        case (.ordered(let old), .ordered(let new)):
            return targetChange(old, new) ?? (old == new ? nil : .reordered)
        default:
            return .differentShape
        }
    }

    /// Compares targets as multisets, so a repeated member cannot stand in for a lost one.
    private static func targetChange(_ expected: [RecordID],
                                     _ observed: [RecordID]) -> Difference.RelationshipChange? {
        var surplus: [RecordID: Int] = [:]
        for target in observed { surplus[target, default: 0] += 1 }
        for target in expected { surplus[target, default: 0] -= 1 }
        let targets = surplus.sorted { $0.key < $1.key }
        let missing = targets.flatMap { Array(repeating: $0.key, count: max(0, -$0.value)) }
        let unexpected = targets.flatMap { Array(repeating: $0.key, count: max(0, $0.value)) }
        return missing.isEmpty && unexpected.isEmpty ? nil : .targets(missing: missing, unexpected: unexpected)
    }

    private static func names<Value>(_ expected: [PropertyName: Value],
                                     _ observed: [PropertyName: Value]) -> [PropertyName] {
        Set(expected.keys).union(observed.keys).sorted()
    }
}
