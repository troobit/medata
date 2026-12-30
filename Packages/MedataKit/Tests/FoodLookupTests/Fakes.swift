import Foundation
import Platform
import Synchronization
@testable import FoodLookup

/// What a fake online source was asked.
struct Asked: Hashable, Sendable {
    var words: [String]
    var place: [String]?
}

/// An online source that records what it is asked and gives what the test says.
final class FakeSource: OnlineFoodSource {
    private let calls = Mutex<[Asked]>([])
    private let answer: @Sendable (Asked) async -> [OnlineFood]

    init(_ answer: @escaping @Sendable (Asked) async -> [OnlineFood]) {
        self.answer = answer
    }

    /// Gives `foods` with no place, and `atPlace` with one.
    convenience init(_ foods: [OnlineFood] = [], atPlace: [OnlineFood] = []) {
        self.init { $0.place == nil ? foods : atPlace }
    }

    var asked: [Asked] { calls.withLock { $0 } }

    func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        let asked = Asked(words: words, place: place)
        calls.withLock { $0.append(asked) }
        return await answer(asked)
    }
}

/// Holds whatever waits on it until the wait is cancelled or, where it ignores that, released.
final class Gate: Sendable {
    private struct State {
        var held: [CheckedContinuation<Void, Never>] = []
        var cancelled = 0
    }

    private let state = Mutex(State())

    var held: Int { state.withLock { $0.held.count } }
    var cancelled: Int { state.withLock { $0.cancelled } }

    func wait(ignoringCancellation: Bool = false) async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                state.withLock { $0.held.append(continuation) }
            }
        } onCancel: {
            state.withLock { $0.cancelled += 1 }
            if !ignoringCancellation { release() }
        }
    }

    func release() {
        let held = state.withLock { state in
            defer { state.held = [] }
            return state.held
        }
        held.forEach { $0.resume() }
    }
}

final class FakePlaces: PlaceFinding {
    private let calls = Mutex(0)
    private let found: @Sendable () async -> String?

    init(_ found: String?) {
        self.found = { found }
    }

    init(_ found: @escaping @Sendable () async -> String?) {
        self.found = found
    }

    var count: Int { calls.withLock { $0 } }

    func place() async -> String? {
        calls.withLock { $0 += 1 }
        return await found()
    }
}

/// A clock that moves only when the test says.
final class TestClock: Clock {
    struct Instant: InstantProtocol {
        var offset: Duration = .zero
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (first: Instant, second: Instant) -> Bool { first.offset < second.offset }
    }

    private struct Sleeper {
        var id: UUID
        var deadline: Instant
        var continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant()
        var sleepers: [Sleeper] = []
        var cancelled: Set<UUID> = []
    }

    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }
    var sleepers: Int { state.withLock { $0.sleepers.count } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let cancelled = state.withLock { state in
                    if state.cancelled.contains(id) { return true }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return false
                }
                if cancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let sleeper = state.withLock { state in
                state.cancelled.insert(id)
                let sleeper = state.sleepers.first { $0.id == id }
                state.sleepers.removeAll { $0.id == id }
                return sleeper
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let due = state.sleepers.filter { $0.deadline <= state.now }
            state.sleepers.removeAll { $0.deadline <= state.now }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }
}

/// Waits for another task to reach a state.
func until(_ condition: () -> Bool) async {
    while !condition() { await Task.yield() }
}

/// An online food of an invented name, per 100 g unless told otherwise.
func onlineFood(
    _ name: String, carbohydrate: Double = 20, kind: FoodSource.Kind = .publisher, serving: Double? = 100,
    figure: NutrientFigure? = nil
) -> OnlineFood {
    OnlineFood(
        name: name, source: FoodSource(kind: kind, name: "Maker of \(name)", page: URL(string: "https://example.test/food")),
        figure: figure ?? .per100Grams(carbohydrate), servingGrams: serving
    )
}
