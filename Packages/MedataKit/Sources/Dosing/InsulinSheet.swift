import Foundation
import GRDB
import Records

/// What the insulin sheet is opened for, where it is not opened empty-handed (dosing 8.2).
public enum InsulinPrefill: Equatable, Sendable {
    /// `Adjust` on an outstanding scheduled dose (11.6).
    case adjust(Occurrence)
    /// A `no bolus recorded` line: the meal or intake it names, and its time (7.12).
    case unbolused(subject: UUID, time: Date)
}

/// The value the insulin sheet opens with for one kind, and where it came from.
public struct Opening: Equatable, Sendable {
    /// The source line of a value with no source, and of one the user has changed (8.4).
    public static let noSource = "U"

    public var units: Int
    public var sourceLine: String
    /// The calculation the value came from, which a bolus saved from the sheet is stored with,
    /// whatever its units (9.1). Nil for a value that was not worked out.
    public var working: DoseWorking?
}

/// The sources the insulin sheet's opening value is chosen from, read once as it opens (dosing 8.2).
public struct InsulinSheetContext: Equatable, Sendable {
    /// The scheduled dose `Adjust` was chosen for.
    public var adjust: ScheduledDose?
    /// The dose for the meal or intake of a `no bolus recorded` line, at its own time.
    public var line: DoseWorking?
    /// The dose for the latest meal or intake, at the present. Nil where the carbohydrate source
    /// does not apply (8.3).
    public var carbohydrate: DoseWorking?
    /// The dose for no meal or intake, at the present.
    public var correction: DoseWorking?
    /// The units of the stored dose with the latest time, for each kind that has one.
    public var lastUnits: [InsulinKind: Int] = [:]

    /// The kind the sheet opens with (8.1).
    public var initialKind: InsulinKind { adjust?.kind ?? .bolus }

    /// The table of dosing section 8: the first source that applies to `kind`. `markers` are those
    /// of the carbohydrate source's meal, and times are shown in `zone`.
    public func opening(for kind: InsulinKind, markers: [String], zone: TimeZone) -> Opening {
        if let adjust, adjust.kind == kind {
            return Opening(units: adjust.units, sourceLine: "scheduled \(kind.rawValue)")
        }
        if kind == .bolus, let calculated = calculated(markers: markers, zone: zone) {
            return calculated
        }
        if let units = lastUnits[kind] {
            return Opening(units: units, sourceLine: "last \(kind.rawValue)")
        }
        return Opening(units: 5, sourceLine: Opening.noSource)
    }

    /// The first suggested dose of 1 U or more, as far as the sheet's own maximum.
    private func calculated(markers: [String], zone: TimeZone) -> Opening? {
        func opening(_ working: DoseWorking?, _ sourceLine: (DoseWorking) -> String?) -> Opening? {
            guard let working, working.suggested >= 1, let line = sourceLine(working) else { return nil }
            return Opening(units: min(working.suggested, HandEntry.units.upperBound), sourceLine: line, working: working)
        }
        return opening(line) { working in
            working.subject.flatMap { meal in meal.grams.map { "for \($0) g at \(EventText.time(meal.time.instant, zone: zone))" } }
        } ?? opening(carbohydrate) { working in
            working.coverage.map { (["from \($0.grams) g at \($0.ratio.shortText) g/U"] + markers).joined(separator: " · ") }
        } ?? opening(correction) { working in
            // With an input absent no reading entered the dose, and the line names none.
            let reading = working.correction.absent.isEmpty ? working.correction.reading : nil
            return reading.map { "correction from \($0.value.text)" } ?? "correction"
        }
    }
}

/// Reads what a new insulin dose can open with, in the caller's one transaction (8.2, 8.3).
public func loadInsulinSheetContext(
    _ db: Database, loader: DoseContextLoader, schedules: ScheduledDoseStore, prefill: InsulinPrefill?, now: LocalInstant
) throws -> InsulinSheetContext {
    let inputs = try loader.load(db, reference: now)
    var context = InsulinSheetContext(correction: DoseCalculator.calculate(inputs))
    // The loader gives events oldest first.
    if let latest = inputs.carbohydrate.last, DoseCalculator.isRecent(latest.time, at: now),
       !inputs.boluses.contains(where: { $0.time.instant > latest.time.instant }) {
        context.carbohydrate = inputs.working(for: latest).flatMap { $0.suggested >= 1 ? $0 : nil }
    }
    for kind in InsulinKind.allCases {
        context.lastUnits[kind] = try loader.log.latestDose(of: kind, in: db)?.value.map { Int($0) }
    }
    switch prefill {
    case .adjust(let occurrence):
        context.adjust = try schedules.all(in: db).first { $0.id == occurrence.schedule }
    case .unbolused(let subject, _):
        if let event = try loader.log.event(subject, in: db).flatMap(CarbohydrateEvent.init) {
            context.line = try loader.load(db, reference: event.time).working(for: event)
        }
    case nil:
        break
    }
    return context
}

/// Whether the insulin sheet opens by itself once this meal or intake is stored (8.6): it is of the
/// last 45 minutes and suggests 1 U or more.
public func shouldOfferBolus(_ db: Database, loader: DoseContextLoader, subject: UUID, now: LocalInstant) throws -> Bool {
    guard let event = try loader.log.event(subject, in: db).flatMap(CarbohydrateEvent.init), DoseCalculator.isRecent(event.time, at: now),
          let working = try loader.load(db, reference: now).working(for: event)
    else { return false }
    return working.suggested >= 1
}

private extension DoseInputs {
    /// The dose for a stored meal or intake at these inputs' reference; nil where it has no total.
    func working(for event: CarbohydrateEvent) -> DoseWorking? {
        var inputs = self
        inputs.subject = Subject(id: event.id, time: event.time, grams: event.grams)
        return DoseCalculator.calculate(inputs)
    }
}
