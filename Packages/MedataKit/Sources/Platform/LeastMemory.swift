import os
import Synchronization

/// The least memory the system leaves the process while work runs, read from
/// `os_proc_available_memory` at both ends and every 50 ms between (training 12.8, 18.7).
public final class LeastMemory: Sendable {
    private let least = Mutex<Int?>(nil)
    private let available: @Sendable () -> Int

    /// `available` gives the memory left in bytes, and 0 where the system does not say.
    public init(available: @escaping @Sendable () -> Int = LeastMemory.available) {
        self.available = available
    }

    /// The least so far, in bytes. Nothing before the work starts and where the system gives no figure.
    public var bytes: Int? {
        least.withLock { $0 }
    }

    /// Runs `work`, reading what is left until it ends.
    public func during<Value: Sendable>(_ work: () async throws -> Value) async rethrows -> Value {
        read()
        let reading = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                read()
            }
        }
        defer {
            reading.cancel()
            read()
        }
        return try await work()
    }

    private func read() {
        let now = available()
        guard now > 0 else { return }
        least.withLock { $0 = min($0 ?? now, now) }
    }

    /// What the system leaves the process now, in bytes; 0 where it does not say, as on a Mac.
    public static func available() -> Int {
        #if os(iOS)
        os_proc_available_memory()
        #else
        0
        #endif
    }
}
