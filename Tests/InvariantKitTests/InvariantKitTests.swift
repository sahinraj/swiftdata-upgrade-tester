import Foundation
import Testing
import InvariantKit

private func folder(_ code: Int) -> LogicalRecord {
    LogicalRecord(RecordID("Folder", code))
}

private func note(_ code: Int, title: FieldValue = .text("Café"), in folder: Int?) -> LogicalRecord {
    LogicalRecord(RecordID("Note", code), fields: ["title": title],
                  relationships: ["folder": .one(folder.map { RecordID("Folder", $0) })])
}

/// Two folders holding one note each.
private let original = Snapshot([folder(7), folder(8), note(42, in: 7), note(43, in: 8)])

private func lines(_ expected: Snapshot, _ observed: Snapshot, revealingValues: Bool = false) -> [String] {
    Snapshot.compare(expected: expected, observed: observed, revealingValues: revealingValues)
        .map(\.description)
}

@Suite struct WrongRelationshipTests {
    @Test func noteInTheWrongFolderIsNamedWhenEveryRecordSurvived() {
        let observed = Snapshot([folder(7), folder(8), note(42, in: 8), note(43, in: 8)])
        #expect(observed.records.count == original.records.count)
        #expect(Set(observed.records.map(\.id)) == Set(original.records.map(\.id)))

        let differences = Snapshot.compare(expected: original, observed: observed)
        #expect(differences.map(\.record) == [RecordID("Note", 42)])
        #expect(differences.map(\.kind) == [.relationship("folder", .targets(
            missing: [RecordID("Folder", 7)], unexpected: [RecordID("Folder", 8)]))])
        #expect(differences.map(\.description) == [
            "relationship.wrong-target: Note 42.folder, missing Folder 7, unexpected Folder 8"
        ])
    }
}

@Suite struct RecordTests {
    @Test func identicalSnapshotsHaveNoDifferences() {
        #expect(lines(original, original) == [])
        #expect(lines(Snapshot([]), Snapshot([])) == [])
    }

    @Test func missingRecordIsReported() {
        #expect(lines(original, Snapshot(original.records.dropLast())) == ["record.missing: Note 43"])
    }

    @Test func extraRecordIsReported() {
        #expect(lines(original, Snapshot(original.records + [folder(9)])) == ["record.extra: Folder 9"])
    }

    @Test func replacedRecordIsReportedWhenTheCountIsUnchanged() {
        let observed = Snapshot(original.records.dropLast() + [note(44, in: 8)])
        #expect(lines(original, observed) == ["record.missing: Note 43", "record.extra: Note 44"])
    }

    @Test func duplicateHidingALostRecordIsReported() {
        let observed = Snapshot(original.records.dropLast() + [note(42, in: 7)])
        #expect(lines(original, observed) == ["record.duplicate: Note 42, 2 copies", "record.missing: Note 43"])
    }

    @Test func duplicateInTheExpectedDataNeverPasses() {
        let faulty = Snapshot(original.records + [note(42, in: 7)])
        #expect(lines(faulty, original) == ["record.duplicate-expected: Note 42, 2 copies"])
        #expect(lines(faulty, faulty) == [
            "record.duplicate-expected: Note 42, 2 copies", "record.duplicate: Note 42, 2 copies"
        ])
    }

    @Test func sameKeyInAnotherEntityIsAnotherRecord() {
        #expect(lines(Snapshot([folder(7)]), Snapshot([note(7, in: nil)]))
            == ["record.missing: Folder 7", "record.extra: Note 7"])
    }

    @Test func keysThatDifferOnlyInUnicodeNormalizationAreDifferentRecords() {
        let composed = LogicalRecord(RecordID("Tag", "caf\u{E9}"))
        let decomposed = LogicalRecord(RecordID("Tag", "cafe\u{301}"))
        #expect(lines(Snapshot([composed, decomposed]), Snapshot([composed, decomposed])) == [])
        #expect(lines(Snapshot([composed]), Snapshot([decomposed]))
            == [#"record.extra: Tag cafe\u{0301}"#, #"record.missing: Tag caf\u{00E9}"#])
    }
}

@Suite struct FieldTests {
    private static let id = RecordID("Note", 42)

    private func change(_ expected: FieldValue?, _ observed: FieldValue?) -> [String] {
        func snapshot(_ value: FieldValue?) -> Snapshot {
            Snapshot([LogicalRecord(Self.id, fields: value.map { ["title": $0] } ?? [:])])
        }
        return Snapshot.compare(expected: snapshot(expected), observed: snapshot(observed)).map(\.code)
    }

    @Test func absentNullAndEmptyAreDistinct() {
        #expect(change(.text("a"), .text("b")) == ["field.changed"])
        #expect(change(.text("a"), .null) == ["field.became-null"])
        #expect(change(.null, .text("")) == ["field.became-non-null"])
        #expect(change(.null, nil) == ["field.missing"])
        #expect(change(nil, .null) == ["field.unexpected"])
        #expect(change(.null, .null) == [])
        #expect(change(nil, nil) == [])
    }

    @Test(arguments: [
        (.boolean(true), .integer(1)),
        (.integer(1), .text("1")),
        (.integer(1), .real(1)),
        (.real(0), .real(-0.0)),
        (.decimal(Decimal(string: "19.99")!), .decimal(19)),
        (.text("caf\u{E9}"), .text("cafe\u{301}")),
        (.date(Date(timeIntervalSince1970: 1_000)), .date(Date(timeIntervalSince1970: 1))),
        (.date(Date(timeIntervalSinceReferenceDate: 0)), .date(Date(timeIntervalSinceReferenceDate: -0.0))),
        (.date(Date(timeIntervalSinceReferenceDate: .nan)), .date(Date(timeIntervalSinceReferenceDate: 0))),
        (.real(.nan), .real(0)),
        (.decimal(.nan), .decimal(0)),
        (.uuid(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!),
         .uuid(UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)),
        (.data(Data([1])), .data(Data([1, 0])))
    ] as [(FieldValue, FieldValue)])
    func valuesMatchOnlyThemselves(_ first: FieldValue, _ second: FieldValue) {
        #expect(change(first, first) == [])
        #expect(change(second, second) == [])
        #expect(change(first, second) == ["field.changed"])
    }

    /// Enough fields that dictionary order would almost never match by chance.
    @Test func everyChangedFieldIsReportedInNameOrder() {
        let names = ["author", "body", "color", "created", "flags", "pinned", "rank", "title"]
        func snapshot(_ value: Int64) -> Snapshot {
            Snapshot([LogicalRecord(Self.id, fields: Dictionary(
                uniqueKeysWithValues: names.map { (PropertyName($0), .integer(value)) }))])
        }
        #expect(lines(snapshot(1), snapshot(2)) == names.map { "field.changed: Note 42.\($0)" })
    }
}

@Suite struct RelationshipTests {
    private let one = RecordID("Note", 1), two = RecordID("Note", 2), three = RecordID("Note", 3)

    private func change(_ expected: Relationship?, _ observed: Relationship?) -> [String] {
        func snapshot(_ value: Relationship?) -> Snapshot {
            Snapshot([LogicalRecord(RecordID("Folder", 7), relationships: value.map { ["notes": $0] } ?? [:])])
        }
        return lines(snapshot(expected), snapshot(observed))
    }

    @Test func lostLinkIsNotTheSameAsAMissingRelationship() {
        #expect(change(.one(one), .one(nil)) == ["relationship.lost-target: Folder 7.notes, missing Note 1"])
        #expect(change(.one(one), nil) == ["relationship.missing: Folder 7.notes"])
        #expect(change(.one(nil), nil) == ["relationship.missing: Folder 7.notes"])
        #expect(change(nil, .one(nil)) == ["relationship.unexpected: Folder 7.notes"])
        #expect(change(.one(nil), .one(one)) == ["relationship.extra-target: Folder 7.notes, unexpected Note 1"])
        #expect(change(.one(nil), .one(nil)) == [])
    }

    @Test func swappedLinksAreBothReported() {
        let observed = Snapshot([folder(7), folder(8), note(42, in: 8), note(43, in: 7)])
        #expect(lines(original, observed) == [
            "relationship.wrong-target: Note 42.folder, missing Folder 7, unexpected Folder 8",
            "relationship.wrong-target: Note 43.folder, missing Folder 8, unexpected Folder 7"
        ])
    }

    @Test func unorderedMembersMatchInAnyOrder() {
        #expect(change(.unordered([one, two, three]), .unordered([three, one, two])) == [])
    }

    @Test func unorderedMembersStillReportLossAndRepetition() {
        #expect(change(.unordered([one, two]), .unordered([two]))
            == ["relationship.lost-target: Folder 7.notes, missing Note 1"])
        #expect(change(.unordered([one, two]), .unordered([two, one, one]))
            == ["relationship.extra-target: Folder 7.notes, unexpected Note 1"])
        #expect(change(.unordered([one, one]), .unordered([one, two]))
            == ["relationship.wrong-target: Folder 7.notes, missing Note 1, unexpected Note 2"])
    }

    @Test func orderedMembersMustKeepTheirOrder() {
        #expect(change(.ordered([one, two]), .ordered([one, two])) == [])
        #expect(change(.ordered([one, two]), .ordered([two, one])) == ["relationship.reordered: Folder 7.notes"])
        #expect(change(.ordered([one, two]), .ordered([two]))
            == ["relationship.lost-target: Folder 7.notes, missing Note 1"])
    }

    @Test func shapesDoNotMatchEachOther() {
        #expect(change(.one(one), .unordered([one])) == ["relationship.different-shape: Folder 7.notes"])
        #expect(change(.ordered([one]), .unordered([one])) == ["relationship.different-shape: Folder 7.notes"])
    }
}

@Suite struct RenameTests {
    /// What a correct migration from `title` to `heading` leaves behind.
    private let migrated = Snapshot(original.records.map { record in
        guard let title = record.fields["title"] else { return record }
        return LogicalRecord(record.id, fields: ["heading": title], relationships: record.relationships)
    })

    @Test func intentionalRenamePassesOnlyWithItsRule() throws {
        #expect(try lines(original.renaming("title", to: "heading", in: "Note"), migrated) == [])
        #expect(lines(original, migrated) == [
            "field.unexpected: Note 42.heading", "field.missing: Note 42.title",
            "field.unexpected: Note 43.heading", "field.missing: Note 43.title"
        ])
    }

    @Test func ruleDoesNotHideOtherDamage() throws {
        let expected = try original.renaming("title", to: "heading", in: "Note")
        var observed = migrated
        observed.records[2].fields["heading"] = .text("")
        observed.records[3].relationships["folder"] = .one(nil)
        #expect(lines(expected, observed) == [
            "field.changed: Note 42.heading",
            "relationship.lost-target: Note 43.folder, missing Folder 8"
        ])
    }

    @Test func ruleAppliesOnlyToItsEntity() throws {
        #expect(try lines(original.renaming("title", to: "heading", in: "Folder"), original) == [])
    }

    @Test func relationshipCanBeRenamed() throws {
        let expected = try original.renaming("folder", to: "parent", in: "Note")
        #expect(lines(expected, original).filter { $0.contains("Note 42") } == [
            "relationship.unexpected: Note 42.folder", "relationship.missing: Note 42.parent"
        ])
    }

    @Test func renameOntoAnExistingPropertyIsRefused() {
        #expect(throws: RenameError.nameInUse(RecordID("Note", 42), "folder")) {
            try original.renaming("title", to: "folder", in: "Note")
        }
    }
}

/// Property names follow the same rule as identifiers and text: only identical UTF-8 is the same name.
@Suite struct NameNormalizationTests {
    private static let id = RecordID("Note", 42)
    private let composed = Snapshot([LogicalRecord(id, fields: ["caf\u{E9}": .text("x")])])
    private let decomposed = Snapshot([LogicalRecord(id, fields: ["cafe\u{301}": .text("x")])])

    @Test func fieldNamesAreDifferentNames() {
        #expect(lines(composed, decomposed) == [
            #"field.unexpected: Note 42.cafe\u{0301}"#, #"field.missing: Note 42.caf\u{00E9}"#
        ])
        #expect(lines(composed, composed) == [])
    }

    @Test func relationshipNamesAreDifferentNames() {
        let target = Relationship.one(RecordID("Folder", 7))
        let expected = Snapshot([LogicalRecord(Self.id, relationships: ["caf\u{E9}": target])])
        let observed = Snapshot([LogicalRecord(Self.id, relationships: ["cafe\u{301}": target])])
        #expect(lines(expected, observed) == [
            #"relationship.unexpected: Note 42.cafe\u{0301}"#, #"relationship.missing: Note 42.caf\u{00E9}"#
        ])
        #expect(lines(expected, expected) == [])
    }

    @Test func renameLeavesTheOtherNameAlone() throws {
        #expect(try lines(decomposed.renaming("caf\u{E9}", to: "heading", in: "Note"), decomposed) == [])
        #expect(try lines(decomposed.renaming("cafe\u{301}", to: "caf\u{E9}", in: "Note"), composed) == [])
    }

    @Test func renameNextToTheOtherNameKeepsBoth() throws {
        let original = Snapshot([LogicalRecord(Self.id, fields: ["cafe\u{301}": .text("x"), "title": .text("y")])])
        #expect(try lines(original.renaming("title", to: "caf\u{E9}", in: "Note"), original) == [
            #"field.missing: Note 42.caf\u{00E9}"#, "field.unexpected: Note 42.title"
        ])
    }

    @Test func differencesInDifferentNamesAreNotEqual() {
        #expect(Difference.Kind.field("caf\u{E9}", .missing) != .field("cafe\u{301}", .missing))
        #expect(RenameError.nameInUse(Self.id, "caf\u{E9}") != .nameInUse(Self.id, "cafe\u{301}"))
    }
}

@Suite struct DiagnosticTests {
    private static let secret = "synthetic-secret"

    private let expected = Snapshot([
        folder(7), folder(8), note(1, title: .text(secret), in: 7), note(2, title: .text(secret), in: 7),
        note(3, in: 8), note(10, title: .null, in: 7),
        LogicalRecord(RecordID("Tag", "a"), relationships: [
            "notes": .unordered([RecordID("Note", 1), RecordID("Note", 2), RecordID("Note", 3)])
        ])
    ])
    private let observed = Snapshot([
        folder(8), folder(9), note(1, in: 8), note(2, title: .null, in: nil),
        note(3, in: 8), note(3, in: 8), note(10, title: .text(secret), in: 7),
        LogicalRecord(RecordID("Tag", "a"), relationships: ["notes": .unordered([RecordID("Note", 10)])])
    ])

    @Test func outputIsTheSameForEveryFetchOrder() {
        let report = [
            "record.missing: Folder 7",
            "record.extra: Folder 9",
            "field.changed: Note 1.title",
            "relationship.wrong-target: Note 1.folder, missing Folder 7, unexpected Folder 8",
            "field.became-non-null: Note 10.title",
            "field.became-null: Note 2.title",
            "relationship.lost-target: Note 2.folder, missing Folder 7",
            "record.duplicate: Note 3, 2 copies",
            "relationship.wrong-target: Tag a.notes, missing Note 1 and Note 2 and Note 3, unexpected Note 10"
        ]
        func shuffled(_ snapshot: Snapshot) -> Snapshot {
            Snapshot(snapshot.records.shuffled().map { record in
                var record = record
                if case .unordered(let targets) = record.relationships["notes"] {
                    record.relationships["notes"] = .unordered(targets.shuffled())
                }
                return record
            })
        }
        for _ in 0..<100 {
            #expect(lines(shuffled(expected), shuffled(observed)) == report)
        }
    }

    @Test func valuesStayOutOfEveryDefaultRendering() {
        let differences = Snapshot.compare(expected: expected, observed: observed)
        #expect(!differences.isEmpty)
        #expect(differences.allSatisfy { $0.values == nil })

        var dumped = ""
        dump(differences, to: &dumped)
        // Test failures and logs may print the snapshots themselves, so those are redacted as well.
        dump(expected, to: &dumped)
        dump(observed, to: &dumped)
        let renderings = [dumped, "\(differences)", String(reflecting: differences),
                          "\(expected)", String(reflecting: observed)]
        #expect(renderings.allSatisfy { !$0.contains(Self.secret) && !$0.contains("Caf") })
        #expect(dumped.contains("text (redacted)"))
    }

    @Test func valuesAppearOnlyOnRequest() {
        #expect(lines(Snapshot([note(1, title: .text("Café"), in: nil)]),
                      Snapshot([note(1, title: .null, in: nil)]), revealingValues: true)
            == [#"field.became-null: Note 1.title, expected text "Caf\u{00E9}", observed null"#])
    }

    @Test func namesFromAStoreCannotForgeALine() {
        let observed = Snapshot([LogicalRecord(RecordID("Note", "1\nrecord.missing: Note 2"))])
        #expect(lines(Snapshot([]), observed) == [#"record.extra: Note 1\nrecord.missing: Note 2"#])
    }
}
