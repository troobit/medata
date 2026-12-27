import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import Dosing

/// The card and the lines Home shows for dosing (11.5, 11.7, 11.8, 11.12, 15.2, 15.6). Everything here is in
/// UTC. The clock starts at 20 seconds past 08:00 on 2027-01-15.
@MainActor
final class HomeDosingTests {
    private let suite = "HomeDosingTests-\(UUID())"
    private let database: DosingDatabase
    private let clock = TestClock(base + 20)
    private let schedules: ScheduledDoseStore
    private let home: HomeDosing
    /// The lines logged.
    private let lines = Lines()

    private final class Lines: Sendable {
        private let logged = Mutex<[String]>([])
        var all: [String] { logged.withLock { $0 } }
        func add(_ line: String) { logged.withLock { $0.append(line) } }
    }

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        database = try DosingDatabase(zone: .gmt)
        schedules = ScheduledDoseStore(
            storage: database.storage, log: database.log, settings: InsulinSettingsStore(defaults: defaults), defaults: defaults,
            now: { [clock] in clock.now }, zone: { [clock] in clock.zone }
        )
        home = HomeDosing(
            schedules: schedules, lowerBound: 3.9, sleep: { [clock] in try await clock.sleep($0) },
            diagnostics: Log(category: "dosing") { [lines] _, line in lines.add(line) }
        )
        schedules.all().map(\.id).forEach(schedules.delete)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// Runs `body` while Home follows its records, as it does while its page shows.
    private func whileObserving(_ body: () async throws -> Void) async throws {
        let observing = Task { [home] in await home.observe() }
        defer { observing.cancel() }
        try await body()
    }

    /// Adds a dose that has been on since the day before, or since `from`.
    @discardableResult
    private func add(_ hour: Int, _ minute: Int = 0, units: Int = 15, kind: InsulinKind = .basal, from: Date? = nil) throws -> ScheduledDose {
        let dose = ScheduledDose(minuteOfDay: hour * 60 + minute, units: units, kind: kind, isOn: true)
        let now = clock.now
        clock.now = from ?? now - 86_400
        try schedules.add(dose)
        clock.now = now
        return dose
    }

    private func dismissed() throws -> Int {
        try database.rows("low_dismissal").count
    }

    // MARK: The card (11.8)

    @Test func theCardIsTheLatestDueAndNoEarlierOneTakesItsPlace() async throws {
        let morning = try add(7, 30, units: 14)
        try add(19, 30)
        try add(7, 0, units: 4, kind: .bolus)
        #expect(home.card == nil, "nothing is read before it is observed")

        try await whileObserving {
            try await eventually { home.card != nil }
            let shown = Occurrence(schedule: morning.id, due: at(7, 30).instant)
            #expect(home.card == HomeDosing.Card(occurrence: shown, units: 14, kind: .basal, hoursSinceLast: nil))

            try await home.log(shown)
            try await eventually { home.card == nil }
            try await settle()
            #expect(home.card == nil)
        }
        let outstanding = try database.read(schedules.all(in:)).compactMap { ScheduleClock.outstanding($0, now: clock.now, zone: clock.zone)?.due }
        #expect(Set(outstanding) == [at(19, 30, day: -1).instant, at(7, 0).instant], "they are still outstanding")
    }

    @Test func aCardComesUpTwoHoursBeforeItsDoseIsDueWithNothingElseChanged() async throws {
        let dose = try add(10, 1)
        try await home.log(Occurrence(schedule: dose.id, due: at(10, 1, day: -1).instant))
        try await whileObserving {
            try await eventually { clock.sleeps.count == 1 }
            #expect(clock.sleeps == [.seconds(40)], "to the next minute")
            try await settle()
            #expect(home.card == nil)

            clock.pass(to: at(8, 1).instant)

            try await eventually { home.card?.occurrence.due == at(10, 1).instant }
            #expect(home.card?.hoursSinceLast == 0, "logged a minute ago")
        }
    }

    @Test func theCardStaysAsItsDoseComesDue() async throws {
        let dose = try add(8, 1)
        try await home.log(Occurrence(schedule: dose.id, due: at(8, 1, day: -1).instant))
        try await whileObserving {
            try await eventually { home.card?.occurrence.due == at(8, 1).instant }
            try await eventually { clock.sleeps.count == 1 }
            let card = home.card

            clock.pass(to: at(8, 1).instant)

            try await eventually { clock.sleeps.count == 2 }
            try await settle()
            #expect(home.card == card)
        }
    }

    @Test func theCardGivesTheWholeHoursSinceTheLatestDoseOfItsKind() async throws {
        try add(7, 30)
        for (hours, units, kind) in [(20.0, 20.0, "basal"), (16.9, 15, "basal"), (2, 4, "bolus")] {
            try database.insert(.insulin, at: clock.now - hours * 3600, value: units, kind: kind)
        }
        try await whileObserving {
            try await eventually { home.card?.hoursSinceLast == 16 }
            clock.pass(to: clock.now + 0.1 * 3600)
            try await eventually { home.card?.hoursSinceLast == 17 }
        }
    }

    @Test func aDoseMoreThan72HoursAgoIsNotGiven() async throws {
        try add(7, 30)
        try database.insert(.insulin, at: clock.now - 72 * 3600, value: 15, kind: "basal")
        try await whileObserving {
            try await eventually { home.card?.hoursSinceLast == 72 }
            clock.pass(to: clock.now + 1)
            try await eventually { home.card != nil && home.card?.hoursSinceLast == nil }
        }
    }

    // MARK: A dose logged, dismissed or changed (11.4, 11.5, 11.7, 11.12)

    /// Of a dose that is due, and of one still to come.
    @Test(arguments: [(7, 30), (9, 0)])
    func logWritesTheDoseAsOfNowAndTheCardGoes(hour: Int, minute: Int) async throws {
        try add(hour, minute, from: at(8).instant - 3600)
        try await whileObserving {
            try await eventually { home.card?.occurrence.due == at(hour, minute).instant }
            try await home.log(try #require(home.card).occurrence)
            try await eventually { home.card == nil }
        }
        let dose = try #require(try database.read { try self.database.log.latestDose(of: .basal, in: $0) })
        #expect(dose.time == clock.now)
        #expect(dose.value == 15)
    }

    @Test func aDismissedCardGoesWithNothingWritten() async throws {
        try add(7, 30)
        try await whileObserving {
            try await eventually { home.card != nil }
            let written = try database.write { $0.totalChangesCount }
            home.dismiss(try #require(home.card).occurrence)
            try await eventually { home.card == nil }
            #expect(try database.write { $0.totalChangesCount } == written)
            #expect(try database.rows("event").isEmpty)
        }
    }

    @Test func aLogThatFailsLeavesTheCard() async throws {
        try add(7, 30)
        try database.write { try $0.execute(sql: "CREATE TRIGGER refuse BEFORE INSERT ON event BEGIN SELECT RAISE(ABORT, 'refused'); END") }
        try await whileObserving {
            try await eventually { home.card != nil }
            let occurrence = try #require(home.card).occurrence
            let home = home
            await #expect(throws: DatabaseError.self) { try await home.log(occurrence) }
            try await settle()
            #expect(home.card?.occurrence == occurrence)
        }
    }

    /// From Insulin settings or a reminder: Home is told by no one.
    @Test func aChangeToTheScheduledDoseReachesTheCard() async throws {
        var dose = try add(7, 30)
        try await whileObserving {
            try await eventually { home.card?.units == 15 }
            dose.units = 12
            try schedules.update(dose)
            try await eventually { home.card?.units == 12 }
            dose.isOn = false
            try schedules.update(dose)
            try await eventually { home.card == nil }
        }
    }

    // MARK: The line for a low (15.2, 15.6)

    @Test func aLowHasALineUntilFoodIsRecordedForIt() async throws {
        let first = try database.insertReading(at: at(4, 10).instant, value: 3.8)
        try database.insertReading(at: at(4, 20).instant, value: 3.9)
        let last = try database.insertReading(at: at(4, 30).instant, value: 3.1)
        try await whileObserving {
            try await eventually { home.low != nil }
            #expect(home.low == UnansweredLow(firstReading: first.seq, time: first.time, lastReading: last.time))

            try database.insert(.intake, at: at(4, 15).instant, value: 15)
            try await eventually { home.low == nil }
        }
    }

    /// A second low takes the line, and nothing brings the first back (Q59).
    @Test func onlyTheLatestLowHasALine() async throws {
        let first = try database.insertReading(at: at(2, 0).instant, value: 3.2)
        let second = try database.insertReading(at: at(3, 30).instant, value: 3.2)
        try await whileObserving {
            try await eventually { home.low?.firstReading == second.seq }
            await home.dismiss(home.low!)
            try await eventually { home.low == nil }
            try await settle()
            #expect(home.low == nil, "not \(first.seq)")
        }
    }

    /// The second began under half an hour ago, so the first still shows.
    @Test func aLowUnderHalfAnHourOldLeavesTheEarlierLine() async throws {
        let first = try database.insertReading(at: at(2, 0).instant, value: 3.2)
        let second = try database.insertReading(at: at(7, 45).instant, value: 3.2)
        try await whileObserving {
            try await eventually { home.low?.firstReading == first.seq }
            clock.pass(to: at(8, 16).instant)
            try await eventually { home.low?.firstReading == second.seq }
        }
    }

    @Test func aLineGoesWhenItsReadingsAreDeleted() async throws {
        let reading = try database.insertReading(at: at(4, 10).instant, value: 3.2)
        try await whileObserving {
            try await eventually { home.low != nil }
            try await database.delete(.rows(events: [], readings: [reading.seq]))
            try await eventually { home.low == nil }
        }
    }

    @Test func aLineGoesWhenItIsDismissed() async throws {
        try database.insertReading(at: at(4, 10).instant, value: 3.2)
        try await whileObserving {
            try await eventually { home.low != nil }
            await home.dismiss(home.low!)
            try await eventually { home.low == nil }
            #expect(try dismissed() == 1)
        }
    }

    @Test func aLineStaysWhereItsDismissalCannotBeStored() async throws {
        try database.insertReading(at: at(4, 10).instant, value: 3.2)
        try database.write {
            try $0.execute(sql: "CREATE TRIGGER refuse BEFORE INSERT ON low_dismissal BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        try await whileObserving {
            try await eventually { home.low != nil }
            await home.dismiss(home.low!)
            try await settle()
            #expect(home.low != nil)
            #expect(try dismissed() == 0)
        }
        #expect(lines.all.count == 1)
        #expect(lines.all.first?.hasPrefix("event=noeat_failed code=") == true)
    }

    /// Half an hour after it began, with nothing stored since.
    @Test func aLineComesUpWithTheClock() async throws {
        try database.insertReading(at: at(7, 31).instant, value: 3.2)
        try await whileObserving {
            try await eventually { clock.sleeps.count == 1 }
            try await settle()
            #expect(home.low == nil)
            clock.pass(to: at(8, 1).instant)
            try await eventually { home.low != nil }
        }
    }

    /// Its readings reach back 25 hours, so a run that began before the last day is known to have.
    @Test func aLowIsReadFromADayAndAnHourBefore() async throws {
        clock.now = at(8, day: 2).instant
        for (hours, minutes) in [(24.5, 0.0), (24, -20), (23.5, 0)] {
            try database.insertReading(at: clock.now - hours * 3600 + minutes * 60, value: 3.2)
        }
        let shown = try database.insertReading(at: clock.now - 20 * 3600, value: 3.2)
        try await whileObserving {
            try await eventually { home.low != nil }
            #expect(home.low?.firstReading == shown.seq)
        }
    }

    @Test func aChangeOfTheLowerBoundGroupsTheReadingsAgain() async throws {
        let first = try database.insertReading(at: at(4, 10).instant, value: 4.2)
        let second = try database.insertReading(at: at(4, 40).instant, value: 3.6)
        try await whileObserving {
            try await eventually { home.low?.firstReading == second.seq }
            home.lowerBound = 4.5
            #expect(home.low == UnansweredLow(firstReading: first.seq, time: first.time, lastReading: second.time))
            home.lowerBound = 3.6
            #expect(home.low == nil, "the bound itself is in the range")
        }
    }
}
