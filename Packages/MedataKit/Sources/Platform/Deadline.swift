/// Waits for work that may take too long.
public enum Deadline {
    /// What `work` gives, or nothing once `deadline` passes or the caller is cancelled. The work is
    /// then cancelled and whatever it gives is dropped; work that ignores that is not waited for.
    public static func value<Value: Sendable>(
        by deadline: ContinuousClock.Instant, of work: @escaping @Sendable () async -> Value
    ) async -> Value? {
        let (first, continuation) = AsyncStream<Value?>.makeStream()
        let working = Task { _ = continuation.yield(await work()) }
        let waiting = Task {
            try? await Task.sleep(until: deadline, clock: .continuous)
            continuation.yield(nil)
        }
        defer {
            working.cancel()
            waiting.cancel()
        }
        for await value in first { return value }
        return nil
    }
}
