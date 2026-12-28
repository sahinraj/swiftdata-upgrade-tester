import Foundation

/// Rules for fixture-relative paths. A valid path stays inside the fixture on any filesystem.
enum FixturePath {
    static func validate(_ path: String, limits: FixtureLimits) throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.utf8.count <= 1_024,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              path.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 && $0 != "\\" }) else {
            throw FixtureError.unsafePath(path)
        }
        guard parts.count <= limits.depth else { throw FixtureError.limitExceeded("depth") }
    }

    /// Names that a case-insensitive or normalizing filesystem would treat as the same file share this key.
    static func folded(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Byte order, so the manifest does not depend on locale.
    static func precedes(_ first: String, _ second: String) -> Bool {
        first.utf8.lexicographicallyPrecedes(second.utf8)
    }
}

extension URL {
    /// This location as an absolute path, fixed now so that it does not follow later changes of the
    /// working directory. `standardizedFileURL` alone leaves some relative URLs relative.
    ///
    /// Links are not resolved, because callers must still be able to refuse them.
    package var pinnedToCurrentDirectory: URL { URL(fileURLWithPath: path).standardizedFileURL }
}
