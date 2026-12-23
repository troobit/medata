import Synchronization

/// Waits for work no longer than a limit.
public enum Deadline {
    /// The work's value, or nil where `limit` passes first, and the work is then cancelled. The wait
    /// ends at the limit even where the work does not stop when cancelled; a cancelled caller cancels
    /// the work. `clock` times the limit; a test can give one of its own.
    public static func value<Value: Sendable>(
        within limit: Duration, clock: any Clock<Duration> = ContinuousClock(), of work: @escaping @Sendable () async -> Value
    ) async -> Value? {
        let task = Task { await work() }
        let value = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
                let first = First(continuation)
                let timer = Task {
                    try? await clock.sleep(for: limit)
                    first.resume(nil)
                }
                Task {
                    let value = await task.value
                    first.resume(value)
                    timer.cancel()
                }
            }
        } onCancel: {
            task.cancel()
        }
        if value == nil { task.cancel() }
        return value
    }
}

/// Resumes a continuation with the first value given and ignores the rest.
private final class First<Value: Sendable>: Sendable {
    private let continuation: Mutex<CheckedContinuation<Value?, Never>?>

    init(_ continuation: CheckedContinuation<Value?, Never>) {
        self.continuation = Mutex(continuation)
    }

    func resume(_ value: Value?) {
        continuation.withLock { continuation in
            continuation?.resume(returning: value)
            continuation = nil
        }
    }
}
