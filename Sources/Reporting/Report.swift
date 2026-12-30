import FixtureKit
import Foundation
import InvariantKit

/// Why a report was refused.
public enum ReportError: Error, Equatable, Sendable {
    /// Names the field, never its content.
    case invalidField(String)
    case unknownCase(String)
    case unplannedCheck(String)
    case unsupportedFormat(Int)
    /// The report is not in its canonical form, or its outcomes do not follow from its content.
    case malformedReport
    case reportExists
}

/// Format 1 of a run's report. The same results always give the same bytes.
///
/// It holds no paths, record keys or values. `RunRecorder` makes one. docs/report-format.md describes every field.
public struct Report: Codable, Equatable, Sendable {
    public static let currentFormat = 1

    /// The machine the trials ran on.
    public struct Environment: Codable, Equatable, Sendable {
        public let architecture: String
        public let os: String
        public let xcode: String

        public init(architecture: String, os: String, xcode: String) {
            self.architecture = architecture
            self.os = os
            self.xcode = xcode
        }
    }

    public struct Fixture: Codable, Equatable, Sendable {
        public let id: String
        /// The digest of the sealed manifest.
        public let digest: String

        public init(id: String, digest: String) {
            self.id = id
            self.digest = digest
        }
    }

    public struct Case: Codable, Equatable, Sendable {
        public let id: String
        public let fixture: Fixture
        /// The checks that every attempt had to make.
        public let plannedChecks: [String]
        /// In the order they were made. A retry never replaces an earlier attempt.
        public let attempts: [Attempt]
        public let outcome: Outcome
    }

    public struct Attempt: Codable, Equatable, Sendable {
        /// Where the attempt failed, if that is known.
        public let stage: Stage?
        public let failures: [FailureCode]
        /// The checks that were made.
        public let checks: [Check]
        public let outcome: Outcome
    }

    public struct Check: Codable, Equatable, Sendable {
        public let name: String
        public let findings: [Finding]
    }

    /// Differences of one kind in one property. Which records they are in is left out.
    public struct Finding: Codable, Equatable, Sendable {
        public let code: FindingCode
        /// Any name that is not a plain identifier is given as `redacted`, because it could hold data.
        public let entity: String
        /// Present for differences in a field or relationship, and only for those.
        public let property: String?
        public let count: Int
    }

    public let format: Int
    /// The commit of the app that was tested.
    public let candidate: String
    public let environment: Environment
    public let cases: [Case]
    public let outcome: Outcome

    init(candidate: String, environment: Environment, cases: [Case]) throws {
        func require(_ condition: Bool, _ field: String) throws {
            guard condition else { throw ReportError.invalidField(field) }
        }
        try require(FixtureManifest.isHex(candidate, count: 40) || FixtureManifest.isHex(candidate, count: 64),
                    "candidate")
        for (name, value) in [("architecture", environment.architecture), ("os", environment.os),
                              ("xcode", environment.xcode)] {
            // A slash or tilde would allow a path.
            try require(FixtureManifest.isProvenance(value) && !value.contains { "/\\~|`".contains($0) },
                        "environment.\(name)")
        }
        try require(Set(cases.map(\.id)).count == cases.count, "cases.id")

        format = Self.currentFormat
        self.candidate = candidate
        self.environment = environment
        self.cases = cases.sorted { $0.id < $1.id }
        outcome = cases.isEmpty ? .incomplete : .worst(of: cases.map(\.outcome))
    }

    /// Reads a report and checks that its outcomes follow from its content.
    public init(reading data: Data) throws {
        struct Header: Decodable { let format: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw ReportError.malformedReport }
        guard header.format == Self.currentFormat else { throw ReportError.unsupportedFormat(header.format) }
        guard let read = try? decoder.decode(Report.self, from: data) else { throw ReportError.malformedReport }
        // Built again from its parts, so every rule applies and every outcome is worked out again.
        self = try Report(candidate: read.candidate, environment: read.environment, cases: read.cases.map { item in
            try Case(id: item.id, fixture: item.fixture, plannedChecks: item.plannedChecks, attempts: item.attempts.map {
                try Attempt(stage: $0.stage, failures: $0.failures, checks: $0.checks)
            })
        })
        // Unknown keys, reordered fields and wrong outcomes all fail this comparison.
        guard try self.data() == data else { throw ReportError.malformedReport }
    }

    /// The only accepted byte representation.
    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Creates the file in one step. Never replaces an existing report.
    public func write(to destination: URL) throws {
        guard try data().publish(to: destination) else { throw ReportError.reportExists }
    }
}

extension Report.Case {
    init(id: String, fixture: Report.Fixture, plannedChecks: [String], attempts: [Report.Attempt]) throws {
        guard FixtureManifest.isIdentifier(id) else { throw ReportError.invalidField("cases.id") }
        guard FixtureManifest.isIdentifier(fixture.id) else { throw ReportError.invalidField("fixture.id") }
        guard FixtureManifest.isHex(fixture.digest, count: 64) else { throw ReportError.invalidField("fixture.digest") }
        // A case that checks nothing would always pass.
        guard !plannedChecks.isEmpty, plannedChecks.allSatisfy(FixtureManifest.isIdentifier),
              Set(plannedChecks).count == plannedChecks.count else { throw ReportError.invalidField("plannedChecks") }
        for attempt in attempts {
            let made = attempt.checks.map(\.name)
            let isPossible = switch attempt.failures {
            case []: made.count == plannedChecks.count
            case [.missingCheck]: made.count < plannedChecks.count
            // A trial that threw has no results.
            default: made.isEmpty && !attempt.failures.contains(.missingCheck)
            }
            guard isPossible, made.allSatisfy(plannedChecks.contains) else { throw ReportError.malformedReport }
        }
        self.id = id
        self.fixture = fixture
        self.plannedChecks = plannedChecks.sorted()
        self.attempts = attempts
        outcome = attempts.isEmpty ? .incomplete : .worst(of: attempts.map(\.outcome))
    }
}

extension Report.Attempt {
    init(stage: Stage?, failures: [FailureCode], checks: [Report.Check]) throws {
        // Cleaning up can fail after something else did. Nothing else combines.
        let combines = failures.dropLast().allSatisfy { [.fixtureChanged, .workspaceNotRemoved].contains($0) }
        guard Set(checks.map(\.name)).count == checks.count, checks.allSatisfy(\.isValid), combines,
              stage == nil || !failures.isEmpty && !failures.contains(.missingCheck) else {
            throw ReportError.malformedReport
        }
        self.stage = stage
        self.failures = failures
        self.checks = checks.sorted { $0.name < $1.name }
        outcome = .worst(of: failures.map(\.outcome) + checks.flatMap(\.findings).map(\.code.outcome))
    }
}

extension Report.Check {
    init(name: String, differences: [Difference]) throws {
        self.name = name
        findings = try Dictionary(grouping: differences) { difference in
            [difference.code, Self.redacted(difference.record.entity)]
                + (difference.property.map { [Self.redacted($0.text)] } ?? [])
        }.map { key, group in
            guard let code = FindingCode(rawValue: key[0]) else { throw ReportError.malformedReport }
            return Report.Finding(code: code, entity: key[1], property: key.count > 2 ? key[2] : nil, count: group.count)
        }.sorted { $0.precedes($1) }
    }

    private static func redacted(_ name: String) -> String {
        Report.Finding.isPlain(name) ? name : "redacted"
    }

    /// Strictly ascending, so equal findings have to be counted together.
    var isValid: Bool {
        findings.allSatisfy(\.isValid) && zip(findings, findings.dropFirst()).allSatisfy { $0.precedes($1) }
    }
}

extension Report.Finding {
    /// Swift's own ASCII identifiers, which is what a schema is made of.
    static func isPlain(_ name: String) -> Bool {
        func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) || byte == 95 }
        guard name.utf8.count <= 64, let first = name.utf8.first, isLetter(first) else { return false }
        return name.utf8.allSatisfy { isLetter($0) || (48...57).contains($0) }
    }

    var isValid: Bool {
        (property != nil) == code.isInProperty && Self.isPlain(entity) && property.map(Self.isPlain) != false && count > 0
    }

    func precedes(_ other: Self) -> Bool {
        [code.rawValue, entity, property ?? ""]
            .lexicographicallyPrecedes([other.code.rawValue, other.entity, other.property ?? ""])
    }
}

private extension Difference {
    var property: PropertyName? {
        switch kind {
        case .field(let name, _), .relationship(let name, _): name
        case .missingRecord, .extraRecord, .duplicateRecord: nil
        }
    }
}
