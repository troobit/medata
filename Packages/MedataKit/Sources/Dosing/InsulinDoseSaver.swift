import Foundation
import GRDB
import Records

/// A new insulin dose as the entry sheet holds it.
public struct NewInsulinDose: Equatable, Sendable {
    public var units: Int
    public var kind: InsulinKind
    public var time: Date

    public init(units: Int, kind: InsulinKind, time: Date) {
        self.units = units
        self.kind = kind
        self.time = time
    }
}

/// What a saved dose was to the scheduled doses.
public enum SaveOutcome: Equatable, Sendable {
    case saved
    /// It logged this occurrence.
    case logged(Occurrence)
    /// It may be this scheduled dose, and nothing is written for it until the user says so (11.10).
    case ask(ScheduleQuestion)
}

/// The one write for a new insulin dose, with the calculation it came from and the scheduled dose it
/// logs (dosing 9.1, 11.6, 11.9). An edit of a stored dose is Records' own and comes nowhere near this.
public struct InsulinDoseSaver: Sendable {
    private let schedules: ScheduledDoseStore

    /// Writes where `schedules` logs, with its clock and settings, and announces the change as it does.
    public init(schedules: ScheduledDoseStore) {
        self.schedules = schedules
    }

    /// Stores the dose in one transaction: all of it, or on a throw none, and the occurrence is then
    /// as it was (11.7). `opening` is what the sheet opened with, and `adjust` the occurrence it was
    /// opened for, which the dose logs where it is outstanding or the one Home shows.
    public func save(_ dose: NewInsulinDose, opening: Opening?, adjust: Occurrence?) async throws -> SaveOutcome {
        try await write(dose, opening: opening, adjust: adjust).outcome
    }

    /// `save`, for a caller that goes on to name the dose it stored.
    public func write(
        _ dose: NewInsulinDose, opening: Opening?, adjust: Occurrence?
    ) async throws -> (event: Event, outcome: SaveOutcome) {
        let (event, outcome) = try await schedules.storage.database.write { [schedules] db -> (Event, SaveOutcome) in
            let (now, zone) = (schedules.now(), schedules.zone())
            let product = schedules.settings.read().product(for: dose.kind)
            let draft = try HandEntry.insulin(units: dose.units, kind: dose.kind, product: product, time: dose.time, now: now)
            let event = try schedules.eventLog.insert(draft, in: db)
            if dose.kind == .bolus, let working = opening?.working {
                try Self.store(working, of: event.id, in: db)
            }

            let doses = try schedules.all(in: db)
            if let adjust, ScheduleClock.dose(loggable: adjust, among: doses, now: now, zone: zone) != nil {
                try schedules.link(adjust, to: event.id, in: db)
                return (event, .logged(adjust))
            }
            switch ScheduleMatcher.match(dose: event, schedules: doses, now: now, zone: zone) {
            case .log(let occurrence):
                try schedules.link(occurrence, to: event.id, in: db)
                return (event, .logged(occurrence))
            case .ask(let question):
                return (event, .ask(question))
            case .none:
                return (event, .saved)
            }
        }
        if case .logged(let occurrence) = outcome {
            schedules.setLogged(occurrence)
        } else {
            schedules.afterChange()
        }
        return (event, outcome)
    }

    /// Stores the calculation a bolus was saved from, with one row for each event it names (9.2). It
    /// is written here once and nowhere changed (9.4). Where a record it names has been deleted since
    /// the sheet opened, nothing is stored: a deleted record is kept nowhere (13.4).
    private static func store(_ working: DoseWorking, of dose: UUID, in db: Database) throws {
        let names = working.namedEvents.map(\.uuidString)
        let reading = working.correction.reading?.seq
        for name in names {
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM event WHERE id = ?)", arguments: [name]) == true else { return }
        }
        if let reading, try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM reading WHERE seq = ?)", arguments: [reading]) != true {
            return
        }
        try db.execute(
            sql: """
                INSERT INTO dose_snapshot (event_id, reading_seq, rule_version, reference_time, suggested_units, working)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                dose.uuidString, reading, working.ruleVersion, working.reference.instant.milliseconds, working.suggested, try DoseJSON.encode(working),
            ]
        )
        for name in names {
            try db.execute(sql: "INSERT INTO dose_snapshot_name (snapshot_id, event_id) VALUES (?, ?)", arguments: [dose.uuidString, name])
        }
    }
}

private extension DoseWorking {
    /// Every stored event the calculation holds the identity of. The usual meal it assumed is none;
    /// the bolus that meal was assumed for is among the insulin remaining.
    var namedEvents: Set<UUID> {
        let eaten = uncovered.items.compactMap { item -> UUID? in
            if case .stored(let id) = item.source { id } else { nil }
        }
        return Set([subject?.id].compactMap(\.self) + reduction.activities.map(\.id) + remaining.items.map(\.id) + eaten)
    }
}
