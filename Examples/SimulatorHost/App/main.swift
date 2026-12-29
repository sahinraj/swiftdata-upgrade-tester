import UIKit

/// One build of the sample app. The old build only knows how to be version 1, the new one is version 3.
///
/// It runs the operation named by its first argument and writes what it can read, or the error, to a file
/// named by its second argument. Then it keeps running, as an app does, until something terminates it.
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else { return false }
        let result = URL.documentsDirectory.appending(path: arguments[2])
        do {
            let support = URL.applicationSupportDirectory
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let store = support.appending(path: "Notes.store")
            #if OLD_BUILD
            let release = Release<V1.Note>(schema: V1.self, plan: nil)
            #else
            let release = Release<V3.Note>(schema: V3.self, plan: PlanToV3.self)
            #endif
            try SnapshotFile(release.run(arguments[1], on: store)).data()
                .write(to: result.appendingPathExtension("json"), options: .atomic)
        } catch {
            try? Data("\(error)".utf8).write(to: result.appendingPathExtension("error"), options: .atomic)
        }
        return true
    }
}

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
