import Foundation

/// Bounds applied before any file content is read.
public struct FixtureLimits: Sendable {
    public var entries: Int
    public var totalBytes: Int64
    public var depth: Int

    public init(entries: Int = 1_024, totalBytes: Int64 = 1 << 30, depth: Int = 16) {
        self.entries = entries
        self.totalBytes = totalBytes
        self.depth = depth
    }
}

/// Everything about a fixture that the capture service cannot observe for itself.
public struct FixtureDescription: Equatable, Sendable {
    public var fixtureID: String
    public var origin: String
    public var schemaVersion: String
    public var writer: FixtureManifest.Writer
    public var dataset: FixtureManifest.Dataset
    public var store: String
    public var expectedSnapshotDigest: String

    /// `origin` has no default on purpose: the caller must state that the data is synthetic.
    public init(fixtureID: String, origin: String, schemaVersion: String,
                writer: FixtureManifest.Writer, dataset: FixtureManifest.Dataset,
                store: String, expectedSnapshotDigest: String) {
        self.fixtureID = fixtureID
        self.origin = origin
        self.schemaVersion = schemaVersion
        self.writer = writer
        self.dataset = dataset
        self.store = store
        self.expectedSnapshotDigest = expectedSnapshotDigest
    }
}

/// Format 1 of the sealed fixture manifest. It is stored outside the fixture directory.
public struct FixtureManifest: Codable, Equatable, Sendable {
    public static let currentFormat = 1

    public struct Writer: Codable, Equatable, Sendable {
        public var tag: String
        public var commit: String
        public var build: String
        public var xcode: String
        public var os: String

        public init(tag: String, commit: String, build: String, xcode: String, os: String) {
            self.tag = tag
            self.commit = commit
            self.build = build
            self.xcode = xcode
            self.os = os
        }
    }

    public struct Dataset: Codable, Equatable, Sendable {
        public var id: String
        public var revision: Int
        public var seed: UInt64

        public init(id: String, revision: Int, seed: UInt64) {
            self.id = id
            self.revision = revision
            self.seed = seed
        }
    }

    public struct File: Codable, Equatable, Sendable {
        public var path: String
        public var bytes: Int64
        public var sha256: String

        public init(path: String, bytes: Int64, sha256: String) {
            self.path = path
            self.bytes = bytes
            self.sha256 = sha256
        }
    }

    public var format: Int
    public var fixtureID: String
    public var origin: String
    public var schemaVersion: String
    public var writer: Writer
    public var dataset: Dataset
    public var store: String
    public var files: [File]
    public var expectedSnapshotDigest: String

    public init(_ description: FixtureDescription, files: [File]) {
        format = Self.currentFormat
        fixtureID = description.fixtureID
        origin = description.origin
        schemaVersion = description.schemaVersion
        writer = description.writer
        dataset = description.dataset
        store = description.store
        self.files = files
        expectedSnapshotDigest = description.expectedSnapshotDigest
    }

    /// The only accepted byte representation, so one manifest has exactly one digest.
    public func canonicalData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data, limits: FixtureLimits) throws -> FixtureManifest {
        struct Header: Decodable { let format: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else {
            throw FixtureError.malformedManifest
        }
        guard header.format == currentFormat else { throw FixtureError.unsupportedFormat(header.format) }
        guard let manifest = try? decoder.decode(FixtureManifest.self, from: data) else {
            throw FixtureError.malformedManifest
        }
        try manifest.validate(limits: limits)
        // Unknown keys, duplicate keys and reordered fields all fail this comparison.
        guard try manifest.canonicalData() == data else { throw FixtureError.malformedManifest }
        return manifest
    }

    func validate(limits: FixtureLimits) throws {
        func require(_ condition: Bool, _ field: String) throws {
            guard condition else { throw FixtureError.invalidField(field) }
        }
        try require(origin == "synthetic", "origin")
        try require(Self.isIdentifier(fixtureID), "fixtureID")
        let version = schemaVersion.split(separator: ".", omittingEmptySubsequences: false)
        try require(version.count == 3 && version.allSatisfy { part in
            (1...9).contains(part.utf8.count) && part.utf8.allSatisfy { (48...57).contains($0) }
        }, "schemaVersion")
        try require(Self.isProvenance(writer.tag), "writer.tag")
        try require(Self.isHex(writer.commit, count: 40) || Self.isHex(writer.commit, count: 64), "writer.commit")
        try require(Self.isProvenance(writer.build), "writer.build")
        try require(Self.isProvenance(writer.xcode), "writer.xcode")
        try require(Self.isProvenance(writer.os), "writer.os")
        try require(Self.isIdentifier(dataset.id), "dataset.id")
        try require(dataset.revision >= 1, "dataset.revision")
        try require(Self.isHex(expectedSnapshotDigest, count: 64), "expectedSnapshotDigest")

        guard files.count <= limits.entries else { throw FixtureError.limitExceeded("entries") }
        var folded = Set<String>()
        var remaining = limits.totalBytes
        for file in files {
            try FixturePath.validate(file.path, limits: limits)
            guard folded.insert(FixturePath.folded(file.path)).inserted else {
                throw FixtureError.collidingPaths(file.path)
            }
            try require(file.bytes >= 0, "files.bytes")
            guard file.bytes <= remaining else { throw FixtureError.limitExceeded("totalBytes") }
            remaining -= file.bytes
            try require(Self.isHex(file.sha256, count: 64), "files.sha256")
        }
        try require(zip(files, files.dropFirst()).allSatisfy { FixturePath.precedes($0.path, $1.path) }, "files")
        try require(files.contains { $0.path == store }, "store")
    }

    /// Lowercase ASCII letters, digits, dots and hyphens, starting with a letter or digit.
    package static func isIdentifier(_ value: String) -> Bool {
        guard (1...128).contains(value.utf8.count), let first = value.utf8.first else { return false }
        func isAlphanumeric(_ byte: UInt8) -> Bool { (97...122).contains(byte) || (48...57).contains(byte) }
        return isAlphanumeric(first) && value.utf8.allSatisfy { isAlphanumeric($0) || $0 == 45 || $0 == 46 }
    }

    /// Printable ASCII. Angle brackets are refused so an unfilled `<placeholder>` cannot be sealed.
    package static func isProvenance(_ value: String) -> Bool {
        (1...128).contains(value.utf8.count)
            && value.utf8.contains { $0 != 32 }
            && value.utf8.allSatisfy { (32...126).contains($0) && $0 != 60 && $0 != 62 }
    }

    package static func isHex(_ value: String, count: Int) -> Bool {
        value.utf8.count == count
            && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
