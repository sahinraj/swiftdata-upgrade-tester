#if os(macOS)
import FixtureKit
import Foundation
import Reporting
import Testing

@Suite(.timeLimit(.minutes(10))) struct ConsumerTests {
    /// Builds a package that depends on this one and has nothing but its public API, then runs it twice.
    @Test func separatePackageReproducesThePublishedReport() throws {
        let consumer = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/ReportConsumer")
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Build-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        let products = work.appendingPathComponent("build")
        try DeveloperTool.run("/usr/bin/swift", ["build", "--package-path", consumer.path,
                                                 "--scratch-path", products.path], timeout: 420)

        let published = try Data(contentsOf: consumer.appendingPathComponent("ExpectedReport.json"))
        #expect(try Report(reading: published).cases.map(\.outcome) == [.passed, .crash, .dataRegression, .timeout])
        for name in ["first.json", "second.json"] {
            let report = work.appendingPathComponent(name)
            try DeveloperTool.run(products.appendingPathComponent("debug/ReportConsumer").path, [report.path])
            #expect(try Data(contentsOf: report) == published)
        }
    }
}
#endif
