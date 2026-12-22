import Foundation
import Synchronization

extension UserDefaults {
    /// One element after each change to the text stored under `key`, whoever made it. For a module
    /// that keeps its settings as one JSON string.
    public func changes(of key: String) -> AsyncStream<Void> {
        // `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
        nonisolated(unsafe) let defaults = self
        return AsyncStream { continuation in
            let last = Mutex(defaults.string(forKey: key))
            // The notification is for any key, so only a change of this one is passed on.
            let observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
            ) { _ in
                let text = defaults.string(forKey: key)
                let changed = last.withLock { last in
                    defer { last = text }
                    return last != text
                }
                if changed { continuation.yield() }
            }
            // The token is only handed back to the notification centre, which is thread-safe.
            nonisolated(unsafe) let token = observer
            continuation.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }
}
