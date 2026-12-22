import Foundation
import GRDB
import Platform
import Records

/// A dose the user takes at the same local time each day (11.1).
public struct ScheduledDose: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    /// The local time of day in minutes from midnight, 0 to 1439.
    public var minuteOfDay: Int
    /// Whole units, 1 to 60.
    public var units: Int
    public var kind: InsulinKind
    public var isOn: Bool
    /// When it was last switched on or given a new time. Only the store writes it.
    var effectiveFrom: Date?
    /// The due instant of the latest occurrence logged. Only the store writes it, and nothing lowers it.
    var loggedThrough: Date?

    public init(id: UUID = UUID(), minuteOfDay: Int, units: Int, kind: InsulinKind, isOn: Bool = false) {
        self.id = id
        self.minuteOfDay = minuteOfDay
        self.units = units
        self.kind = kind
        self.isOn = isOn
    }

    /// The time of day as the schedule is named: `19:30`.
    public var timeText: String {
        String(format: "%02d:%02d", minuteOfDay / 60, minuteOfDay % 60)
    }

    /// Whether the occurrence due at `due` has been logged, as far as the schedule itself knows.
    func hasLogged(_ due: Date) -> Bool {
        loggedThrough.map { $0 >= due } ?? false
    }
}

/// One time a scheduled dose is due: the schedule and the due instant (dosing design, Scheduled
/// doses). There is no stored occurrence.
public struct Occurrence: Hashable, Codable, Sendable {
    public var schedule: UUID
    public var due: Date

    public init(schedule: UUID, due: Date) {
        self.schedule = schedule
        self.due = due
    }
}

// MARK: - Clock

/// When a time of day is due, and whether an occurrence is outstanding. Every function is pure:
/// the clock and the zone are passed in, so the answer holds whether or not the app is running
/// (11.3) and follows the local clock through a zone change (Q33).
public enum ScheduleClock {
    /// The latest instant at or before `instant` at which the time of day is due in `zone`.
    public static func latestDue(atOrBefore instant: Date, minuteOfDay: Int, zone: TimeZone) -> Date {
        dues(around: instant, minuteOfDay: minuteOfDay, zone: zone).last { $0 <= instant } ?? instant
    }

    /// The first instant after `instant` at which the time of day is due in `zone`.
    public static func nextDue(after instant: Date, minuteOfDay: Int, zone: TimeZone) -> Date {
        dues(around: instant, minuteOfDay: minuteOfDay, zone: zone).first { $0 > instant } ?? instant
    }

    /// The occurrence at the latest due instant, where the schedule is on, that instant is after
    /// the schedule took effect and it has not been logged (11.4); otherwise none. A link row can
    /// also mark it logged, which `ScheduledDoseStore.outstanding` checks.
    public static func outstanding(_ dose: ScheduledDose, now: Date, zone: TimeZone) -> Occurrence? {
        guard dose.isOn, let effectiveFrom = dose.effectiveFrom else { return nil }
        let due = latestDue(atOrBefore: now, minuteOfDay: dose.minuteOfDay, zone: zone)
        guard due > effectiveFrom, !dose.hasLogged(due) else { return nil }
        return Occurrence(schedule: dose.id, due: due)
    }

    /// The due instant on the local day before `instant`'s, on its own day and on the day after,
    /// in order. One of the first two is at or before `instant` and one of the last two is after.
    /// On the day the clock goes forward a time it skips is due an hour on; on the day it goes
    /// back a time it repeats is due once, the first time.
    private static func dues(around instant: Date, minuteOfDay: Int, zone: TimeZone) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.dateComponents([.year, .month, .day], from: instant)
        return (-1...1).compactMap { offset in
            calendar.date(from: DateComponents(
                year: day.year, month: day.month, day: day.day.map { $0 + offset }, hour: minuteOfDay / 60, minute: minuteOfDay % 60
            ))
        }
    }
}

// MARK: - Store

public enum ScheduledDoseError: Error, Equatable {
    /// The time of day or the units are outside their range; nothing was written.
    case outOfRange
    /// There are already four scheduled doses (11.1).
    case full
    /// No scheduled dose has that identity.
    case notFound
}

/// Reads and writes the scheduled doses and logs their occurrences (section 11). The doses are in
/// `UserDefaults`, as the insulin settings are; what a logged occurrence writes is an insulin
/// event and its `insulin_schedule_link` row. The app creates one store.
public struct ScheduledDoseStore: Sendable {
    public static let key = "dosing.schedules"
    public static let limit = 4
    public static let minutesOfDay = 0...1439

    // `InsulinDoseSaver` writes through the same log, settings, clock and after-change closure.
    let storage: Storage
    let log: EventLog
    let settings: InsulinSettingsStore
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    let now: @Sendable () -> Date
    let zone: @Sendable () -> TimeZone
    private(set) var afterChange: @Sendable () -> Void
    /// Where a logged occurrence is noted; `log` is the event log.
    private let diagnostics: Log
    private let subscribers = Subscribers()

    /// Stores the two seeded doses, 15 U basal at 07:30 and 19:30, both off, where the key is
    /// absent and never otherwise, so one the user deletes does not return (11.2). `afterChange`
    /// runs after every change and every log.
    public init(
        storage: Storage, log: EventLog, settings: InsulinSettingsStore, defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { .now }, zone: @escaping @Sendable () -> TimeZone = { .current },
        afterChange: @escaping @Sendable () -> Void = {}, diagnostics: Log = Log(category: "dosing")
    ) {
        self.storage = storage
        self.log = log
        self.settings = settings
        self.defaults = defaults
        self.now = now
        self.zone = zone
        self.afterChange = afterChange
        self.diagnostics = diagnostics
        if defaults.object(forKey: Self.key) == nil {
            let seeds = [450, 1170].map { ScheduledDose(minuteOfDay: $0, units: 15, kind: .basal) }
            defaults.set(try? Self.json(seeds), forKey: Self.key)
        }
    }

    /// The same store with another after-change closure. `ReminderScheduler` reads the store its
    /// own refresh is the after-change closure of, so the app makes the store, then the scheduler,
    /// then this. Both write under one lock.
    public func notifying(_ afterChange: @escaping @Sendable () -> Void) -> ScheduledDoseStore {
        var store = self
        store.afterChange = afterChange
        return store
    }

    /// One element after each change of the stored doses, a logged occurrence included. Copies
    /// of one store share their subscribers.
    public func changes() -> AsyncStream<Void> {
        subscribers.subscribe()
    }

    /// The scheduled doses in the order they were added; none where they cannot be read.
    public func all() -> [ScheduledDose] {
        guard let text = defaults.string(forKey: Self.key) else { return [] }
        return (try? Self.decoder.decode([ScheduledDose].self, from: Data(text.utf8))) ?? []
    }

    /// Adds a scheduled dose. Throws `ScheduledDoseError.full` at a fifth (11.1).
    public func add(_ dose: ScheduledDose) throws {
        try check(dose)
        try change { doses in
            guard doses.count < Self.limit else { throw ScheduledDoseError.full }
            var dose = dose
            dose.effectiveFrom = dose.isOn ? now() : nil
            dose.loggedThrough = nil
            doses.append(dose)
        }
    }

    /// Stores a dose's time, units, kind and switch. Switching it on or changing its time makes
    /// it first due at the next such time after now (11.3), which ends an outstanding occurrence
    /// (11.4).
    public func update(_ dose: ScheduledDose) throws {
        try check(dose)
        try change { doses in
            guard let index = doses.firstIndex(where: { $0.id == dose.id }) else { throw ScheduledDoseError.notFound }
            let stored = doses[index]
            // What the store keeps is taken from the stored dose, not the caller's copy, which
            // may be older than a log.
            var changed = dose
            changed.loggedThrough = stored.loggedThrough
            let takesEffect = (dose.isOn && !stored.isOn) || dose.minuteOfDay != stored.minuteOfDay
            changed.effectiveFrom = takesEffect ? now() : stored.effectiveFrom
            doses[index] = changed
        }
    }

    /// Removes a scheduled dose, which ends its outstanding occurrence. The doses logged from it
    /// and their link rows stay (13.3).
    public func delete(_ id: UUID) throws {
        try change { $0.removeAll { $0.id == id } }
    }

    /// The outstanding occurrences at `now`, earliest due first: at most one per schedule (11.4).
    /// One whose due instant a link row holds is logged, so a dose already written shows no card
    /// where the app stopped before `loggedThrough` was stored.
    public func outstanding(at now: Date, in db: Database) throws -> [Occurrence] {
        let zone = zone()
        return try all()
            .compactMap { ScheduleClock.outstanding($0, now: now, zone: zone) }
            .filter { try !isLinked($0, in: db) }
            .sorted { ($0.due, $0.schedule.uuidString) < ($1.due, $1.schedule.uuidString) }
    }

    /// Writes one insulin event timed at `instant`, never the due time, with the schedule's units
    /// and kind as they stand and the product name for the kind, and the link row holding the
    /// schedule and the due instant (11.5). Returns false, having written nothing, where the
    /// occurrence is not outstanding at `instant`. A throw leaves nothing written and the
    /// occurrence outstanding (11.7).
    public func log(_ occurrence: Occurrence, at instant: Date) throws -> Bool {
        let zone = zone()
        let logged = try storage.database.write { db in
            guard let dose = all().first(where: { $0.id == occurrence.schedule }),
                  ScheduleClock.outstanding(dose, now: instant, zone: zone) == occurrence,
                  try !isLinked(occurrence, in: db)
            else { return false }
            let product = settings.read().product(for: dose.kind).raw
            let draft = try HandEntry.insulin(units: dose.units, kind: dose.kind, product: product, time: instant, now: instant)
            try link(log.insert(draft, in: db).id, to: occurrence, in: db)
            return true
        }
        guard logged else { return false }
        didLog(occurrence)
        afterChange()
        return true
    }

    /// `Yes` to the question of 11.10: links the dose to the occurrence and marks it logged, where
    /// the dose still exists and has no link; otherwise nothing is written (11.11).
    public func confirm(_ question: ScheduleQuestion) throws {
        let linked = try storage.database.write { db in
            let free = try Bool.fetchOne(
                db,
                sql: """
                    SELECT EXISTS (SELECT 1 FROM event WHERE id = :id)
                       AND NOT EXISTS (SELECT 1 FROM insulin_schedule_link WHERE event_id = :id)
                    """,
                arguments: ["id": question.dose.uuidString]
            ) ?? false
            if free { try link(question.dose, to: question.occurrence, in: db) }
            return free
        }
        guard linked else { return }
        didLog(question.occurrence)
        afterChange()
    }

    /// The scheduled doses as the export archive takes them (records 12.1): the JSON value in one row.
    public func exportSettings() -> [ExportSetting] {
        [ExportSetting(owner: "dosing", key: Self.key, value: defaults.string(forKey: Self.key) ?? "[]")]
    }

    // MARK: Logging, for this store and the dose saver

    /// Keeps the schedule and due instant beside an insulin event (11.5). Called in the
    /// transaction that wrote the event.
    func link(_ event: UUID, to occurrence: Occurrence, in db: Database) throws {
        try db.execute(
            sql: "INSERT INTO insulin_schedule_link (event_id, schedule_id, due) VALUES (?, ?, ?)",
            arguments: [event.uuidString, occurrence.schedule.uuidString, Self.milliseconds(occurrence.due)]
        )
    }

    /// What follows the commit of an occurrence's link row, by any route: the schedule is told,
    /// and the log says which schedule. The link row already marks it logged, so a failure to
    /// store `loggedThrough` loses nothing.
    func didLog(_ occurrence: Occurrence) {
        try? markLogged(occurrence)
        diagnostics.info(DosingLog.occurrenceLogged(occurrence.schedule))
    }

    /// Records on the schedule that the occurrence is logged, after the transaction that linked
    /// it has committed. Nothing lowers `loggedThrough`, so a logged occurrence never returns
    /// (11.11), and one logged before its due time never becomes outstanding (11.4).
    func markLogged(_ occurrence: Occurrence) throws {
        try subscribers.announcing {
            var doses = all()
            guard let index = doses.firstIndex(where: { $0.id == occurrence.schedule }), !doses[index].hasLogged(occurrence.due)
            else { return }
            doses[index].loggedThrough = occurrence.due
            defaults.set(try Self.json(doses), forKey: Self.key)
        }
    }

    func isLinked(_ occurrence: Occurrence, in db: Database) throws -> Bool {
        try Bool.fetchOne(
            db,
            sql: "SELECT EXISTS (SELECT 1 FROM insulin_schedule_link WHERE schedule_id = ? AND due = ?)",
            arguments: [occurrence.schedule.uuidString, Self.milliseconds(occurrence.due)]
        ) ?? false
    }

    // MARK: Private

    private func check(_ dose: ScheduledDose) throws {
        guard Self.minutesOfDay ~= dose.minuteOfDay, HandEntry.units ~= dose.units else { throw ScheduledDoseError.outOfRange }
    }

    private func change(_ body: (inout [ScheduledDose]) throws -> Void) throws {
        try subscribers.announcing {
            var doses = all()
            try body(&doses)
            defaults.set(try Self.json(doses), forKey: Self.key)
        }
        afterChange()
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()

    private static func json(_ doses: [ScheduledDose]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return String(decoding: try encoder.encode(doses), as: UTF8.self)
    }

    /// A due instant is a whole minute, so rounding only removes floating-point error.
    private static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}

// MARK: - Matching a dose saved by hand

/// The one question 11.10 asks about a saved dose. It is held in memory only.
public struct ScheduleQuestion: Equatable, Sendable {
    public var occurrence: Occurrence
    /// The identity of the insulin dose the question is about.
    public var dose: UUID
    /// `Is this your 19:30 basal?`
    public var text: String

    public init(occurrence: Occurrence, dose: UUID, schedule: ScheduledDose) {
        self.occurrence = occurrence
        self.dose = dose
        text = "Is this your \(schedule.timeText) \(schedule.kind.rawValue)?"
    }
}

/// Which occurrence an insulin dose saved any other way than `Log` or `Adjust` belongs to
/// (11.9, 11.10). Pure: it reads the schedules as given and writes nothing.
public enum ScheduleMatcher {
    /// What the matcher reads of a saved insulin dose. The units are not compared (Q17).
    public struct Dose: Equatable, Sendable {
        public var id: UUID
        public var kind: InsulinKind
        public var time: Date

        public init(id: UUID, kind: InsulinKind, time: Date) {
            self.id = id
            self.kind = kind
            self.time = time
        }
    }

    public enum Match: Equatable, Sendable {
        /// The dose logs this occurrence without asking (11.9).
        case log(Occurrence)
        /// The user is asked whether the dose replaces this occurrence (11.10).
        case ask(ScheduleQuestion)
        case none
    }

    /// A dose from this long before a due time logs its occurrence.
    static let logWindow: TimeInterval = 60 * 60
    /// A dose from this long before a due time, and outside `logWindow`, is asked about.
    static let askWindow: TimeInterval = 6 * 60 * 60

    /// For each schedule that is on and of the dose's kind, the outstanding occurrence and the
    /// next one due and not yet logged are candidates. A candidate due no more than 60 minutes
    /// after the dose's time is logged; failing any, one due no more than 6 hours after it is
    /// asked about. Among several, the due instant nearest the dose's time is chosen, so the
    /// result names at most one occurrence (11.11).
    public static func match(dose: Dose, schedules: [ScheduledDose], now: Date, zone: TimeZone) -> Match {
        var candidates: [(schedule: ScheduledDose, due: Date)] = []
        for schedule in schedules where schedule.isOn && schedule.kind == dose.kind {
            if let outstanding = ScheduleClock.outstanding(schedule, now: now, zone: zone) {
                candidates.append((schedule, outstanding.due))
            }
            let next = ScheduleClock.nextDue(after: now, minuteOfDay: schedule.minuteOfDay, zone: zone)
            if !schedule.hasLogged(next) {
                candidates.append((schedule, next))
            }
        }
        // Nearest the dose's time; of two equally near, the earlier, then by identity.
        func nearest(within window: TimeInterval) -> (schedule: ScheduledDose, due: Date)? {
            candidates
                .filter { dose.time >= $0.due - window }
                .min { first, second in
                    let gaps = (abs(first.due.timeIntervalSince(dose.time)), abs(second.due.timeIntervalSince(dose.time)))
                    return (gaps.0, first.due, first.schedule.id.uuidString) < (gaps.1, second.due, second.schedule.id.uuidString)
                }
        }
        if let found = nearest(within: logWindow) {
            return .log(Occurrence(schedule: found.schedule.id, due: found.due))
        }
        if let found = nearest(within: askWindow) {
            let occurrence = Occurrence(schedule: found.schedule.id, due: found.due)
            return .ask(ScheduleQuestion(occurrence: occurrence, dose: dose.id, schedule: found.schedule))
        }
        return .none
    }
}
