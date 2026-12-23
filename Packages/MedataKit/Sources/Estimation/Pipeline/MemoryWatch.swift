import Synchronization
import os

/// The least memory left to the app while an estimate runs, for the log (14.4). It is read when the
/// watch starts and ends and every 50 ms between, since the least is during a model's run and not at
/// a stage's edge.
struct MemoryWatch {
    /// The bytes left before the system ends the app; nil where the system gives no figure, as on the Mac and
    /// the simulator.
    static let available: @Sendable () -> Int? = {
        #if os(iOS)
        let bytes = os_proc_available_memory()
        return bytes > 0 ? bytes : nil
        #else
        return nil
        #endif
    }

    private let least: Least
    private let polling: Task<Void, Never>

    init(_ available: @escaping @Sendable () -> Int?) {
        let least = Least(available)
        least.read()
        self.least = least
        polling = Task(priority: .high) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                least.read()
            }
        }
    }

    /// Stops watching and gives the least seen, in bytes.
    func finish() -> Int? {
        polling.cancel()
        least.read()
        return least.bytes
    }

    private final class Least: Sendable {
        private let available: @Sendable () -> Int?
        private let kept = Mutex<Int?>(nil)

        init(_ available: @escaping @Sendable () -> Int?) {
            self.available = available
        }

        var bytes: Int? { kept.withLock { $0 } }

        func read() {
            guard let now = available() else { return }
            kept.withLock { $0 = min($0 ?? now, now) }
        }
    }
}
