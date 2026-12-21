import Foundation
import GRDB
import Records

/// What an in-app open of the insulin sheet carries besides its mode (dosing design, Insulin sheet).
public enum InsulinPrefill: Hashable, Sendable {
    /// Opened by `Adjust` for a scheduled dose's occurrence (11.6).
    case adjust(Occurrence)
    /// Opened from a `no bolus recorded` line: that meal's or intake's identity and time (7.12).
    case unbolused(subject: UUID, time: Date)
}

/// The value a new insulin dose opens on and the line beneath it that names its source (8.2).
public struct Opening: Equatable, Sendable {
    public var units: Int
    public var sourceLine: String
    /// The calculation behind rows 2, 3 and 4 of the table: what a save snapshots (9.1).
    public var working: DoseWorking?

    public init(units: Int, sourceLine: String, working: DoseWorking? = nil) {
        self.units = units
        self.sourceLine = sourceLine
        self.working = working
    }

    /// The line of a value the user has changed, and of row 6 (8.4).
    public static let plainLine = "U"
    /// What the sheet opens on with no source (row 6).
    static let plainUnits = 5
}

/// Everything the insulin sheet's opening value is chosen from, read once as the sheet opens
/// (section 8, decision Q7).
public struct InsulinSheetContext: Equatable, Sendable {
    /// The occurrence `Adjust` opened the sheet for; nil where its schedule is gone.
    public var adjust: Occurrence?
    /// The working of the `no bolus recorded` subject, with its own time as the reference instant.
    public var line: DoseWorking?
    /// The working of the latest meal or intake; nil unless 8.3 holds.
    public var carbohydrate: DoseWorking?
    /// The correction at the moment the sheet opened.
    public var correction: DoseWorking?
    /// The units of the stored dose with the latest time, per kind.
    public var lastUnits: [InsulinKind: Int]
    /// Bolus, or the schedule's kind under `Adjust` (8.1).
    public var initialKind: InsulinKind

    /// The units of the schedule `adjust` names.
    var scheduledUnits: Int?
    /// Minutes east of UTC at the moment the sheet opened, for the time in a source line.
    var utcOffsetMinutes: Int

    /// The table of 8.2 for `kind`: the first row that applies. `markers` are the meal's, which
    /// follow the carbohydrate line (7.7).
    public func opening(for kind: InsulinKind, markers: [String] = []) -> Opening {
        if adjust != nil, kind == initialKind, let scheduledUnits {
            return Opening(units: scheduledUnits, sourceLine: "scheduled \(kind.rawValue)")
        }
        if kind == .bolus {
            if let line, line.suggested >= 1, let subject = line.subject {
                let local = LocalInstant(subject.time.instant, utcOffsetMinutes: utcOffsetMinutes).minuteOfDay
                let time = String(format: "%02d:%02d", local / 60, local % 60)
                return Opening(line, "for \(subject.grams ?? 0) g at \(time)")
            }
            if let carbohydrate, let coverage = carbohydrate.coverage {
                let ratio = coverage.ratio.raw % 10 == 0 ? "\(coverage.ratio.raw / 10)" : "\(coverage.ratio)"
                return Opening(carbohydrate, (["from \(coverage.grams) g at \(ratio) g/U"] + markers).joined(separator: " · "))
            }
            if let correction, correction.suggested >= 1 {
                let reading = correction.correction.reading.map { " from \($0.value)" } ?? ""
                return Opening(correction, "correction\(reading)")
            }
        }
        if let last = lastUnits[kind] {
            return Opening(units: last, sourceLine: "last \(kind.rawValue)")
        }
        return Opening(units: Opening.plainUnits, sourceLine: Opening.plainLine)
    }
}

extension Opening {
    /// A suggested dose as an opening value: 60 where it is above 60 U (8.3), the working kept whole.
    fileprivate init(_ working: DoseWorking, _ sourceLine: String) {
        self.init(units: min(working.suggested, HandEntry.units.upperBound), sourceLine: sourceLine, working: working)
    }
}

/// Reads what the insulin sheet opens with, on `db`, so one transaction sees one state of the
/// records. `schedules` are the stored scheduled doses, which `Adjust` takes its kind and units from.
public func loadInsulinSheetContext(
    _ db: Database, loader: DoseContextLoader, prefill: InsulinPrefill?, schedules: [ScheduledDose], now: LocalInstant
) throws -> InsulinSheetContext {
    let present = try loader.load(db, reference: now)
    var context = InsulinSheetContext(
        correction: DoseCalculator.calculate(present.inputs(subject: nil)), lastUnits: [:], initialKind: .bolus,
        utcOffsetMinutes: now.utcOffsetMinutes
    )

    switch prefill {
    case .adjust(let occurrence):
        if let schedule = schedules.first(where: { $0.id == occurrence.schedule }) {
            context.adjust = occurrence
            context.initialKind = schedule.kind
            context.scheduledUnits = schedule.units
        }
    case .unbolused(let id, _):
        if let event = try loader.log.event(id, in: db), event.isCarbohydrate {
            let subject = Subject(event)
            context.line = DoseCalculator.calculate(try loader.load(db, reference: subject.time).inputs(subject: subject))
        }
    case nil:
        break
    }

    if let latest = try latestCarbohydrate(loader.log, in: db), try !hasBolus(after: latest.time, loader.log, in: db) {
        context.carbohydrate = recentWorking(latest, present)
    }
    for kind in InsulinKind.allCases {
        context.lastUnits[kind] = try Int.fetchOne(
            db,
            sql: """
                SELECT CAST(round(value) AS INTEGER) FROM event WHERE type = 'insulin' AND kind = ? AND value IS NOT NULL
                ORDER BY time DESC, seq DESC LIMIT 1
                """,
            arguments: [kind.rawValue]
        )
    }
    return context
}

/// Whether the insulin sheet opens by itself after the meal or intake `subject` was written: it
/// is timed from 45 minutes before `now` to `now` and its suggested dose is 1 U or more (8.6).
public func shouldOfferBolus(_ db: Database, loader: DoseContextLoader, subject: UUID, now: LocalInstant) throws -> Bool {
    guard let event = try loader.log.event(subject, in: db), event.isCarbohydrate else { return false }
    return recentWorking(event, try loader.load(db, reference: now)) != nil
}

// MARK: - Private

/// The working of a stored meal or intake with the present moment as reference; nil unless it is
/// timed from 45 minutes before that moment to it and suggests 1 U or more (8.3, 8.6).
private func recentWorking(_ event: Event, _ present: DoseContext) -> DoseWorking? {
    let age = present.reference.instant.timeIntervalSince(event.time) / 60
    guard (0...DoseCalculator.pairing).contains(age),
          let working = DoseCalculator.calculate(present.inputs(subject: Subject(event))), working.suggested >= 1
    else { return nil }
    return working
}

/// The stored meal or intake with the latest time, whenever that is.
private func latestCarbohydrate(_ log: EventLog, in db: Database) throws -> Event? {
    try [RecordStream.meal, .intake].compactMap { try log.latest(in: $0, before: .distantFuture, in: db) }
        .max { ($0.time, $0.seq) < ($1.time, $1.seq) }
}

private func hasBolus(after time: Date, _ log: EventLog, in db: Database) throws -> Bool {
    try log.events(in: [.insulin], from: time + 0.001, to: .distantFuture, in: db)
        .contains { $0.kind == InsulinKind.bolus.rawValue }
}

extension Event {
    fileprivate var isCarbohydrate: Bool { type == .meal || type == .intake }
}

extension Subject {
    /// A stored meal or intake as the calculation's subject, with the offset stored on it (2.2).
    init(_ event: Event) {
        self.init(
            id: event.id, time: LocalInstant(event.time, utcOffsetMinutes: event.zoneOffset),
            grams: event.value.map { Int($0.rounded()) }
        )
    }
}
