import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Dosing

/// The scheduled doses and what logging an occurrence writes (requirements section 11; 13.2, 13.3).
/// The fixture's clock starts at 08:00 on 2027-01-15 in Dublin, which is on UTC that month.
@MainActor
struct ScheduledDoseStoreTests {
    private let fixture: ScheduleFixture
    private let store: ScheduledDoseStore

    init() throws {
        fixture = try ScheduleFixture()
        store = fixture.makeStore()
    }

    /// The seeded 07:30 dose, switched on at the fixture's clock.
    private func switchedOn() throws -> ScheduledDose {
        var dose = try #require(store.all().first)
        dose.isOn = true
        try store.update(dose)
        return dose
    }

    /// The seeded 07:30 dose switched on at 08:00, with the clock moved to the next day's 08:00,
    /// where its first occurrence is outstanding.
    private func outstandingDose() throws -> (dose: ScheduledDose, occurrence: Occurrence) {
        let dose = try switchedOn()
        fixture.clock.value = utc(1, 8)
        return (dose, Occurrence(schedule: dose.id, due: utc(1, 7, 30)))
    }

    // MARK: Seeds (11.2)

    @Test
    func withTheKeyAbsentThereAreTwoBasalDosesBothOff() {
        let doses = store.all()
        #expect(doses.map(\.minuteOfDay) == [7 * 60 + 30, 19 * 60 + 30])
        #expect(doses.allSatisfy { $0.units == 15 && $0.kind == .basal && !$0.isOn })
        #expect(doses.map(\.timeText) == ["07:30", "19:30"])
        #expect(Set(doses.map(\.id)).count == 2)
    }

    @Test
    func aDeletedSeedIsAbsentFromANewStore() throws {
        let seeds = store.all()
        try store.delete(seeds[0].id)
        #expect(fixture.makeStore().all() == [seeds[1]])

        try store.delete(seeds[1].id)
        #expect(fixture.makeStore().all().isEmpty)
    }

    // MARK: Adding and changing (11.1)

    @Test
    func addThrowsAtAFifthDose() throws {
        try store.add(ScheduledDose(minuteOfDay: 600, units: 4, kind: .bolus))
        try store.add(ScheduledDose(minuteOfDay: 720, units: 5, kind: .bolus, isOn: true))
        #expect(throws: ScheduledDoseError.full) {
            try store.add(ScheduledDose(minuteOfDay: 780, units: 6, kind: .bolus))
        }
        #expect(store.all().count == 4)
        #expect(store.all().map(\.units) == [15, 15, 4, 5])
        #expect(fixture.makeStore().all() == store.all())
    }

    @Test(arguments: [(0, 600), (61, 600), (15, -1), (15, 1440)])
    func aValueOutsideItsRangeIsRefused(units: Int, minuteOfDay: Int) throws {
        let before = store.all()
        #expect(throws: ScheduledDoseError.outOfRange) {
            try store.add(ScheduledDose(minuteOfDay: minuteOfDay, units: units, kind: .basal))
        }
        var dose = before[0]
        dose.units = units
        dose.minuteOfDay = minuteOfDay
        #expect(throws: ScheduledDoseError.outOfRange) { try store.update(dose) }
        #expect(store.all() == before)
        #expect(fixture.changes.value == 0)
    }

    @Test(arguments: [(1, 0), (60, 1439)])
    func theEdgesOfEachRangeAreStored(units: Int, minuteOfDay: Int) throws {
        try store.add(ScheduledDose(minuteOfDay: minuteOfDay, units: units, kind: .bolus))
        #expect(store.all().last?.units == units)
        #expect(store.all().last?.minuteOfDay == minuteOfDay)
    }

    @Test
    func updatingADoseThatIsNotStoredThrows() {
        #expect(throws: ScheduledDoseError.notFound) {
            try store.update(ScheduledDose(minuteOfDay: 600, units: 4, kind: .bolus))
        }
    }

    @Test
    func theAfterChangeClosureRunsAfterEveryChangeAndEveryLog() throws {
        let (dose, occurrence) = try outstandingDose()
        #expect(fixture.changes.value == 1)
        try store.add(ScheduledDose(minuteOfDay: 600, units: 4, kind: .bolus))
        #expect(fixture.changes.value == 2)
        #expect(try store.log(occurrence, at: fixture.clock.value))
        #expect(fixture.changes.value == 3)
        #expect(try !store.log(occurrence, at: fixture.clock.value))
        #expect(fixture.changes.value == 3)
        try store.delete(dose.id)
        #expect(fixture.changes.value == 4)
    }

    @Test
    func theExportRowHoldsTheStoredDoses() throws {
        let dose = try switchedOn()
        let rows = store.exportSettings()
        #expect(rows.map(\.owner) == ["dosing"])
        #expect(rows.map(\.key) == ["dosing.schedules"])
        let value = try #require(rows.first?.value)
        #expect(value.contains(dose.id.uuidString))
        #expect(value.contains("\"effectiveFrom\":\(Int(utc(0, 8).timeIntervalSince1970 * 1000))"))
    }

    // MARK: The rules table

    /// First due at the next such time after it was switched on (11.3).
    @Test
    func aDoseSwitchedOnIsFirstDueAtItsNextTime() throws {
        let dose = try switchedOn()
        #expect(try fixture.outstanding(store).isEmpty)
        fixture.clock.value = utc(1, 7, 30) - 0.001
        #expect(try fixture.outstanding(store).isEmpty)
        fixture.clock.value = utc(1, 7, 30)
        #expect(try fixture.outstanding(store) == [Occurrence(schedule: dose.id, due: utc(1, 7, 30))])
    }

    /// A dose added switched on is due as one switched on then.
    @Test
    func aDoseAddedSwitchedOnIsFirstDueAtItsNextTime() throws {
        let dose = ScheduledDose(minuteOfDay: 9 * 60, units: 4, kind: .bolus, isOn: true)
        try store.add(dose)
        #expect(try fixture.outstanding(store).isEmpty)
        fixture.clock.value = utc(0, 9)
        #expect(try fixture.outstanding(store) == [Occurrence(schedule: dose.id, due: utc(0, 9))])
    }

    /// First due at the next such time after its time was changed, which ends the occurrence
    /// that was outstanding (11.3, 11.4).
    @Test(arguments: [(7, 45, 2), (9, 0, 1)])
    func aNewTimeEndsTheOccurrenceAndIsFirstDueAtItsNextTime(hour: Int, minute: Int, day: Int) throws {
        var (dose, _) = try outstandingDose()
        dose.minuteOfDay = hour * 60 + minute
        try store.update(dose)
        #expect(try fixture.outstanding(store).isEmpty)

        let due = utc(day, hour, minute)
        fixture.clock.value = due - 0.001
        #expect(try fixture.outstanding(store).isEmpty)
        fixture.clock.value = due
        #expect(try fixture.outstanding(store) == [Occurrence(schedule: dose.id, due: due)])
    }

    /// Ends when the same schedule next comes due; an ended occurrence writes no event (11.4).
    @Test
    func anOccurrenceEndsWhenTheNextComesDueAndWritesNothing() throws {
        let (dose, first) = try outstandingDose()
        #expect(try fixture.outstanding(store) == [first])
        fixture.clock.value = utc(2, 7, 30)
        #expect(try fixture.outstanding(store) == [Occurrence(schedule: dose.id, due: utc(2, 7, 30))])

        #expect(try !store.log(first, at: fixture.clock.value))
        #expect(try fixture.doses().isEmpty)
        #expect(try fixture.links().isEmpty)
    }

    /// Ends on switch-off, and switching on again does not bring it back (11.4).
    @Test
    func switchingOffEndsTheOccurrenceForGood() throws {
        var (dose, occurrence) = try outstandingDose()
        dose.isOn = false
        try store.update(dose)
        #expect(try fixture.outstanding(store).isEmpty)

        dose.isOn = true
        try store.update(dose)
        #expect(try fixture.outstanding(store).isEmpty)
        #expect(try !store.log(occurrence, at: fixture.clock.value))
        #expect(try fixture.doses().isEmpty)
    }

    /// A change of units or kind is not a new time: the occurrence stays.
    @Test
    func changingTheUnitsLeavesTheOccurrenceOutstanding() throws {
        var (dose, occurrence) = try outstandingDose()
        dose.units = 12
        dose.kind = .bolus
        try store.update(dose)
        #expect(try fixture.outstanding(store) == [occurrence])
    }

    @Test
    func severalOutstandingAreEarliestDueFirst() throws {
        let evening = ScheduledDose(minuteOfDay: 19 * 60 + 30, units: 4, kind: .bolus, isOn: true)
        let night = ScheduledDose(minuteOfDay: 3 * 60, units: 4, kind: .bolus, isOn: true)
        try store.add(evening)
        try store.add(night)
        let (morning, occurrence) = try outstandingDose()
        #expect(try fixture.outstanding(store) == [
            Occurrence(schedule: evening.id, due: utc(0, 19, 30)), Occurrence(schedule: night.id, due: utc(1, 3)), occurrence,
        ])
        #expect(morning.id == occurrence.schedule)
    }

    /// The store reads the zone at each call (Q33).
    @Test
    func afterAZoneChangeTheOccurrenceFollowsTheNewLocalClock() throws {
        let (dose, _) = try outstandingDose()
        fixture.zone.value = try #require(TimeZone(identifier: "America/New_York"))
        fixture.clock.value = utc(1, 12, 29)
        #expect(try fixture.outstanding(store) == [Occurrence(schedule: dose.id, due: utc(0, 12, 30))])
        fixture.clock.value = utc(1, 12, 30)
        #expect(try fixture.outstanding(store) == [Occurrence(schedule: dose.id, due: utc(1, 12, 30))])
    }

    // MARK: Log (11.5)

    @Test
    func logWritesOneInsulinEventAtTheInstantPassedInAndOneLinkRow() throws {
        var (dose, occurrence) = try outstandingDose()
        // The units and the product name as they stand when `Log` is chosen.
        dose.units = 12
        try store.update(dose)
        try fixture.settings.set(\.basalProduct, to: "Tresiba")
        let instant = utc(1, 8, 14) + 0.25

        #expect(try store.log(occurrence, at: instant))

        let doses = try fixture.doses()
        #expect(doses.count == 1)
        let event = try #require(doses.first)
        #expect(event.time == instant)
        #expect(event.time != occurrence.due)
        #expect(event.value == 12)
        #expect(event.kind == "basal")
        #expect(event.product == "Tresiba")
        #expect(event.mark == HandEntry.manual)
        #expect(try fixture.links() == [ScheduleFixture.Link(event: event.id, schedule: dose.id, due: occurrence.due)])
    }

    /// Logged, it is never outstanding again, and a second `Log` writes nothing (11.4, 11.5).
    @Test
    func aLoggedOccurrenceIsNeverOutstandingAgain() throws {
        let (dose, occurrence) = try outstandingDose()
        #expect(try store.log(occurrence, at: fixture.clock.value))
        #expect(try fixture.outstanding(store).isEmpty)
        #expect(fixture.makeStore().all().first?.loggedThrough == occurrence.due)
        #expect(fixture.lines.value == ["event=occurrence_logged schedule=\(dose.id.uuidString)"])

        #expect(try !store.log(occurrence, at: fixture.clock.value))
        #expect(fixture.lines.value.count == 1)
        #expect(try fixture.doses().count == 1)
        #expect(try fixture.links().count == 1)

        fixture.clock.value = utc(2, 7, 29)
        #expect(try fixture.outstanding(store).isEmpty)
        fixture.clock.value = utc(2, 7, 30)
        #expect(try fixture.outstanding(store) == [Occurrence(schedule: dose.id, due: utc(2, 7, 30))])
    }

    @Test
    func logOnAnOccurrenceNotOutstandingReturnsFalseAndWritesNothing() throws {
        let (dose, occurrence) = try outstandingDose()
        let notOutstanding = [
            Occurrence(schedule: dose.id, due: utc(0, 7, 30)),
            Occurrence(schedule: dose.id, due: utc(2, 7, 30)),
            Occurrence(schedule: id(99), due: occurrence.due),
            Occurrence(schedule: store.all()[1].id, due: utc(0, 19, 30)),
        ]
        for occurrence in notOutstanding {
            #expect(try !store.log(occurrence, at: fixture.clock.value))
        }
        // Not yet due at the instant passed in.
        #expect(try !store.log(occurrence, at: utc(1, 7, 29)))
        #expect(try fixture.doses().isEmpty)
        #expect(fixture.lines.value.isEmpty)
        #expect(try fixture.links().isEmpty)
        #expect(try fixture.outstanding(store) == [occurrence])
    }

    /// A throw leaves both writes undone and the occurrence outstanding (11.7).
    @Test
    func aFailureInTheTransactionLeavesNoEventAndNoLinkAndTheOccurrenceOutstanding() throws {
        let (_, occurrence) = try outstandingDose()
        let changes = fixture.changes.value
        try fixture.storage.database.write { db in
            try db.execute(sql: """
                CREATE TRIGGER forced_failure BEFORE INSERT ON insulin_schedule_link
                BEGIN SELECT RAISE(ABORT, 'forced'); END
                """)
        }

        #expect(throws: DatabaseError.self) { try store.log(occurrence, at: fixture.clock.value) }

        #expect(try fixture.doses().isEmpty)
        #expect(try fixture.links().isEmpty)
        #expect(try fixture.outstanding(store) == [occurrence])
        #expect(store.all().first?.loggedThrough == nil)
        #expect(fixture.changes.value == changes)

        try fixture.storage.database.write { try $0.execute(sql: "DROP TRIGGER forced_failure") }
        #expect(try store.log(occurrence, at: fixture.clock.value))
    }

    /// The app stopped between the commit and the write of `loggedThrough`: the link row alone
    /// marks the occurrence logged.
    @Test
    func aLinkRowHoldingTheDueInstantCountsAsLogged() throws {
        let (_, occurrence) = try outstandingDose()
        let draft = try HandEntry.insulin(units: 15, kind: .basal, product: nil, time: utc(1, 7, 50), now: fixture.clock.value)
        try fixture.storage.database.write { db in
            try store.link(fixture.log.insert(draft, in: db).id, to: occurrence, in: db)
        }
        #expect(store.all().first?.loggedThrough == nil)

        #expect(try fixture.outstanding(store).isEmpty)
        #expect(try !store.log(occurrence, at: fixture.clock.value))
        #expect(try fixture.doses().count == 1)
    }

    /// Logged before its due time, it never becomes outstanding; the one after it does (11.4).
    @Test
    func anOccurrenceLoggedEarlyNeverBecomesOutstanding() throws {
        let dose = try switchedOn()
        let coming = Occurrence(schedule: dose.id, due: utc(1, 7, 30))
        try store.markLogged(coming)

        for minute in stride(from: 0, to: 24 * 60, by: 15) {
            fixture.clock.value = coming.due + Double(minute) * 60
            #expect(try fixture.outstanding(store).isEmpty)
        }
        #expect(try !store.log(coming, at: utc(1, 8)))
        #expect(try fixture.doses().isEmpty)
        fixture.clock.value = utc(2, 7, 30)
        #expect(try fixture.outstanding(store) == [Occurrence(schedule: dose.id, due: utc(2, 7, 30))])
    }

    @Test
    func nothingLowersLoggedThrough() throws {
        let dose = try switchedOn()
        try store.markLogged(Occurrence(schedule: dose.id, due: utc(2, 7, 30)))
        try store.markLogged(Occurrence(schedule: dose.id, due: utc(1, 7, 30)))
        #expect(store.all().first?.loggedThrough == utc(2, 7, 30))
    }

    // MARK: Deletion (11.11, 13.2, 13.3)

    /// The link goes with the dose and the occurrence stays ended.
    @Test
    func deletingTheLoggedDoseRemovesTheLinkAndLeavesTheOccurrenceEnded() async throws {
        let (_, occurrence) = try outstandingDose()
        #expect(try store.log(occurrence, at: fixture.clock.value))
        let event = try #require(try fixture.doses().first)

        try await fixture.delete(event)

        #expect(try fixture.doses().isEmpty)
        #expect(try fixture.links().isEmpty)
        #expect(try fixture.outstanding(store).isEmpty)
        #expect(try !store.log(occurrence, at: fixture.clock.value))
        #expect(try fixture.doses().isEmpty)
    }

    /// The schedule's occurrence ends; the doses logged from it stay with their due times.
    @Test
    func deletingTheScheduleEndsItsOccurrenceAndLeavesTheLoggedDosesAndTheirLinks() throws {
        let (dose, first) = try outstandingDose()
        #expect(try store.log(first, at: fixture.clock.value))
        fixture.clock.value = utc(2, 8)
        let second = Occurrence(schedule: dose.id, due: utc(2, 7, 30))
        #expect(try fixture.outstanding(store) == [second])
        let doses = try fixture.doses(), links = try fixture.links()

        try store.delete(dose.id)

        #expect(try fixture.outstanding(store).isEmpty)
        #expect(try !store.log(second, at: fixture.clock.value))
        #expect(try fixture.doses() == doses)
        #expect(try fixture.links() == links)
        #expect(links.map(\.due) == [first.due])
        #expect(links.map(\.schedule) == [dose.id])
    }

    // MARK: Properties (11.4, 11.5, 13.2)

    /// Seeded random sequences of switch, retime, log, delete-dose and clock advance, over the two
    /// seeded doses. After every step: at most one occurrence per schedule is outstanding; a
    /// logged one is never outstanding again; and `log` on one not outstanding writes nothing.
    @Test(arguments: 0..<25 as Range<UInt64>)
    func randomSequencesKeepTheRules(seed: UInt64) async throws {
        var random = SeededRandom(seed: seed)
        var logged: Set<Occurrence> = []
        var seen: Set<Occurrence> = []

        for _ in 0..<120 {
            let doses = store.all()
            let dose = try #require(doses.randomElement(using: &random))
            switch Int.random(in: 0..<10, using: &random) {
            case 0:
                var changed = dose
                changed.isOn.toggle()
                try store.update(changed)
            case 1:
                var changed = dose
                changed.minuteOfDay = Int.random(in: 0..<1440, using: &random)
                try store.update(changed)
            case 2, 3, 4:
                // Any occurrence met so far, or the one coming: it is written only if outstanding.
                let now = fixture.clock.value
                let coming = Occurrence(
                    schedule: dose.id, due: ScheduleClock.nextDue(after: now, minuteOfDay: dose.minuteOfDay, zone: dublin)
                )
                let occurrence = seen.randomElement(using: &random) ?? coming
                let wasOutstanding = try fixture.outstanding(store).contains(occurrence)
                let before = try fixture.doses().count
                let wrote = try store.log(occurrence, at: now)
                #expect(wrote == wasOutstanding)
                #expect(try fixture.doses().count == before + (wasOutstanding ? 1 : 0))
                if wrote { logged.insert(occurrence) }
            case 5:
                if let event = try fixture.doses().randomElement(using: &random) {
                    try await fixture.delete(event)
                }
            default:
                fixture.clock.value += Double(Int.random(in: 1...900, using: &random)) * 60
            }

            let outstanding = try fixture.outstanding(store)
            #expect(Set(outstanding.map(\.schedule)).count == outstanding.count)
            #expect(logged.isDisjoint(with: outstanding))
            #expect(outstanding.allSatisfy { $0.due <= fixture.clock.value })
            seen.formUnion(outstanding)
        }
        #expect(try fixture.links().count <= logged.count)
    }
}
