import Foundation
import GRDB
import Observation
import Platform
import Records

/// What Home shows for dosing: a card for the scheduled dose that is due or next and a line for the
/// latest low if it has no carbohydrate recorded, kept as the records, the schedules and the clock have them
/// (dosing 11.8, 15.2, 15.6). Home runs `observe` while it shows.
@MainActor
@Observable
public final class HomeDosing {
    /// The occurrence `ScheduleClock.shown` gives, and the scheduled dose it is of.
    public struct Card: Equatable, Sendable {
        public let occurrence: Occurrence
        /// As the schedule has them now, which is what `log` writes (11.5).
        public let units: Int
        public let kind: InsulinKind
        /// Whole hours, rounded down, since the latest dose of that kind; nil with none within 72 hours.
        public let hoursSinceLast: Int?
    }

    /// Nil where no scheduled dose is to be shown.
    public private(set) var card: Card?
    /// Nil where no low is to be asked about.
    public private(set) var low: UnansweredLow?
    /// The target range's lower bound in mmol/L, which glucose owns (glucose 9.1). `MedataKit` sets it.
    public var lowerBound: Double {
        didSet { evaluate() }
    }

    @ObservationIgnored private var stored: Stored?
    @ObservationIgnored private var following: Task<Void, Never>?
    private let schedules: ScheduledDoseStore
    private let dismissals: LowDismissals
    private let sleep: @Sendable (Duration) async throws -> Void
    private let diagnostics: Log

    /// Reads and logs with `schedules`: its database, event log, clock and zone.
    public init(
        schedules: ScheduledDoseStore, lowerBound: Double,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }, diagnostics: Log = Log(category: "dosing")
    ) {
        self.schedules = schedules
        self.lowerBound = lowerBound
        self.sleep = sleep
        self.diagnostics = diagnostics
        dismissals = LowDismissals(storage: schedules.storage)
    }

    /// Keeps the card and the lines current until its task is cancelled: at each change of a record
    /// they are worked out from, at each change to a scheduled dose, and at the start of each minute,
    /// which is when a dose comes due or comes within two hours.
    public func observe() async {
        // Taken before the first read, so no change falls between the two.
        let changes = schedules.changes()
        follow()
        defer { following?.cancel() }
        await withTaskGroup { group in
            group.addTask { for await _ in changes { await self.follow() } }
            group.addTask { [schedules, sleep] in await eachMinute(now: schedules.now, sleep: sleep) { self.follow() } }
        }
    }

    /// Logs the card's occurrence with a dose taken now (11.5), after which the card goes. A throw
    /// writes nothing and leaves the card (11.7).
    public nonisolated func log(_ occurrence: Occurrence) async throws {
        _ = try schedules.log(occurrence, at: schedules.now())
    }

    /// Ends the card's occurrence with no record of it, after which the card goes (11.12).
    public func dismiss(_ occurrence: Occurrence) {
        schedules.dismiss(occurrence)
    }

    /// `noeat`: the line goes and does not come back (15.4). Where the choice cannot be stored it stays.
    public func dismiss(_ low: UnansweredLow) async {
        do {
            try await dismissals.dismiss(low)
        } catch {
            diagnostics.error(DosingLog.failed(.noeat, error))
        }
    }

    // MARK: Private

    /// What is read of the records and the schedules.
    private struct Stored: Sendable {
        let schedules: [ScheduledDose]
        /// The time of the latest dose of each kind that has one.
        let latestDoses: [InsulinKind: Date]
        let readings: [Reading]
        let carbohydrate: [CarbohydrateEvent]
        let dismissals: [Date]
    }

    /// Follows the read from now on, in place of the one followed before. The scheduled doses are not
    /// in the database, so starting again is how a change to one is read.
    private func follow() {
        following?.cancel()
        let observation = ValueObservation.tracking { [schedules, dismissals] db in
            let log = schedules.eventLog
            // An hour more than a low is asked about for, so that one that began earlier is known to have.
            let since = schedules.now() - 25 * 3600
            return Stored(
                schedules: try schedules.all(in: db),
                latestDoses: try Dictionary(uniqueKeysWithValues: InsulinKind.allCases.compactMap { kind in
                    try log.latestDose(of: kind, in: db).map { (kind, $0.time) }
                }),
                readings: try log.readings(kind: nil, from: since, to: .distantFuture, in: db),
                carbohydrate: try log.events(in: [.meal, .intake], from: since, to: .distantFuture, in: db).compactMap(CarbohydrateEvent.init),
                dismissals: try dismissals.times(db)
            )
        }
        following = Task { [weak self, schedules] in
            do {
                for try await stored in observation.values(in: schedules.storage.database) {
                    guard !Task.isCancelled else { return }
                    self?.stored = stored
                    self?.evaluate()
                }
            } catch {
                guard !Task.isCancelled else { return }
                // What shows stays, and the next minute reads again.
                self?.diagnostics.error(DosingLog.failed(.homeRead, error))
            }
        }
    }

    private func evaluate() {
        guard let stored else { return }
        let (now, zone) = (schedules.now(), schedules.zone())
        card = ScheduleClock.shown(stored.schedules, now: now, zone: zone).flatMap { occurrence in
            stored.schedules.first { $0.id == occurrence.schedule }.map { dose in
                Card(
                    occurrence: occurrence, units: dose.units, kind: dose.kind,
                    hoursSinceLast: stored.latestDoses[dose.kind].flatMap { Self.hours(since: $0, now: now) }
                )
            }
        }
        low = Lows.find(
            readings: stored.readings.filter { $0.value < lowerBound }.map { LowReading(seq: $0.seq, time: $0.time) },
            carbohydrate: stored.carbohydrate, dismissals: stored.dismissals, now: now
        )
    }

    private static func hours(since time: Date, now: Date) -> Int? {
        let hour: Int64 = 3_600_000
        let elapsed = now.milliseconds - time.milliseconds
        return 0...72 * hour ~= elapsed ? Int(elapsed / hour) : nil
    }
}
