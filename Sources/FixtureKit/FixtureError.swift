/// Why a fixture was refused. Cases carry fixture-relative names only, never absolute paths or file content.
public enum FixtureError: Error, Equatable, Sendable {
    // Writer
    case directoryNotEmpty
    case invalidTimeout
    case writerFailed(status: Int32)
    case writerCrashed(signal: Int32)
    case writerTimedOut
    case writerStillOpen(String)
    case changedDuringCapture

    // Manifest
    case untrustedManifest
    case malformedManifest
    case unsupportedFormat(Int)
    case invalidField(String)
    case manifestInsideFixture
    case manifestExists

    // Directory
    case unsafePath(String)
    case linkedEntry(String)
    case specialEntry(String)
    case collidingPaths(String)
    case unreadable(String)
    case limitExceeded(String)
    case inventoryMismatch([InventoryDifference])
}

/// One difference between a sealed inventory and the directory being verified.
public enum InventoryDifference: Equatable, Sendable {
    case missing(String)
    case unexpected(String)
    case changed(String)
}
