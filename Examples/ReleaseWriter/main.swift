import Foundation

let usage = """
    usage: ReleaseWriter capture <repository> <tag> <schema> <expected.json> <new archive>
           ReleaseWriter verify <archive> <manifest digest> <tag> <commit>
    """

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

let arguments = CommandLine.arguments.dropFirst().map { $0 }
do {
    switch (arguments.first, arguments.count) {
    case ("capture", 6):
        guard let schema = Int(arguments[3]) else { fail(usage) }
        let (release, digest) = try Capture.run(
            tag: arguments[2], of: URL(fileURLWithPath: arguments[1]), schema: schema,
            expected: Data(contentsOf: URL(fileURLWithPath: arguments[4])),
            to: Archive(at: URL(fileURLWithPath: arguments[5])))
        print("tag \(release.tag)\ncommit \(release.commit)\nmanifest \(digest)")
        print("Keep these three lines somewhere other than the archive.")
    case ("verify", 5):
        _ = try Archive(at: URL(fileURLWithPath: arguments[1]))
            .open(trustedDigest: arguments[2], writtenBy: Release(tag: arguments[3], commit: arguments[4]))
        print("The archive is intact and comes from \(arguments[3]).")
    default: fail(usage)
    }
} catch {
    fail("Refused: \(error)")
}
