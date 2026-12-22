import Foundation
import GRDB
import Observation
import Platform
import Records

/// The model behind Home's scheduled-dose cards and low lines (11.8, 15.2, 15.6). It observes one
/// read of the records, listens to the scheduled doses, and works both out again at each minute
/// and at the next due instant, so a card or a line comes and goes with no call from the page.
@MainActor @Observable public final class HomeDosing {
    /// One outstanding occurrence as Home shows it (11.8).
    public struct Card: Identifiable, Equatable, Sendable {
        public var occurrence: Occurrence
        /// The schedule's units and kind as they stand.
        public var units: Int
        public var kind: InsulinKind
        /// The due time on the device's clock: `19:30`.
        public var dueTime: String
        /// Whole hours, rounded down, since the latest dose of the kind; nil with none in 72 hours.
        public var hoursSinceLast: Int?

        public var id: Occurrence { occurrence }
        /// `15 U basal`
        public var title: String { "\(units) U \(kind.rawValue)" }
        /// What the log control writes: `Log 15 U basal`.
        public var logLabel: String { "Log \(title)" }
        /// `last basal 16 h ago`
        public var lastLine: String? { hoursSinceLast.map { "last \(kind.rawValue) \($0) h ago" } }
    }

    /// How far back the latest dose of a kind is looked for (11.8).
    nonisolated static let lastDoseWindow: TimeInterval = 72 * 60 * 60

    /// The target range's lower bound in mmol/L, which `MedataKit` sets from glucose's settings at
    /// launch and on every change. With none there are no lows.
    public var lowerBound: Double? {
        didSet {
            if lowerBound != oldValue { observe() }
        }
    }

    /// One card for each outstanding occurrence, earliest due first.
    public private(set) var cards: [Card] = []
    /// The unanswered lows to ask about, latest first.
    public private(set) var lows: [UnansweredLow] = []

    @ObservationIgnored private let schedules: ScheduledDoseStore
    @ObservationIgnored private let noEat: NoEatStore
    @ObservationIgnored private let log: Log
    /// Counts the observations started, so a value from one that was replaced is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var observing: Task<Void, Never>?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var ticking: Task<Void, Never>?

    /// Reads the records, the clock and the zone through `schedules`, the app's one store.
    public init(schedules: ScheduledDoseStore, log: Log = Log(category: "dosing")) {
        self.schedules = schedules
        noEat = NoEatStore(storage: schedules.storage)
        self.log = log
        observe()

        let changes = schedules.changes()
        listening = Task { [weak self] in
            for await _ in changes {
                self?.observe()
            }
        }
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                let now = schedules.now()
                let next = Self.nextEvaluation(after: now, schedules: schedules.all(), zone: schedules.zone())
                try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)))
                guard !Task.isCancelled, let model = self else { return }
                model.tick()
            }
        }
    }

    isolated deinit {
        observing?.cancel()
        listening?.cancel()
        ticking?.cancel()
    }

    /// The line Home shows for a low: `low at 04:10 · add what you had` (15.2).
    public nonisolated static func line(for low: UnansweredLow, zone: TimeZone = .current) -> String {
        "low at \(timeOfDay(low.time, zone)) · add what you had"
    }

    /// `Log` on a card: one insulin dose timed now and the occurrence logged (11.5). A throw
    /// leaves the card (11.7). The card goes when the observation delivers.
    public nonisolated func log(_ occurrence: Occurrence) async throws {
        _ = try schedules.log(occurrence, at: schedules.now())
    }

    /// `noeat` on a line: keeps the choice, and the line goes when the observation delivers (15.4).
    public nonisolated func dismiss(_ low: UnansweredLow) async throws {
        try await noEat.dismiss(low)
    }

    /// The clock has moved on: a minute has turned or a schedule has come due.
    func tick() {
        observe()
    }

    /// The earlier of the next whole minute and the next due instant of a schedule that is on.
    nonisolated static func nextEvaluation(after now: Date, schedules: [ScheduledDose], zone: TimeZone) -> Date {
        let seconds = now.timeIntervalSince1970
        let minute = now + (60 - seconds.truncatingRemainder(dividingBy: 60))
        let dues = schedules.filter(\.isOn).map { ScheduleClock.nextDue(after: now, minuteOfDay: $0.minuteOfDay, zone: zone) }
        return ([minute] + dues).min() ?? minute
    }

    // MARK: Private

    private struct State: Sendable {
        var cards: [Card] = []
        var lows: [UnansweredLow] = []
    }

    /// Starts the observation of the read, in place of any earlier one. The clock is read at
    /// each fetch, so every value is Home as it stands at the moment it was read.
    private func observe() {
        observing?.cancel()
        generation += 1
        let (generation, schedules, lowerBound) = (generation, schedules, lowerBound)
        let observation = ValueObservation.tracking { db in
            try Self.read(db, schedules: schedules, lowerBound: lowerBound)
        }
        let database = schedules.storage.database
        observing = Task { [weak self] in
            do {
                for try await state in observation.values(in: database) {
                    self?.take(state, generation)
                }
            } catch {
                self?.fail(generation)
            }
        }
    }

    private func take(_ state: State, _ generation: Int) {
        guard generation == self.generation else { return }
        if cards != state.cards { cards = state.cards }
        if lows != state.lows { lows = state.lows }
    }

    /// The read threw: Home shows neither, and the next change or tick reads again.
    private func fail(_ generation: Int) {
        guard generation == self.generation else { return }
        cards = []
        lows = []
        log.error("home_read_failed")
    }

    /// The cards and the lows at the store's clock, in one transaction.
    private nonisolated static func read(_ db: Database, schedules: ScheduledDoseStore, lowerBound: Double?) throws -> State {
        let (now, zone, log) = (schedules.now(), schedules.zone(), schedules.log)
        // The log's reads end before their bound, so the bound is the millisecond after the end.
        let millisecond = 0.001
        var state = State()

        let stored = schedules.all()
        let occurrences = try schedules.outstanding(at: now, in: db)
        if !occurrences.isEmpty {
            let doses = try log.events(in: [.insulin], from: now - lastDoseWindow, to: now + millisecond, in: db)
            state.cards = occurrences.compactMap { occurrence in
                guard let schedule = stored.first(where: { $0.id == occurrence.schedule }) else { return nil }
                let last = doses.last { $0.kind == schedule.kind.rawValue }
                return Card(
                    occurrence: occurrence, units: schedule.units, kind: schedule.kind, dueTime: timeOfDay(occurrence.due, zone),
                    hoursSinceLast: last.map { Int((now.timeIntervalSince($0.time) / 3600).rounded(.down)) }
                )
            }
        }

        guard let lowerBound else { return state }
        let from = now - Lows.period
        let readings = try log.readings(kind: nil, from: from, to: now + millisecond, in: db)
            .filter { $0.value < lowerBound }
            .map { LowReading(seq: $0.seq, time: $0.time) }
        // Tracked even with no low reading, so the first one stored is seen.
        let dismissals = try NoEatStore.times(from: from, in: db)
        guard !readings.isEmpty else { return state }
        let food = try log.events(in: [.meal, .intake], from: from, to: now + Lows.answerWindow + millisecond, in: db).map { event in
            CarbohydrateEvent(
                id: event.id, kind: event.type == .meal ? .meal : .intake,
                time: LocalInstant(event.time, utcOffsetMinutes: event.zoneOffset), grams: event.value.map { Int($0.rounded()) }
            )
        }
        state.lows = Lows.find(readings: readings, carbohydrate: food, dismissals: dismissals, now: now)
        return state
    }

    private nonisolated static func timeOfDay(_ instant: Date, _ zone: TimeZone) -> String {
        let minute = LocalInstant(instant, in: zone).minuteOfDay
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}
