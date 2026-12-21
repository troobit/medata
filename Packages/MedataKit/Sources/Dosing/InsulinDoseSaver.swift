import Foundation
import GRDB
import Platform
import Records

/// A new insulin dose as the insulin form holds it.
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

public enum SaveOutcome: Equatable, Sendable {
    case saved
    /// The dose also logged this scheduled dose's occurrence (11.6, 11.9).
    case logged(Occurrence)
    /// The dose is saved, and the user is asked whether it replaces this scheduled dose (11.10).
    case ask(ScheduleQuestion)
}

/// The one write for a new insulin dose, with its snapshot and its link to a scheduled dose
/// (9.1, 9.3, 11.5 to 11.7, 11.9 to 11.11). An edit of a stored dose is Records' own and runs
/// nothing here (9.5).
public struct InsulinDoseSaver: Sendable {
    private let schedules: ScheduledDoseStore

    /// Writes through the store's log, insulin settings and clock, and calls its after-change
    /// closure once a save has committed.
    public init(schedules: ScheduledDoseStore) {
        self.schedules = schedules
    }

    /// One write transaction: the insulin event; for a bolus whose opening value came from a
    /// calculation, that calculation as a snapshot, whatever units are saved; then the occurrence
    /// `adjust` names where it is still outstanding, or else the one the dose matches. A throw
    /// leaves nothing written and the occurrence outstanding (11.7).
    public func save(_ dose: NewInsulinDose, opening: Opening?, adjust: Occurrence?) async throws -> SaveOutcome {
        let schedules = schedules
        let now = schedules.now(), zone = schedules.zone()
        let outcome = try await schedules.storage.database.write { db -> SaveOutcome in
            let product = schedules.settings.read().product(for: dose.kind).raw
            let draft = try HandEntry.insulin(units: dose.units, kind: dose.kind, product: product, time: dose.time, now: now)
            let event = try schedules.log.insert(draft, in: db)

            if dose.kind == .bolus, let working = opening?.working {
                try Self.snapshot(working, for: event.id, in: db)
            }

            let stored = schedules.all()
            if let adjust, let schedule = stored.first(where: { $0.id == adjust.schedule }),
               ScheduleClock.outstanding(schedule, now: now, zone: zone) == adjust, try !schedules.isLinked(adjust, in: db) {
                try schedules.link(event.id, to: adjust, in: db)
                return .logged(adjust)
            }
            let saved = ScheduleMatcher.Dose(id: event.id, kind: dose.kind, time: dose.time)
            switch ScheduleMatcher.match(dose: saved, schedules: stored, now: now, zone: zone) {
            case .log(let occurrence) where try !schedules.isLinked(occurrence, in: db):
                try schedules.link(event.id, to: occurrence, in: db)
                return .logged(occurrence)
            case .ask(let question) where try !schedules.isLinked(question.occurrence, in: db):
                return .ask(question)
            default:
                return .saved
            }
        }
        if case .logged(let occurrence) = outcome {
            // The link row already marks it logged, so a failure here loses nothing.
            try? schedules.markLogged(occurrence)
        }
        schedules.afterChange()
        return outcome
    }

    /// Stores the working once, with one name row per record it holds the identity of: the
    /// subject, the reduction's activities and the stored items of both sums; an assumed item has
    /// none. Where one of them, or the reading used, is no longer in the database, nothing is
    /// stored (13.4). Nothing ever updates the row (9.4).
    private static func snapshot(_ working: DoseWorking, for dose: UUID, in db: Database) throws {
        var named = Set(working.reduction.activities.map(\.id) + working.remaining.items.map(\.bolus))
        if let subject = working.subject?.id { named.insert(subject) }
        for item in working.uncovered.items {
            if case .stored(let id) = item.source { named.insert(id) }
        }
        let names = named.map(\.uuidString).sorted()
        let reading = working.correction.reading?.seq

        let found = try Int.fetchOne(
            db, sql: "SELECT count(*) FROM event WHERE id IN (\(names.map { _ in "?" }.joined(separator: ", ")))",
            arguments: StatementArguments(names)
        )
        guard found == names.count else { return }
        if let reading, try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM reading WHERE seq = ?)", arguments: [reading]) != true {
            return
        }

        try db.execute(
            sql: """
                INSERT INTO dose_snapshot (event_id, reading_seq, rule_version, reference_time, suggested_units, working)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                dose.uuidString, reading, working.ruleVersion,
                Int64((working.reference.instant.timeIntervalSince1970 * 1000).rounded()), working.suggested, try working.json(),
            ]
        )
        for name in names {
            try db.execute(sql: "INSERT INTO dose_snapshot_name (snapshot_id, event_id) VALUES (?, ?)", arguments: [dose.uuidString, name])
        }
    }
}
