import Foundation
import Synchronization
import Testing
@testable import Dosing

/// A `DoseSources` whose glucose the test sets, which counts how often it is asked: once a load.
final class StubGlucose: Sendable {
    struct Failure: Error {}

    private struct State {
        var reading: GlucoseReading?
        var fails = false
        var asked: [Date] = []
    }

    private let state = Mutex(State())

    var reading: GlucoseReading? {
        get { state.withLock { $0.reading } }
        set { state.withLock { $0.reading = newValue } }
    }

    /// Makes every later load throw.
    var fails: Bool {
        get { state.withLock { $0.fails } }
        set { state.withLock { $0.fails = newValue } }
    }

    /// The instants asked for, in order.
    var asked: [Date] { state.withLock { $0.asked } }

    var sources: DoseSources {
        DoseSources { [self] _, instant in
            try state.withLock { state in
                state.asked.append(instant)
                if state.fails { throw Failure() }
                return state.reading
            }
        }
    }
}

/// A clock and a time zone the test sets. The clock's minute passes when the test says so.
final class TestClock: Sendable {
    private let state: Mutex<Date>
    private let place = Mutex(TimeZone.gmt)
    private let slept = Mutex<[Duration]>([])
    private let (minutes, minute) = AsyncStream.makeStream(of: Void.self)

    init(_ now: Date) {
        state = Mutex(now)
    }

    var now: Date {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    var zone: TimeZone {
        get { place.withLock { $0 } }
        set { place.withLock { $0 = newValue } }
    }

    /// How long each sleep was asked to last, in order.
    var sleeps: [Duration] { slept.withLock { $0 } }

    func sleep(_ duration: Duration) async throws {
        slept.withLock { $0.append(duration) }
        for await _ in minutes { return }
        throw CancellationError()
    }

    /// Ends the sleep in progress with the clock at `date`.
    func pass(to date: Date) {
        now = date
        minute.yield()
    }
}

/// Waits for a condition that another task brings about.
@MainActor
func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<500 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("the condition never held", sourceLocation: sourceLocation)
}

/// Long enough for something that should not happen to have happened.
func settle() async throws {
    try await Task.sleep(for: .milliseconds(100))
}
