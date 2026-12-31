import Estimation
import FoodLookup
import Foundation
import Platform
import Records
import Synchronization

/// The food database the app has.
let bundled = Result {
    try FoodDatabase.load(Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../Medata/Resources/FoodDatabase.json")))
}

/// A `UserDefaults` of a test's own, empty of quick adds, removed with it.
final class TestDefaults: Sendable {
    private let suite = "FoodLookupTests-\(UUID())"
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    nonisolated(unsafe) let defaults: UserDefaults
    var presets: Presets { Presets(defaults: defaults) }
    var settings: LookupSettings.Store { LookupSettings.Store(defaults: defaults) }

    init() {
        defaults = UserDefaults(suiteName: suite)!
        presets.all().forEach { presets.delete($0.id) }
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }
}

/// The app's event log over a database of a test's own, removed with it.
final class TestRecords: Sendable {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "FoodLookupTests-\(UUID())")
    let storage: Storage
    let log: EventLog

    init() {
        storage = try! Storage(directory: directory, schema: [EventLog.schema])
        log = EventLog(storage: storage)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// An intake that keeps these answers, as whoever asked the lookup records it.
    @discardableResult
    func record(_ entries: [Detail.Value], at time: Date) throws -> Event {
        let draft = EventDraft(type: .intake, time: time, value: 30, detail: ["lookup": .array(entries)])
        return try storage.database.write { try log.insert(draft, in: $0) }
    }
}

extension Food {
    /// A solid of 50 g of carbohydrate per 100 g unless said otherwise, all its figures from one record.
    static func test(
        _ name: String, kind: FoodKind = .solid, carbohydrate: Double = 50, density: Double = 1, proteinSource: String = "Table, 1",
        trace: Bool? = nil, serving: Serving? = nil, usual: Double? = nil
    ) -> Food {
        func sourced(_ value: Double, _ source: String = "Table, 1") -> Sourced<Double> { Sourced(value: value, source: source) }
        return Food(
            id: name, name: name, kind: kind, density: sourced(density, "Densities, 1"), energy: sourced(0),
            carbohydrate: Sourced(value: carbohydrate, source: "Table, 1", trace: trace),
            protein: sourced(8, proteinSource), fat: sourced(20), fibre: nil, serving: serving, usual: usual.map { sourced($0, "Portions, usual") },
            calibration: [:]
        )
    }
}

extension Serving {
    static func test(_ unit: String, _ plural: String, _ grams: Double) -> Serving {
        Serving(unit: unit, plural: plural, gramsPerUnit: grams, step: 1, source: "Portions, \(unit)")
    }
}

extension FoodAnswer {
    var matches: [FoodMatch] {
        switch self {
        case .match(let match): [match]
        case .choice(let matches): matches
        case .none: []
        }
    }
}

/// A clock a test moves. A sleep ends when the time passes its end, or at once when its task is cancelled.
final class TestClock: Clock {
    typealias Instant = ContinuousClock.Instant
    private struct State {
        var now = ContinuousClock.now
        var sleepers: [UUID: (end: Instant, continuation: CheckedContinuation<Void, any Error>)] = [:]
        var cancelled: Set<UUID> = []
    }
    private let state = Mutex(State())
    let minimumResolution = Duration.zero
    var now: Instant { state.withLock { $0.now } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let result = state.withLock { state -> Result<Void, any Error>? in
                    if state.cancelled.contains(id) { return .failure(CancellationError()) }
                    if deadline <= state.now { return .success(()) }
                    state.sleepers[id] = (deadline, continuation)
                    return nil
                }
                if let result { continuation.resume(with: result) }
            }
        } onCancel: {
            state.withLock { state in
                state.cancelled.insert(id)
                return state.sleepers.removeValue(forKey: id)
            }?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { state in
            state.now += duration
            let due = state.sleepers.filter { $0.value.end <= state.now }
            due.keys.forEach { state.sleepers[$0] = nil }
            return due
        }
        due.values.forEach { $0.continuation.resume() }
    }

    /// Returns once something sleeps on the clock.
    func isSlept() async {
        while state.withLock({ $0.sleepers.isEmpty }) { await Task.yield() }
    }
}

/// Something a test waits for, and that can be held until the test opens it.
final class Gate: Sendable {
    private let state = Mutex((isOpen: false, waiting: [CheckedContinuation<Void, Never>]()))

    func open() {
        state.withLock { state in
            state.isOpen = true
            defer { state.waiting = [] }
            return state.waiting
        }.forEach { $0.resume() }
    }

    /// Ignores cancellation.
    func wait() async {
        await withCheckedContinuation { continuation in
            let isOpen = state.withLock { state in
                if !state.isOpen { state.waiting.append(continuation) }
                return state.isOpen
            }
            if isOpen { continuation.resume() }
        }
    }
}

/// An online source that gives what a test says and records what it was asked.
final class FakeSource: OnlineFoodSource {
    struct Asked: Equatable {
        var words: [String]
        var place: [String]?
    }

    private let calls = Mutex<[Asked]>([])
    let cancelled = Gate()
    /// It answers once this is open, whether or not it has been cancelled.
    let held: Gate?
    private let answer: @Sendable (Asked) -> [OnlineFood]

    var asked: [Asked] { calls.withLock { $0 } }

    init(held: Gate? = nil, _ answer: @escaping @Sendable (Asked) -> [OnlineFood] = { _ in [] }) {
        self.held = held
        self.answer = answer
    }

    func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        let asked = Asked(words: words, place: place)
        calls.withLock { $0.append(asked) }
        await withTaskCancellationHandler { await held?.wait() } onCancel: { cancelled.open() }
        return answer(asked)
    }
}

final class FakePlaces: PlaceFinding {
    private let calls = Mutex(0)
    let found: String?
    let held: Gate?
    var count: Int { calls.withLock { $0 } }

    init(_ found: String?, held: Gate? = nil) {
        self.found = found
        self.held = held
    }

    func place() async -> String? {
        calls.withLock { $0 += 1 }
        await held?.wait()
        return found
    }
}
