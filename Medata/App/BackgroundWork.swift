import UIKit

/// Work that goes on after the app has left the foreground, for as long as the system allows.
enum BackgroundWork {
    /// Runs `work` to its end. Its task is cancelled where the system's time runs out first.
    static func run(_ work: @escaping @Sendable () async -> Void) async {
        let task = Task.detached(priority: .utility, operation: work)
        let identifier = UIApplication.shared.beginBackgroundTask { task.cancel() }
        await task.value
        UIApplication.shared.endBackgroundTask(identifier)
    }
}
