import Foundation
import Records
import Testing
@testable import Dosing

/// The due instants of a time of day and whether an occurrence is outstanding (dosing design,
/// Scheduled doses).
struct ScheduleClockTests {
    private let halfSeven = 7 * 60 + 30
    private let halfOne = 90

    private func date(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601)
    }

    // MARK: Due instants

    @Test
    func theLatestDueIsTodaysOnceItsTimeHasComeAndYesterdaysBefore() {
        #expect(ScheduleClock.latestDue(atOrBefore: utc(0, 7, 30), minuteOfDay: halfSeven, zone: dublin) == utc(0, 7, 30))
        #expect(ScheduleClock.latestDue(atOrBefore: utc(0, 7, 30) - 0.001, minuteOfDay: halfSeven, zone: dublin) == utc(-1, 7, 30))
        #expect(ScheduleClock.latestDue(atOrBefore: utc(0, 23, 59), minuteOfDay: halfSeven, zone: dublin) == utc(0, 7, 30))
    }

    @Test
    func theNextDueIsStrictlyAfterTheInstant() {
        #expect(ScheduleClock.nextDue(after: utc(0, 7, 30) - 0.001, minuteOfDay: halfSeven, zone: dublin) == utc(0, 7, 30))
        #expect(ScheduleClock.nextDue(after: utc(0, 7, 30), minuteOfDay: halfSeven, zone: dublin) == utc(1, 7, 30))
        #expect(ScheduleClock.nextDue(after: utc(0, 8), minuteOfDay: halfSeven, zone: dublin) == utc(1, 7, 30))
    }

    @Test
    func theDueInstantIsInTheZonePassedIn() {
        let offset = TimeZone(secondsFromGMT: 330 * 60) ?? .gmt
        #expect(ScheduleClock.latestDue(atOrBefore: utc(0, 8), minuteOfDay: halfSeven, zone: offset) == utc(0, 2))
    }

    /// Dublin's clock goes from 01:00 to 02:00 on 2027-03-28, so that day has no 01:30.
    @Test
    func onTheDayTheClockGoesForwardASkippedTimeIsDueAnHourOnAndEveryOtherAtItsLocalTime() throws {
        let before = try date("2027-03-27T01:30:00Z"), onTheDay = try date("2027-03-28T01:30:00Z")
        let after = try date("2027-03-29T00:30:00Z")
        #expect(ScheduleClock.nextDue(after: before, minuteOfDay: halfOne, zone: dublin) == onTheDay)
        #expect(ScheduleClock.latestDue(atOrBefore: onTheDay - 1, minuteOfDay: halfOne, zone: dublin) == before)
        #expect(ScheduleClock.latestDue(atOrBefore: onTheDay, minuteOfDay: halfOne, zone: dublin) == onTheDay)
        #expect(ScheduleClock.nextDue(after: onTheDay, minuteOfDay: halfOne, zone: dublin) == after)

        // 07:30 is 23 hours after the day before's.
        let morning = try date("2027-03-28T06:30:00Z")
        #expect(ScheduleClock.nextDue(after: try date("2027-03-27T07:30:00Z"), minuteOfDay: halfSeven, zone: dublin) == morning)
        #expect(ScheduleClock.latestDue(atOrBefore: try date("2027-03-28T12:00:00Z"), minuteOfDay: halfSeven, zone: dublin) == morning)
    }

    /// Dublin's clock goes from 02:00 back to 01:00 on 2027-10-31, so that day has 01:30 twice.
    @Test
    func onTheDayTheClockGoesBackARepeatedTimeIsDueOnceTheFirstTime() throws {
        let before = try date("2027-10-30T00:30:00Z"), first = try date("2027-10-31T00:30:00Z")
        let second = try date("2027-10-31T01:30:00Z"), after = try date("2027-11-01T01:30:00Z")
        #expect(ScheduleClock.nextDue(after: before, minuteOfDay: halfOne, zone: dublin) == first)
        #expect(ScheduleClock.latestDue(atOrBefore: second, minuteOfDay: halfOne, zone: dublin) == first)
        #expect(ScheduleClock.nextDue(after: first, minuteOfDay: halfOne, zone: dublin) == after)
        #expect(ScheduleClock.nextDue(after: second, minuteOfDay: halfOne, zone: dublin) == after)

        // 07:30 is 25 hours after the day before's.
        let morning = try date("2027-10-31T07:30:00Z")
        #expect(ScheduleClock.nextDue(after: try date("2027-10-30T06:30:00Z"), minuteOfDay: halfSeven, zone: dublin) == morning)
    }

    // MARK: Outstanding

    @Test
    func anOccurrenceIsOutstandingFromItsDueTime() {
        let dose = schedule()
        #expect(ScheduleClock.outstanding(dose, now: utc(0, 7, 30) - 0.001, zone: dublin) == nil)
        #expect(ScheduleClock.outstanding(dose, now: utc(0, 7, 30), zone: dublin) == Occurrence(schedule: dose.id, due: utc(0, 7, 30)))
        #expect(ScheduleClock.outstanding(dose, now: utc(1, 7, 29), zone: dublin) == Occurrence(schedule: dose.id, due: utc(0, 7, 30)))
    }

    @Test
    func aScheduleThatIsOffHasNone() {
        #expect(ScheduleClock.outstanding(schedule(isOn: false), now: utc(0, 8), zone: dublin) == nil)
    }

    /// The first due is the next such time after it took effect, so one switched on at its own
    /// minute waits a day (11.3).
    @Test
    func theDueInstantMustBeAfterTheScheduleTookEffect() {
        #expect(ScheduleClock.outstanding(schedule(from: utc(0, 7, 30)), now: utc(0, 8), zone: dublin) == nil)
        #expect(ScheduleClock.outstanding(schedule(from: utc(0, 7, 30) - 0.001), now: utc(0, 8), zone: dublin) != nil)
        #expect(ScheduleClock.outstanding(schedule(from: nil), now: utc(0, 8), zone: dublin) == nil)
    }

    @Test
    func aLoggedOccurrenceIsNotOutstandingAndTheNextOneIs() {
        let dose = schedule(logged: utc(0, 7, 30))
        #expect(ScheduleClock.outstanding(dose, now: utc(0, 8), zone: dublin) == nil)
        #expect(ScheduleClock.outstanding(dose, now: utc(1, 7, 30), zone: dublin) == Occurrence(schedule: dose.id, due: utc(1, 7, 30)))
    }

    /// Logged before its due time, it never becomes outstanding (11.4).
    @Test
    func anOccurrenceLoggedEarlyNeverBecomesOutstanding() {
        let dose = schedule(logged: utc(1, 7, 30))
        for minute in stride(from: 0, through: 24 * 60 - 1, by: 30) {
            #expect(ScheduleClock.outstanding(dose, now: utc(1, 7, 30) + Double(minute) * 60, zone: dublin) == nil)
        }
        #expect(ScheduleClock.outstanding(dose, now: utc(2, 7, 30), zone: dublin) != nil)
    }

    /// Nothing detects a zone change: the occurrence is the one on the local clock now (Q33).
    @Test
    func afterAZoneChangeTheOccurrenceFollowsTheNewLocalClock() throws {
        let dose = schedule(from: utc(-2, 0))
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        // 08:00 in Dublin is 03:00 in New York, where today's 07:30 has not come.
        #expect(ScheduleClock.outstanding(dose, now: utc(0, 8), zone: dublin)?.due == utc(0, 7, 30))
        #expect(ScheduleClock.outstanding(dose, now: utc(0, 8), zone: newYork)?.due == utc(-1, 12, 30))
        #expect(ScheduleClock.outstanding(dose, now: utc(0, 12, 30), zone: newYork)?.due == utc(0, 12, 30))
    }
}
