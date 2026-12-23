import Foundation
import GRDB
import Records
import Synchronization
import Testing
@testable import Dosing

/// Scheduled doses: how they are kept, and how one is logged or dismissed (dosing 11.1–11.5, 11.7, 11.8,
/// 11.11, 11.12, 12.1, 13.2, 13.3).
/// Everything here is in UTC, from 08:00 on 2027-01-15, unless a test moves the clock.
final class ScheduledDoseStoreTests {
    private let suite = "ScheduledDoseStoreTests-\(UUID())"
    private let defaults: UserDefaults
    private let database: DosingDatabase
    private let settings: InsulinSettingsStore
    private let clock = TestClock(base)
    private let changes = Count()
    private let store: ScheduledDoseStore

    /// How often the store said that something changed.
    private final class Count: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func add() { count.withLock { $0 += 1 } }
    }

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        database = try DosingDatabase()
        settings = InsulinSettingsStore(defaults: defaults)
        store = ScheduledDoseStore(
            storage: database.storage, log: database.log, settings: settings, defaults: defaults, now: { [clock] in clock.now },
            zone: { [clock] in clock.zone }, afterChange: { [changes] in changes.add() }
        )
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: Helpers

    /// What the occurrences of a dose are read from, as `log` reads them.
    private func outstanding(_ id: UUID) throws -> Occurrence? {
        let doses = try database.read(store.all(in:))
        return doses.first { $0.id == id }.flatMap { ScheduleClock.outstanding($0, now: clock.now, zone: clock.zone) }
    }

    /// The occurrence Home shows.
    private func shown() throws -> Occurrence? {
        ScheduleClock.shown(try database.read(store.all(in:)), now: clock.now, zone: clock.zone)
    }

    private func stored(_ id: UUID) throws -> ScheduledDose {
        try #require(store.all().first { $0.id == id })
    }

    /// Adds a dose at 19:30, switched on now, and returns its first occurrence.
    @discardableResult
    private func addEvening(units: Int = 15, kind: InsulinKind = .basal) throws -> Occurrence {
        let dose = ScheduledDose(minuteOfDay: 19 * 60 + 30, units: units, kind: kind, isOn: true)
        try store.add(dose)
        return Occurrence(schedule: dose.id, due: at(19, 30).instant)
    }

    private func change(_ id: UUID, _ edit: (inout ScheduledDose) -> Void) throws {
        var dose = try stored(id)
        edit(&dose)
        try store.update(dose)
    }

    private func doses() throws -> [Event] {
        try database.read { try self.database.log.events(in: [.insulin], from: .distantPast, to: .distantFuture, in: $0) }
    }

    private struct Link: Equatable {
        let event: UUID?
        let schedule: UUID?
        let due: Date
    }

    private func links() throws -> [Link] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT event_id, schedule_id, due FROM insulin_schedule_link ORDER BY due").map {
                Link(event: UUID(uuidString: $0["event_id"]), schedule: UUID(uuidString: $0["schedule_id"]), due: Date(milliseconds: $0["due"]))
            }
        }
    }

    // MARK: Seeds (11.2)

    @Test func storageStartsWithTwoDosesBothOff() throws {
        let seeds = store.all()
        #expect(seeds.map(\.minuteOfDay) == [7 * 60 + 30, 19 * 60 + 30])
        #expect(seeds.map(\.units) == [15, 15])
        #expect(seeds.map(\.kind) == [.basal, .basal])
        #expect(seeds.map(\.isOn) == [false, false])
        #expect(Set(seeds.map(\.id)).count == 2)
        #expect(store.all() == seeds)
    }

    @Test func aDeletedSeedDoesNotReturn() throws {
        let seeds = store.all()
        store.delete(seeds[0].id)
        #expect(ScheduledDoseStore(storage: database.storage, log: database.log, defaults: defaults).all() == [seeds[1]])
        store.delete(seeds[1].id)
        #expect(ScheduledDoseStore(storage: database.storage, log: database.log, defaults: defaults).all().isEmpty)
    }

    // MARK: Adding and changing (11.1)

    @Test func aFifthDoseIsRefused() throws {
        for hour in [12, 13] {
            try store.add(ScheduledDose(minuteOfDay: hour * 60, units: 4, kind: .bolus, isOn: false))
        }
        let four = store.all()
        #expect(four.count == 4)
        #expect(throws: EntryError.outOfRange) { try self.store.add(ScheduledDose(minuteOfDay: 840, units: 4, kind: .bolus, isOn: false)) }
        #expect(store.all() == four)
    }

    @Test(arguments: [(450, 0), (450, 61), (-1, 15), (1440, 15)])
    func aValueOutsideItsRangeIsRefused(minuteOfDay: Int, units: Int) throws {
        let seeds = store.all()
        #expect(throws: EntryError.outOfRange) {
            try self.store.add(ScheduledDose(minuteOfDay: minuteOfDay, units: units, kind: .basal, isOn: true))
        }
        #expect(throws: EntryError.outOfRange) {
            try self.change(seeds[0].id) { ($0.minuteOfDay, $0.units) = (minuteOfDay, units) }
        }
        #expect(store.all() == seeds)
        #expect(changes.value == 0)
    }

    @Test func theEndsOfTheRangesAreKept() throws {
        let seeds = store.all()
        try change(seeds[0].id) { ($0.minuteOfDay, $0.units, $0.kind) = (0, 1, .bolus) }
        try change(seeds[1].id) { ($0.minuteOfDay, $0.units) = (1439, 60) }
        #expect(store.all().map(\.minuteOfDay) == [0, 1439])
        #expect(store.all().map(\.units) == [1, 60])
        #expect(store.all().map(\.kind) == [.bolus, .basal])
    }

    /// A page changes a copy, which may have been read before an occurrence was logged.
    @Test func aCopyReadBeforeALogDoesNotTakeTheLogBack() throws {
        let evening = try addEvening()
        clock.now = evening.due
        var copy = try stored(evening.schedule)
        #expect(try store.log(evening, at: clock.now))

        copy.units = 12
        try store.update(copy)

        #expect(try stored(evening.schedule).units == 12)
        // The dose's own mark, which holds when the logged dose and its link are deleted.
        #expect(try stored(evening.schedule).loggedThrough == evening.due)
    }

    @Test func aChangeToADeletedDoseDoesNotBringItBack() throws {
        let seeds = store.all()
        store.delete(seeds[0].id)
        try store.update(seeds[0])
        #expect(store.all() == [seeds[1]])
    }

    // MARK: When a dose is due (11.3, 11.4)

    @Test func aDoseIsFirstDueAtTheNextTimeAfterItIsSwitchedOn() throws {
        let morning = store.all()[0]
        // Switched on at 08:00, after 07:30.
        try change(morning.id) { $0.isOn = true }
        #expect(try outstanding(morning.id) == nil)
        clock.now = at(7, 29, day: 1).instant
        #expect(try outstanding(morning.id) == nil)
        clock.now = at(7, 30, day: 1).instant
        #expect(try outstanding(morning.id) == Occurrence(schedule: morning.id, due: clock.now))
    }

    @Test func aDoseIsFirstDueAtTheNextTimeAfterItsTimeIsChanged() throws {
        let evening = try addEvening()
        clock.now = at(20).instant
        #expect(try outstanding(evening.schedule) == evening)

        // To a time already past today, which ends the one outstanding.
        try change(evening.schedule) { $0.minuteOfDay = 19 * 60 }
        #expect(try outstanding(evening.schedule) == nil)
        clock.now = at(19, day: 1).instant
        #expect(try outstanding(evening.schedule)?.due == clock.now)

        // Back to the first time: what had ended does not return.
        clock.now = at(20, day: 1).instant
        try change(evening.schedule) { $0.minuteOfDay = 19 * 60 + 30 }
        #expect(try outstanding(evening.schedule) == nil)
    }

    /// A change of units or kind is not a new time.
    @Test func aChangeOfUnitsOrKindLeavesTheOccurrenceOutstanding() throws {
        let evening = try addEvening()
        clock.now = at(20).instant
        try change(evening.schedule) { ($0.units, $0.kind) = (4, .bolus) }
        #expect(try outstanding(evening.schedule) == evening)
    }

    @Test func anOccurrenceEndsWhenTheDoseNextComesDueAndWritesNothing() throws {
        let evening = try addEvening()
        clock.now = at(19, 29, day: 1).instant
        #expect(try outstanding(evening.schedule) == evening)
        clock.now = at(19, 30, day: 1).instant
        #expect(try outstanding(evening.schedule) == Occurrence(schedule: evening.schedule, due: clock.now))
        #expect(try store.log(evening, at: clock.now) == false)
        #expect(try doses().isEmpty)
        #expect(try links().isEmpty)
    }

    @Test func switchingOffEndsAnOccurrenceForGood() throws {
        let evening = try addEvening()
        clock.now = at(20).instant
        try change(evening.schedule) { $0.isOn = false }
        #expect(try outstanding(evening.schedule) == nil)
        clock.now = at(20, 1).instant
        try change(evening.schedule) { $0.isOn = true }
        #expect(try outstanding(evening.schedule) == nil)
        #expect(try store.log(evening, at: clock.now) == false)
        #expect(try doses().isEmpty)
    }

    @Test func deletingADoseEndsItsOccurrenceAndKeepsWhatWasLogged() throws {
        let evening = try addEvening()
        clock.now = at(19, 40).instant
        #expect(try store.log(evening, at: clock.now))
        let (events, linked) = (try doses(), try links())
        clock.now = at(20, day: 1).instant
        let second = try #require(try outstanding(evening.schedule))

        store.delete(evening.schedule)

        #expect(try outstanding(evening.schedule) == nil)
        #expect(try store.log(second, at: clock.now) == false)
        #expect(try doses() == events)
        #expect(try links() == linked)
        #expect(linked == [Link(event: events.first?.id, schedule: evening.schedule, due: evening.due)])
    }

    /// Reading the zone at each call is what makes a dose follow the phone (Q33).
    @Test func afterAChangeOfZoneADoseIsLoggedOnTheNewClock() throws {
        let evening = try addEvening()
        clock.now = at(18).instant
        #expect(try outstanding(evening.schedule) == nil)
        clock.zone = try #require(TimeZone(identifier: "Europe/Helsinki"))
        let due = Occurrence(schedule: evening.schedule, due: at(17, 30).instant)
        #expect(try outstanding(evening.schedule) == due)
        #expect(try store.log(due, at: clock.now))
        #expect(try links().map(\.due) == [due.due])
    }

    // MARK: Logging (11.5)

    @Test func loggingWritesOneDoseAtTheInstantItWasChosenAndItsLink() throws {
        let evening = try addEvening()
        // As they stand when it is logged, not when it came due.
        try settings.set(\.basalProduct, to: "Tresiba")
        clock.now = at(20, 14).instant
        try change(evening.schedule) { $0.units = 13 }

        #expect(try store.log(evening, at: clock.now))

        let event = try #require(try doses().first)
        #expect(try doses().count == 1)
        #expect(event.time == clock.now)
        #expect(event.value == 13)
        #expect(event.kind == "basal")
        #expect(event.product == "Tresiba")
        #expect(event.mark == HandEntry.manual)
        #expect(try links() == [Link(event: event.id, schedule: evening.schedule, due: evening.due)])
        #expect(try outstanding(evening.schedule) == nil)
    }

    @Test func aBolusIsLoggedWithTheBolusProduct() throws {
        let evening = try addEvening(units: 4, kind: .bolus)
        clock.now = evening.due
        #expect(try store.log(evening, at: clock.now))
        #expect(try doses().map(\.product) == ["Fiasp"])
        #expect(try doses().map(\.kind) == ["bolus"])
    }

    @Test func anOccurrenceNotOutstandingWritesNothing() throws {
        let evening = try addEvening()
        let unknown = Occurrence(schedule: UUID(), due: evening.due)
        // Not due yet, a minute from the due time, and of no stored dose.
        #expect(try store.log(evening, at: clock.now) == false)
        clock.now = at(20).instant
        #expect(try store.log(Occurrence(schedule: evening.schedule, due: evening.due + 60), at: clock.now) == false)
        #expect(try store.log(unknown, at: clock.now) == false)
        #expect(try doses().isEmpty)

        // Logged once, it is never outstanding again.
        #expect(try store.log(evening, at: clock.now))
        #expect(try store.log(evening, at: clock.now) == false)
        clock.now = at(19, 29, day: 1).instant
        #expect(try outstanding(evening.schedule) == nil)
        #expect(try store.log(evening, at: clock.now) == false)
        #expect(try doses().count == 1)
        #expect(try links().count == 1)
    }

    @Test func aFailedWriteLeavesNothingAndTheOccurrenceOutstanding() throws {
        let evening = try addEvening()
        clock.now = at(20).instant
        try database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse BEFORE INSERT ON insulin_schedule_link BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }
        let before = changes.value

        #expect(throws: DatabaseError.self) { try self.store.log(evening, at: self.clock.now) }

        #expect(try doses().isEmpty)
        #expect(try links().isEmpty)
        #expect(try outstanding(evening.schedule) == evening)
        #expect(changes.value == before)

        try database.write { try $0.execute(sql: "DROP TRIGGER refuse") }
        #expect(try store.log(evening, at: clock.now))
    }

    // MARK: The occurrence shown before it is due (11.5, 11.7, 11.8)

    @Test func theComingOccurrenceIsLoggedFromTwoHoursBefore() throws {
        let evening = try addEvening()
        clock.now = at(17, 29).instant
        #expect(try store.log(evening, at: clock.now) == false)
        #expect(try doses().isEmpty)
        #expect(try links().isEmpty)

        try settings.set(\.basalProduct, to: "Tresiba")
        clock.now = at(17, 30).instant
        #expect(try shown() == evening)
        #expect(try store.log(evening, at: clock.now))

        let event = try #require(try doses().first)
        #expect(try doses().count == 1)
        #expect(event.time == clock.now)
        #expect(event.value == 15)
        #expect(event.kind == "basal")
        #expect(event.product == "Tresiba")
        #expect(try links() == [Link(event: event.id, schedule: evening.schedule, due: evening.due)])
        #expect(try shown() == nil)

        clock.now = evening.due
        #expect(try outstanding(evening.schedule) == nil)
        #expect(try store.log(evening, at: clock.now) == false)
        #expect(try doses().count == 1)
    }

    @Test func aFailedWriteLeavesTheComingOccurrenceToCome() throws {
        let evening = try addEvening()
        clock.now = at(17, 30).instant
        try database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER refuse BEFORE INSERT ON insulin_schedule_link BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }

        #expect(throws: DatabaseError.self) { try self.store.log(evening, at: self.clock.now) }

        #expect(try doses().isEmpty)
        #expect(try links().isEmpty)
        #expect(try shown() == evening)
    }

    // MARK: Dismissing (11.12)

    /// Before it is due and after.
    @Test(arguments: [at(17, 30).instant, at(20).instant])
    func dismissingEndsTheOccurrenceAndWritesNoRecord(now: Date) throws {
        let evening = try addEvening()
        clock.now = now
        #expect(try shown() == evening)
        let (written, announced) = (try database.write { $0.totalChangesCount }, changes.value)

        store.dismiss(evening)

        #expect(try database.write { $0.totalChangesCount } == written)
        #expect(changes.value == announced + 1)
        #expect(try stored(evening.schedule).loggedThrough == evening.due)
        #expect(try shown() == nil)
        let days = ReminderPlan.make(schedules: store.all(), interval: 30, repeats: 4, now: clock.now, zone: .gmt).map(\.dueDay)
        #expect(days.first == "20270116")
        #expect(!days.contains("20270115"), "no reminder for it (12.1)")
        for later in [evening.due, evening.due + 60, evening.due + 86_399] {
            clock.now = later
            #expect(try outstanding(evening.schedule) == nil)
        }
        clock.now = evening.due + 86_400
        #expect(try outstanding(evening.schedule)?.due == clock.now, "the next day's is due as usual")
    }

    @Test func dismissingAnEarlierOccurrenceDoesNotTakeALaterLogBack() throws {
        let evening = try addEvening()
        clock.now = at(17, 30).instant
        #expect(try store.log(evening, at: clock.now))
        store.dismiss(Occurrence(schedule: evening.schedule, due: evening.due - 86_400))
        #expect(try stored(evening.schedule).loggedThrough == evening.due)
    }

    /// 11.3: the dose is due at its new time today, though a later time of today was dismissed.
    @Test func aDismissedDoseMovedEarlierComesDueToday() throws {
        let evening = try addEvening()
        clock.now = at(18).instant
        store.dismiss(evening)
        try change(evening.schedule) { $0.minuteOfDay = 19 * 60 }

        let moved = Occurrence(schedule: evening.schedule, due: at(19).instant)
        #expect(try shown() == moved)
        let doses = try database.read(store.all(in:))
        #expect(ReminderPlan.make(schedules: doses, interval: 30, repeats: 4, now: clock.now, zone: .gmt).first?.dueDay == "20270115")
        clock.now = moved.due
        #expect(try outstanding(evening.schedule) == moved)
    }

    /// The dose is in, so it is not asked for again until tomorrow.
    @Test func aLoggedDoseMovedEarlierDoesNotComeDueASecondTimeToday() throws {
        let evening = try addEvening()
        clock.now = at(18).instant
        #expect(try store.log(evening, at: clock.now))
        try change(evening.schedule) { $0.minuteOfDay = 19 * 60 }

        #expect(try shown() == nil)
        clock.now = at(19).instant
        #expect(try outstanding(evening.schedule) == nil)
        clock.now = at(19, day: 1).instant
        #expect(try outstanding(evening.schedule)?.due == clock.now)
    }

    /// Units, kind and the switch are not a new time.
    @Test func aDismissedDoseSwitchedOffAndOnStaysDismissed() throws {
        let evening = try addEvening()
        clock.now = at(18).instant
        store.dismiss(evening)
        try change(evening.schedule) { $0.isOn = false }
        try change(evening.schedule) { $0.isOn = true }
        #expect(try shown() == nil)
        clock.now = evening.due
        #expect(try outstanding(evening.schedule) == nil)
    }

    /// The app can stop after the dose is committed and before the schedule is written.
    @Test func aLinkAloneCountsAsLogged() throws {
        let evening = try addEvening()
        clock.now = at(20).instant
        let dose = try database.insert(.insulin, at: clock.now, value: 15, kind: "basal")
        try database.write { db in
            try db.execute(
                sql: "INSERT INTO insulin_schedule_link (event_id, schedule_id, due) VALUES (?, ?, ?)",
                arguments: [dose.id.uuidString, evening.schedule.uuidString, evening.due.milliseconds]
            )
        }

        #expect(try stored(evening.schedule).loggedThrough == nil)
        #expect(try outstanding(evening.schedule) == nil)
        #expect(try store.log(evening, at: clock.now) == false)
        #expect(try doses().count == 1)
        // The next one is due as usual.
        clock.now = at(19, 30, day: 1).instant
        #expect(try outstanding(evening.schedule)?.due == clock.now)
    }

    // MARK: Deleting a dose (11.11, 13.1, 13.2)

    @MainActor
    @Test func deletingTheLoggedDoseRemovesItsLinkAndLeavesTheOccurrenceEnded() async throws {
        let evening = try addEvening()
        clock.now = at(20).instant
        #expect(try store.log(evening, at: clock.now))
        let seq = try #require(try doses().first).seq

        try await database.delete(.rows(events: [seq], readings: []))

        #expect(try doses().isEmpty)
        #expect(try links().isEmpty)
        #expect(try outstanding(evening.schedule) == nil)
        #expect(try store.log(evening, at: clock.now) == false)
    }

    // MARK: Changes and the export

    @Test func theStoreSaysSoAfterEachChangeAndEachLog() throws {
        #expect(store.all().count == 2)
        #expect(changes.value == 0)
        let evening = try addEvening()
        #expect(changes.value == 1)
        try change(evening.schedule) { $0.units = 12 }
        #expect(changes.value == 2)
        clock.now = at(20).instant
        #expect(try store.log(evening, at: clock.now))
        #expect(changes.value == 3)
        #expect(try store.log(evening, at: clock.now) == false)
        #expect(changes.value == 3)
        store.delete(evening.schedule)
        #expect(changes.value == 4)
    }

    /// Instants are whole milliseconds, as everywhere in the export.
    @Test func theDosesAreOneExportRow() throws {
        let evening = try addEvening()
        clock.now = at(20).instant
        #expect(try store.log(evening, at: clock.now))

        let rows = store.exportSettings()

        #expect(rows.map(\.owner) == ["dosing"])
        #expect(rows.map(\.key) == ["dosing.schedules"])
        #expect(rows.first?.value == defaults.string(forKey: "dosing.schedules"))
        let value = try #require(try JSONSerialization.jsonObject(with: Data(rows[0].value.utf8)) as? [[String: Any]])
        #expect(value.count == 3)
        #expect(value[2]["minuteOfDay"] as? Int == 1170)
        #expect(value[2]["kind"] as? String == "basal")
        #expect(value[2]["effectiveFrom"] as? Int64 == base.milliseconds)
        #expect(value[2]["loggedThrough"] as? Int64 == evening.due.milliseconds)
    }

    /// Before the page is first opened, the seeds are what is in force.
    @Test func theExportHoldsTheSeedsWhereNothingWasStored() throws {
        let value = store.exportSettings()[0].value
        #expect(try DoseJSON.decode([ScheduledDose].self, from: value) == store.all())
    }

    // MARK: Properties (11.4, 11.5, 13.2)

    /// Random sequences of switch, retime, log, delete a dose and pass time. An occurrence that was
    /// outstanding and stopped, logged or not, is never outstanding again, and `log` on anything
    /// but the one outstanding or the one shown writes nothing.
    @Test(arguments: [41, 42, 43, 44] as [UInt64])
    func anOccurrenceThatEndedNeverReturns(seed: UInt64) throws {
        var generator = Seeded(seed)
        func whole(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &generator) }
        var ended: Set<Occurrence> = []
        var open: [UUID: Occurrence] = [:]
        var logged: Set<Occurrence> = []
        var written = 0

        for _ in 0..<400 {
            let dose = try #require(store.all().randomElement(using: &generator))
            switch whole(0...9) {
            case 0...1:
                try change(dose.id) { $0.isOn.toggle() }
            case 2:
                // Beside the present, where a new time is most likely to matter.
                let now = LocalInstant(clock.now, in: .gmt).minuteOfDay
                try change(dose.id) { $0.minuteOfDay = (now + whole(-90...90) + 1440) % 1440 }
            case 3...4:
                if let occurrence = try outstanding(dose.id) {
                    #expect(try store.log(occurrence, at: clock.now))
                    logged.insert(occurrence)
                    written += 1
                }
            case 5:
                if let event = try doses().randomElement(using: &generator) {
                    try database.write { try $0.execute(sql: "DELETE FROM event WHERE seq = ?", arguments: [event.seq]) }
                    written -= 1
                }
            default:
                clock.now += Double(whole(1...600)) * 60 + Double(whole(0...59_999)) / 1000
            }

            for dose in store.all() {
                let now = try outstanding(dose.id)
                if let was = open[dose.id], was != now { ended.insert(was) }
                open[dose.id] = now
                if let now {
                    #expect(!ended.contains(now))
                    #expect(!logged.contains(now))
                }
                // Every other occurrence of this dose but one that is shown: those seen before, the latest and the next.
                let latest = ScheduleClock.latestDue(atOrBefore: clock.now, minuteOfDay: dose.minuteOfDay, zone: .gmt)
                let next = ScheduleClock.nextDue(after: clock.now, minuteOfDay: dose.minuteOfDay, zone: .gmt)
                let others = ended.union([latest, next].map { Occurrence(schedule: dose.id, due: $0) }).subtracting([now, try shown()].compactMap(\.self))
                for other in others.shuffled(using: &generator).prefix(3) {
                    #expect(try store.log(other, at: clock.now) == false)
                }
            }
            #expect(try doses().count == written)
            #expect(try links().count == written)
        }

        // The sequence reached what it is about.
        #expect(logged.count > 5)
        #expect(ended.count > logged.count)
    }
}
