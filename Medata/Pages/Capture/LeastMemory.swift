import os
import Synchronization

/// The least memory the system leaves the app over a stretch of work, read from
/// `os_proc_available_memory` at both ends and every 50 ms between (estimation 14.4, phone check 9).
nonisolated final class LeastMemory: Sendable {
    private let least = Mutex(Int.max)

    /// Runs `work`, and gives its result with the least memory left to the app while it ran, in bytes.
    static func during<Value: Sendable>(_ work: () async -> Value) async -> (value: Value, bytes: Int) {
        let watch = LeastMemory()
        watch.read()
        let reading = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                watch.read()
            }
        }
        let value = await work()
        reading.cancel()
        watch.read()
        return (value, watch.least.withLock { $0 })
    }

    private func read() {
        let available = os_proc_available_memory()
        least.withLock { $0 = min($0, available) }
    }
}
