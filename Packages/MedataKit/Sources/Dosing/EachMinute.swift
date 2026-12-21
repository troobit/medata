import Foundation

/// Calls `tick` at the start of each minute of `now` until its task is cancelled. A sleep that ends a
/// moment early by that clock is followed by one for the rest of the minute.
func eachMinute(
    now: @Sendable () -> Date, sleep: @Sendable (Duration) async throws -> Void, _ tick: @MainActor @Sendable () -> Void
) async {
    while !Task.isCancelled {
        let intoMinute = now().milliseconds % 60_000
        guard (try? await sleep(.milliseconds(60_000 - intoMinute))) != nil else { return }
        await tick()
    }
}
