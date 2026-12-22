import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Dosing

/// The model behind Home's scheduled-dose cards and low lines (dosing 11.8, 15.2, 15.6). The
/// fixture's clock starts at 08:00 on 2027-01-15 in Dublin, which is on UTC that month.
@MainActor
struct HomeDosingTests {
    private let fixture: ScheduleFixture
    private let store: ScheduledDoseStore

    init() throws {
        fixture = try ScheduleFixture()
        store = fixture.makeStore()
        // The two seeds are replaced by what each test adds.
        for seed in store.all() {
            try store.delete(seed.id)
        }
    }

    /// Adds a dose that is on from the fixture's clock.
    @discardableResult
    private func add(_ hour: Int, _ minute: Int, units: Int = 15, kind: InsulinKind = .basal) throws -> ScheduledDose {
        let dose = ScheduledDose(minuteOfDay: hour * 60 + minute, units: units, kind: kind, isOn: true)
        try store.add(dose)
        return dose
    }

    private func insertDose(_ kind: InsulinKind, at time: Date, units: Double = 10) throws {
        try fixture.storage.database.write { db in
            _ = try fixture.log.insert(EventDraft(type: .insulin, time: time, value: units, kind: kind.rawValue), in: db)
        }
    }

    @discardableResult
    private func insertReadings(_ readings: [(time: Date, value: Double)], kind: String = "cgm") throws -> [Reading] {
        try fixture.storage.database.write { db in
            try fixture.log.insert(readings.map { ReadingDraft(time: $0.time, value: $0.value, kind: kind, mark: "sensor") }, in: db)
        }
    }

    private func insertFood(_ type: EventType, at time: Date, grams: Double) throws {
        try fixture.storage.database.write { db in
            _ = try fixture.log.insert(EventDraft(type: type, time: time, value: grams), in: db)
        }
    }

    // MARK: Cards (11.8)

    @Test func thereIsOneCardForEachOutstandingOccurrenceEarliestDueFirst() async throws {
        try add(19, 30, units: 12)
        try add(7, 30)
        try add(13, 0, units: 4, kind: .bolus)
        // The next day at 20:00 all three have come due.
        fixture.clock.value = utc(1, 20)
        let model = HomeDosing(schedules: store)

        try await eventually { model.cards.count == 3 }
        #expect(model.cards.map(\.occurrence.due) == [utc(1, 7, 30), utc(1, 13), utc(1, 19, 30)])
        #expect(model.cards.map(\.title) == ["15 U basal", "4 U bolus", "12 U basal"])
        #expect(model.cards.map(\.dueTime) == ["07:30", "13:00", "19:30"])
        #expect(model.cards.map(\.logLabel) == ["Log 15 U basal", "Log 4 U bolus", "Log 12 U basal"])
    }

    @Test func hoursSinceLastIsWholeHoursRoundedDownAndNilWithNoDoseOfTheKindIn72Hours() async throws {
        try add(7, 30)
        try add(7, 45, units: 4, kind: .bolus)
        fixture.clock.value = utc(4, 8)
        // A basal dose 16 hours 59 minutes ago, an older one, and a bolus a minute past 72 hours ago.
        try insertDose(.basal, at: utc(3, 15, 1))
        try insertDose(.basal, at: utc(2, 9))
        try insertDose(.bolus, at: utc(1, 7, 59))
        let model = HomeDosing(schedules: store)

        try await eventually { model.cards.count == 2 }
        #expect(model.cards.map(\.hoursSinceLast) == [16, nil])
        #expect(model.cards.map(\.lastLine) == ["last basal 16 h ago", nil])

        // A bolus exactly 72 hours ago counts.
        try insertDose(.bolus, at: utc(1, 8))
        try await eventually { model.cards.last?.hoursSinceLast == 72 }
    }

    @Test func aCardAppearsAtItsDueInstantWithNoOtherChange() async throws {
        try add(9, 0)
        let model = HomeDosing(schedules: store)
        fixture.clock.value = utc(0, 9) - 1
        model.tick()
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.cards.isEmpty)

        fixture.clock.value = utc(0, 9)
        model.tick()

        try await eventually { model.cards.map(\.occurrence.due) == [utc(0, 9)] }
    }

    @Test func theNextEvaluationIsTheNextMinuteOrAnEarlierDueInstant() {
        let now = utc(0, 8) + 20
        #expect(HomeDosing.nextEvaluation(after: now, schedules: [], zone: dublin) == utc(0, 8, 1))
        #expect(HomeDosing.nextEvaluation(after: now, schedules: [schedule(1, 9, 0)], zone: dublin) == utc(0, 8, 1))
        // A zone a half minute off the whole minute puts a due instant before the minute turns.
        let odd = TimeZone(secondsFromGMT: 30) ?? .gmt
        #expect(HomeDosing.nextEvaluation(after: now, schedules: [schedule(1, 8, 1)], zone: odd) == utc(0, 8) + 30)
        #expect(HomeDosing.nextEvaluation(after: now, schedules: [schedule(1, 8, 1, isOn: false)], zone: odd) == utc(0, 8, 1))
    }

    @Test func loggingAnOccurrenceWritesTheDoseAndRemovesItsCard() async throws {
        let dose = try add(7, 30)
        fixture.clock.value = utc(1, 8)
        let model = HomeDosing(schedules: store)
        try await eventually { model.cards.count == 1 }

        try await model.log(Occurrence(schedule: dose.id, due: utc(1, 7, 30)))

        try await eventually { model.cards.isEmpty }
        let doses = try fixture.doses()
        #expect(doses.map(\.time) == [utc(1, 8)], "timed when it was logged, not when it was due")
        #expect(doses.map(\.value) == [15])
        #expect(try fixture.links().map(\.due) == [utc(1, 7, 30)])
    }

    @Test func aThrowFromLogLeavesTheCard() async throws {
        let dose = try add(7, 30)
        fixture.clock.value = utc(1, 8)
        try await fixture.storage.database.write { db in
            try db.execute(sql: "CREATE TRIGGER forced BEFORE INSERT ON insulin_schedule_link BEGIN SELECT RAISE(ABORT, 'forced'); END")
        }
        let model = HomeDosing(schedules: store)
        try await eventually { model.cards.count == 1 }

        await #expect(throws: (any Error).self) {
            try await model.log(Occurrence(schedule: dose.id, due: utc(1, 7, 30)))
        }

        try await Task.sleep(for: .milliseconds(100))
        #expect(model.cards.count == 1)
        #expect(try fixture.doses().isEmpty)
    }

    @Test func aChangeOfAScheduleReachesTheCardsWithNoTick() async throws {
        var dose = try add(7, 30)
        fixture.clock.value = utc(1, 8)
        let model = HomeDosing(schedules: store)
        try await eventually { model.cards.map(\.title) == ["15 U basal"] }

        dose.units = 18
        try store.update(dose)
        try await eventually { model.cards.map(\.title) == ["18 U basal"] }

        try store.delete(dose.id)
        try await eventually { model.cards.isEmpty }
    }

    // MARK: Lows (15.2, 15.6)

    @Test func lowsAreLoadedFrom25HoursBeforeNowBelowTheLowerBoundAndAChangeOfBoundRegroupsThem() async throws {
        let now = fixture.clock.value
        try insertReadings([
            // Before the loaded period: never a low.
            (now - 26 * 3600, 3.0),
            // Three hours ago: 3.5, then 3.95 ten minutes on, then 3.5 again fifty minutes after the first.
            (now - 180 * 60, 3.5), (now - 170 * 60, 3.95), (now - 130 * 60, 3.5),
            // In range under either bound.
            (now - 100 * 60, 5.0),
        ])
        try insertReadings([(now - 60 * 60, 3.8)], kind: "bgl")
        let model = HomeDosing(schedules: store)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.lows.isEmpty, "no bound, no lows")

        model.lowerBound = 3.9
        try await eventually { model.lows.count == 2 }
        #expect(model.lows.map(\.time) == [now - 60 * 60, now - 180 * 60], "latest first; a `bgl` reading counts")
        #expect(model.lows.last?.lastReading == now - 130 * 60)

        // Under 3.6 the `bgl` reading of 3.8 is no longer low, and its low is gone.
        model.lowerBound = 3.6
        try await eventually { model.lows.map(\.time) == [now - 180 * 60] }
        #expect(model.lows.first?.lastReading == now - 130 * 60)

        // Under 6.0 every reading of the period is low and less than an hour from the next: one low.
        model.lowerBound = 6.0
        try await eventually { model.lows.map(\.lastReading) == [now - 60 * 60] }
        #expect(model.lows.first?.time == now - 180 * 60)
    }

    @Test func theLineGoesWhenAnIntakeAnswersTheLowWithNoCallFromThePage() async throws {
        let now = fixture.clock.value
        try insertReadings([(now - 90 * 60, 3.2), (now - 80 * 60, 3.4)])
        let model = HomeDosing(schedules: store)
        model.lowerBound = 3.9
        try await eventually { model.lows.count == 1 }
        #expect(HomeDosing.line(for: model.lows[0], zone: dublin) == "low at 06:30 · add what you had")

        // An intake of 0 g answers nothing.
        try insertFood(.intake, at: now - 85 * 60, grams: 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.lows.count == 1)

        try insertFood(.intake, at: now - 90 * 60, grams: 15)
        try await eventually { model.lows.isEmpty }
    }

    @Test func theLineGoesWhenItsReadingsAreDeleted() async throws {
        let now = fixture.clock.value
        let stored = try insertReadings([(now - 90 * 60, 3.2), (now - 80 * 60, 3.4)])
        let model = HomeDosing(schedules: store)
        model.lowerBound = 3.9
        try await eventually { model.lows.count == 1 }

        try await fixture.deletion.delete(.rows(events: [], readings: Set(stored.map(\.seq))))

        try await eventually { model.lows.isEmpty }
    }

    @Test func noeatRemovesTheLineAndANewModelStillHasNone() async throws {
        let now = fixture.clock.value
        try insertReadings([(now - 90 * 60, 3.2)])
        let model = HomeDosing(schedules: store)
        model.lowerBound = 3.9
        try await eventually { model.lows.count == 1 }

        try await model.dismiss(model.lows[0])

        try await eventually { model.lows.isEmpty }
        let relaunched = HomeDosing(schedules: fixture.makeStore())
        relaunched.lowerBound = 3.9
        try await Task.sleep(for: .milliseconds(100))
        #expect(relaunched.lows.isEmpty)
    }

    @Test func aLowAppearsThirtyMinutesAfterItsTimeAtTheTick() async throws {
        let now = fixture.clock.value
        try insertReadings([(now - 29 * 60, 3.2)])
        let model = HomeDosing(schedules: store)
        model.lowerBound = 3.9
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.lows.isEmpty)

        fixture.clock.value = now + 60
        model.tick()

        try await eventually { model.lows.count == 1 }
    }
}
