import Foundation
import GRDB
import Platform
import Records
import Synchronization

/// A regular dose: whole units of one kind at a local time of day, on or off (dosing 11.1).
public struct ScheduledDose: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    /// Local minutes since midnight, 0 to 1439.
    public var minuteOfDay: Int
    /// 1 to 60, as hand entry has them.
    public var units: Int
    public var kind: InsulinKind
    public var isOn: Bool
    /// When it was last switched on or given a new time: it is first due after this (11.3).
    var effectiveFrom: Date?
    /// The due instant of the latest occurrence logged or dismissed (11.4, 11.11, 11.12). Only a new time clears it.
    var loggedThrough: Date?

    public init(id: UUID = UUID(), minuteOfDay: Int, units: Int, kind: InsulinKind, isOn: Bool) {
        self.id = id
        self.minuteOfDay = minuteOfDay
        self.units = units
        self.kind = kind
        self.isOn = isOn
    }

    /// Whether the occurrence due at `due` was logged or dismissed, at its time or before it (11.9, 11.10, 11.12).
    func isLogged(_ due: Date) -> Bool {
        loggedThrough.map { due <= $0 } ?? false
    }
}

/// One time a scheduled dose comes due (dosing 11.4).
public struct Occurrence: Hashable, Codable, Sendable {
    public var schedule: UUID
    public var due: Date

    public init(schedule: UUID, due: Date) {
        self.schedule = schedule
        self.due = due
    }
}

/// When a scheduled dose is due, worked out from its row, the clock and the zone alone, so it holds
/// whether or not the app is running (11.3).
///
/// A dose is due once on each local day. A time the clock skips is due as the clock passes it, and
/// one the clock repeats is due at the first.
public enum ScheduleClock {
    public static func latestDue(atOrBefore instant: Date, minuteOfDay: Int, zone: TimeZone) -> Date {
        let today = due(minuteOfDay, daysFrom: instant, 0, zone)
        return today <= instant ? today : due(minuteOfDay, daysFrom: instant, -1, zone)
    }

    public static func nextDue(after instant: Date, minuteOfDay: Int, zone: TimeZone) -> Date {
        let today = due(minuteOfDay, daysFrom: instant, 0, zone)
        return today > instant ? today : due(minuteOfDay, daysFrom: instant, 1, zone)
    }

    /// The dose's latest occurrence, where the dose is on and that occurrence came due after it was
    /// switched on or given its time, and is not logged or dismissed (11.4).
    public static func outstanding(_ dose: ScheduledDose, now: Date, zone: TimeZone) -> Occurrence? {
        let due = latestDue(atOrBefore: now, minuteOfDay: dose.minuteOfDay, zone: zone)
        guard dose.isOn, due > dose.effectiveFrom ?? .distantPast, !dose.isLogged(due) else { return nil }
        return Occurrence(schedule: dose.id, due: due)
    }

    /// The one occurrence Home shows (11.8): the latest to come due, while it is outstanding, or else
    /// the next to come, from two hours before it is due. Once a later occurrence has come due an
    /// earlier one is not shown, though it may still be outstanding. Of two due at one instant, the
    /// lower identity.
    public static func shown(_ doses: [ScheduledDose], now: Date, zone: TimeZone) -> Occurrence? {
        func first(_ occurrences: [Occurrence]) -> Occurrence? {
            occurrences.min { ($0.due, $0.schedule.uuidString) < ($1.due, $1.schedule.uuidString) }
        }
        let on = doses.filter(\.isOn)
        let latest = on.compactMap { dose in
            let due = latestDue(atOrBefore: now, minuteOfDay: dose.minuteOfDay, zone: zone)
            return due > dose.effectiveFrom ?? .distantPast ? due : nil
        }.max()
        if let last = first(on.compactMap { outstanding($0, now: now, zone: zone) }.filter { $0.due == latest }) { return last }
        return first(on.compactMap { dose in
            let due = nextDue(after: now, minuteOfDay: dose.minuteOfDay, zone: zone)
            return due > now + 2 * 3600 || dose.isLogged(due) ? nil : Occurrence(schedule: dose.id, due: due)
        })
    }

    /// The dose of `doses` this occurrence is of, where it is outstanding or the one shown; otherwise nil.
    static func dose(loggable occurrence: Occurrence, among doses: [ScheduledDose], now: Date, zone: TimeZone) -> ScheduledDose? {
        let shown = shown(doses, now: now, zone: zone)
        return doses.first { $0.id == occurrence.schedule && (occurrence == shown || occurrence == outstanding($0, now: now, zone: zone)) }
    }

    /// The local day an occurrence is due on, as `20270115`.
    static func day(of due: Date, zone: TimeZone) -> String {
        dayFormat(zone).format(due)
    }

    /// The dose's occurrence on a local day, as `day(of:zone:)` gives it. Nil for text that is no day.
    static func occurrence(of dose: ScheduledDose, on day: String, zone: TimeZone) -> Occurrence? {
        guard let start = try? dayFormat(zone).parse(day) else { return nil }
        return Occurrence(schedule: dose.id, due: due(dose.minuteOfDay, daysFrom: start, 0, zone))
    }

    private static func dayFormat(_ zone: TimeZone) -> Date.ISO8601FormatStyle {
        Date.ISO8601FormatStyle(dateSeparator: .omitted, timeZone: zone).year().month().day()
    }

    /// The instant a time of day falls on, `days` after the local day `instant` is on.
    private static func due(_ minuteOfDay: Int, daysFrom instant: Date, _ days: Int, _ zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: instant)
        let day = calendar.date(byAdding: .day, value: days, to: today) ?? today
        return calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: day) ?? day
    }
}

/// Which occurrence an insulin dose saved by hand is for (11.9–11.11).
public enum ScheduleMatcher {
    /// At most one occurrence, whatever the dose.
    public enum Match: Equatable, Sendable {
        case log(Occurrence)
        case ask(ScheduleQuestion)
        case none
    }

    /// For each schedule that is on and of the dose's kind, the occurrence outstanding at `now` and
    /// the next one to come are considered, where not yet logged. From an hour before its due time
    /// the dose is taken as that occurrence's; from six hours before, the user is asked. Of several
    /// that qualify, the one due nearest the dose's time is taken; of two as near, the earlier, and
    /// then by identity, so the order of `schedules` never decides what is stored.
    ///
    /// `dose` is the event as stored, and `schedules` are those of `ScheduledDoseStore.all(in:)`.
    public static func match(dose: Event, schedules: [ScheduledDose], now: Date, zone: TimeZone) -> Match {
        let occurrences = schedules.filter { $0.isOn && $0.kind.rawValue == dose.kind }.flatMap { schedule in
            let next = ScheduleClock.nextDue(after: now, minuteOfDay: schedule.minuteOfDay, zone: zone)
            return [
                ScheduleClock.outstanding(schedule, now: now, zone: zone),
                schedule.isLogged(next) ? nil : Occurrence(schedule: schedule.id, due: next),
            ].compactMap(\.self)
        }
        func nearest(within hours: Double) -> Occurrence? {
            occurrences.filter { dose.time >= $0.due - hours * 3600 }
                .min { first, second in
                    let gaps = (abs(first.due.milliseconds - dose.time.milliseconds), abs(second.due.milliseconds - dose.time.milliseconds))
                    return (gaps.0, first.due, first.schedule.uuidString) < (gaps.1, second.due, second.schedule.uuidString)
                }
        }
        if let occurrence = nearest(within: 1) { return .log(occurrence) }
        guard let occurrence = nearest(within: 6) else { return .none }
        let text = "Is this your \(EventText.time(occurrence.due, zone: zone)) \(dose.kind ?? "")?"
        return .ask(ScheduleQuestion(occurrence: occurrence, dose: dose.id, text: text))
    }
}

/// Whether a dose taken early was the scheduled one (11.10). It is held in memory only: `No`, or no
/// answer, changes nothing.
public struct ScheduleQuestion: Equatable, Sendable {
    public let occurrence: Occurrence
    /// The insulin dose's identity.
    public let dose: UUID
    /// `Is this your 19:30 basal?`
    public let text: String
}

/// The scheduled doses, one JSON array in `UserDefaults`, and the logging and dismissal of an occurrence. No
/// occurrence is stored: `ScheduleClock` works it out.
public struct ScheduledDoseStore: Sendable {
    static let key = "dosing.schedules"
    /// With the largest repeat count each still has a day of reminders (11.1, Q15).
    public static let limit = 4

    /// The doses storage starts with, both off (11.2).
    static let starting = [
        ScheduledDose(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)), minuteOfDay: 7 * 60 + 30, units: 15, kind: .basal, isOn: false),
        ScheduledDose(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2)), minuteOfDay: 19 * 60 + 30, units: 15, kind: .basal, isOn: false),
    ]

    // What `InsulinDoseSaver` writes with too.
    let storage: Storage
    let eventLog: EventLog
    let settings: InsulinSettingsStore
    let now: @Sendable () -> Date
    let zone: @Sendable () -> TimeZone
    let afterChange: @Sendable () -> Void
    private let diagnostics: Log
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    /// Held for each read-and-store of the doses, by every store, so two writers cannot each store
    /// over the other's change.
    private static let writing = Mutex(())

    /// `zone` gives the device's time zone at each read. `afterChange` runs after each change to the
    /// doses and each log.
    public init(
        storage: Storage, log: EventLog, settings: InsulinSettingsStore = InsulinSettingsStore(), defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { .now }, zone: @escaping @Sendable () -> TimeZone = { .current },
        afterChange: @escaping @Sendable () -> Void = {}, diagnostics: Log = Log(category: "dosing")
    ) {
        self.storage = storage
        eventLog = log
        self.settings = settings
        self.defaults = defaults
        self.now = now
        self.zone = zone
        self.afterChange = afterChange
        self.diagnostics = diagnostics
    }

    // MARK: The doses

    /// The doses as they were set. The starting two are written when the key is absent and never
    /// otherwise, so a deleted one stays deleted (11.2).
    public func all() -> [ScheduledDose] {
        stored() ?? Self.writing.withLock { _ in seeded() }
    }

    /// The doses for `ScheduleClock`: whatever asks if an occurrence is outstanding reads these. An
    /// occurrence with a link row counts as logged here, even where the app stopped before `log`
    /// could write it to the dose.
    public func all(in db: Database) throws -> [ScheduledDose] {
        let rows = try Row.fetchAll(db, sql: "SELECT schedule_id, max(due) AS due FROM insulin_schedule_link GROUP BY schedule_id")
        let linked = Dictionary(uniqueKeysWithValues: rows.map { ($0["schedule_id"] as String, Date(milliseconds: $0["due"])) })
        return all().map { dose in
            var dose = dose
            if let due = linked[dose.id.uuidString] { dose.setLogged(due) }
            return dose
        }
    }

    /// One element after each change to the doses, a log included, made through any store over the
    /// same `UserDefaults`.
    public func changes() -> AsyncStream<Void> {
        defaults.changes(of: Self.key)
    }

    /// Adds a dose. Throws `EntryError.outOfRange` for a fifth one or a value outside its range.
    public func add(_ dose: ScheduledDose) throws {
        try Self.check(dose)
        guard all().count < Self.limit else { throw EntryError.outOfRange }
        var dose = dose
        dose.effectiveFrom = now()
        change { $0.append(dose) }
    }

    /// Stores the time, units, kind and switch of the dose with this identity; one no longer stored
    /// stays deleted. Switching it on or giving it a new time ends its occurrence (11.4). Throws
    /// `EntryError.outOfRange` for a value outside its range.
    public func update(_ dose: ScheduledDose) throws {
        try Self.check(dose)
        change { doses in
            guard let index = doses.firstIndex(where: { $0.id == dose.id }) else { return }
            let stored = doses[index]
            let starts = dose.isOn && !stored.isOn || dose.minuteOfDay != stored.minuteOfDay
            doses[index] = dose
            // The caller's copy may be older than a log.
            doses[index].effectiveFrom = starts ? now() : stored.effectiveFrom
            // A dismissal is of the time the dose had (11.3). A log still counts: `all(in:)` reads its link row.
            doses[index].loggedThrough = dose.minuteOfDay == stored.minuteOfDay ? stored.loggedThrough : nil
        }
    }

    /// Ends the dose's occurrence and leaves what was logged from it (13.3).
    public func delete(_ id: UUID) {
        change { $0.removeAll { $0.id == id } }
    }

    // MARK: Logging and dismissing

    /// Writes one insulin dose with the schedule's units and kind as they stand, timed at `time`, the
    /// instant `Log` was chosen, and its link to the occurrence (11.5). Returns false, having
    /// written nothing, where the occurrence is neither outstanding nor the one Home shows. A throw
    /// leaves it as it was (11.7).
    public func log(_ occurrence: Occurrence, at time: Date) throws -> Bool {
        let logged = try storage.database.write { db in
            guard let dose = ScheduleClock.dose(loggable: occurrence, among: try all(in: db), now: time, zone: zone()) else { return false }
            let product = settings.read().product(for: dose.kind)
            let draft = try HandEntry.insulin(units: dose.units, kind: dose.kind, product: product, time: time, now: time)
            try eventLog.insert(draft, in: db)
            try link(occurrence, to: draft.id, in: db)
            return true
        }
        if logged { setLogged(occurrence) }
        return logged
    }

    /// Ends the occurrence Home shows, with no record of it (11.12).
    public func dismiss(_ occurrence: Occurrence) {
        end(occurrence)
    }

    /// `Yes` to the question: logs the occurrence with the dose it was asked about. Writes nothing
    /// where that dose has been deleted, or has a link, since a dose logs one occurrence (11.10, 11.11).
    public func confirm(_ question: ScheduleQuestion) throws {
        let logged = try storage.database.write { db in
            let isFree = try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS (SELECT 1 FROM event WHERE id = :dose) AND NOT EXISTS (SELECT 1 FROM insulin_schedule_link WHERE event_id = :dose)",
                arguments: ["dose": question.dose.uuidString]
            )
            guard isFree == true else { return false }
            try link(question.occurrence, to: question.dose, in: db)
            return true
        }
        if logged { setLogged(question.occurrence) }
    }

    /// Keeps the schedule and the due time beside the dose that logged them (11.5).
    func link(_ occurrence: Occurrence, to dose: UUID, in db: Database) throws {
        try db.execute(
            sql: "INSERT INTO insulin_schedule_link (event_id, schedule_id, due) VALUES (?, ?, ?)",
            arguments: [dose.uuidString, occurrence.schedule.uuidString, occurrence.due.milliseconds]
        )
    }

    /// Marks the schedule once the link has committed, so the occurrence stays ended when the dose
    /// is deleted (11.11).
    func setLogged(_ occurrence: Occurrence) {
        end(occurrence)
        diagnostics.info(DosingLog.occurrenceLogged(occurrence.schedule))
    }

    // MARK: Export

    /// The doses as the export archive takes them (records 12.1).
    public func exportSettings() -> [ExportSetting] {
        _ = all()
        return [ExportSetting(owner: "dosing", key: Self.key, value: defaults.string(forKey: Self.key) ?? "[]")]
    }

    // MARK: Private

    private static func check(_ dose: ScheduledDose) throws {
        guard MinuteOfDay.range ~= dose.minuteOfDay, HandEntry.units ~= dose.units else { throw EntryError.outOfRange }
    }

    private func end(_ occurrence: Occurrence) {
        change { doses in
            guard let index = doses.firstIndex(where: { $0.id == occurrence.schedule }) else { return }
            doses[index].setLogged(occurrence.due)
        }
    }

    private func change(_ edit: (inout [ScheduledDose]) -> Void) {
        Self.writing.withLock { _ in
            var doses = seeded()
            edit(&doses)
            store(doses)
        }
        afterChange()
    }

    /// Nil until storage holds the doses.
    private func stored() -> [ScheduledDose]? {
        guard let text = defaults.string(forKey: Self.key) else { return nil }
        return (try? DoseJSON.decode([ScheduledDose].self, from: text)) ?? []
    }

    /// The doses, written as the starting two where storage holds none yet. Called with `writing` held.
    private func seeded() -> [ScheduledDose] {
        if let doses = stored() { return doses }
        store(Self.starting)
        return Self.starting
    }

    private func store(_ doses: [ScheduledDose]) {
        // Whole numbers, strings and instants always encode.
        guard let text = try? DoseJSON.encode(doses) else { return }
        defaults.set(text, forKey: Self.key)
    }
}

extension ScheduledDose {
    /// Counts every occurrence up to the one due at `due` as logged or dismissed. Never takes a log back.
    fileprivate mutating func setLogged(_ due: Date) {
        loggedThrough = max(loggedThrough ?? due, due)
    }
}
