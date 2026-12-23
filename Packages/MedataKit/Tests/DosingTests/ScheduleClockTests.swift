import Foundation
import Testing
@testable import Dosing

/// When a scheduled dose comes due, and which Home shows (dosing 11.3, 11.4, 11.8). The rules that need a store are in
/// `ScheduledDoseStoreTests`.
struct ScheduleClockTests {
    private static let dublin = TimeZone(identifier: "Europe/Dublin")!

    /// `hour:minute` UTC on a day of 2027.
    private func utc(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return try #require(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute)))
    }

    private func latest(_ instant: Date, _ hour: Int, _ minute: Int, in zone: TimeZone = dublin) -> Date {
        ScheduleClock.latestDue(atOrBefore: instant, minuteOfDay: hour * 60 + minute, zone: zone)
    }

    private func next(_ instant: Date, _ hour: Int, _ minute: Int, in zone: TimeZone = dublin) -> Date {
        ScheduleClock.nextDue(after: instant, minuteOfDay: hour * 60 + minute, zone: zone)
    }

    @Test func aDoseIsDueFromItsTimeUntilItNextComesDue() throws {
        let due = try utc(1, 15, 19, 30)
        #expect(latest(due, 19, 30) == due)
        #expect(latest(due - 0.001, 19, 30) == due - 86_400)
        #expect(next(due, 19, 30) == due + 86_400)
        #expect(next(due - 0.001, 19, 30) == due)
    }

    /// The first and the last minute of the day.
    @Test func aTimeBesideMidnightIsOnItsOwnDay() throws {
        let midnight = try utc(1, 15, 0)
        #expect(latest(midnight, 0, 0) == midnight)
        #expect(next(midnight, 0, 0) == midnight + 86_400)
        #expect(latest(midnight, 23, 59) == midnight - 60)
        #expect(next(midnight, 23, 59) == midnight + 86_340)
    }

    /// On 28 March 2027 01:00 becomes 02:00.
    @Test func aDoseKeepsItsLocalTimeWhenTheClockGoesForward() throws {
        #expect(next(try utc(3, 27, 20), 19, 30) == (try utc(3, 28, 18, 30)))
        #expect(latest(try utc(3, 28, 18, 30), 19, 30) == (try utc(3, 28, 18, 30)))
        #expect(latest(try utc(3, 28, 18, 29), 19, 30) == (try utc(3, 27, 19, 30)))
    }

    /// 01:30 is not on that day's clock, so the dose is due when the clock passes it.
    @Test func aTimeTheClockSkipsIsDueAsItIsPassed() throws {
        let due = try utc(3, 28, 1)
        #expect(next(try utc(3, 27, 12), 1, 30) == due)
        #expect(latest(due, 1, 30) == due)
        #expect(latest(due - 0.001, 1, 30) == (try utc(3, 27, 1, 30)))
        #expect(next(due, 1, 30) == (try utc(3, 29, 0, 30)))
    }

    /// On 31 October 2027 02:00 becomes 01:00, so 01:30 comes twice.
    @Test func aTimeTheClockRepeatsIsDueOnceAtTheFirst() throws {
        let due = try utc(10, 31, 0, 30)
        #expect(next(try utc(10, 30, 12), 1, 30) == due)
        #expect(latest(try utc(10, 31, 1, 45), 1, 30) == due)
        #expect(next(due, 1, 30) == (try utc(11, 1, 1, 30)))
        #expect(next(try utc(10, 30, 19), 19, 30) == (try utc(10, 31, 19, 30)))
    }

    /// In any zone, those whose clock changes at midnight included, an instant is between the
    /// latest due and the next, and nothing is due between those two.
    @Test(arguments: ["Europe/Dublin", "America/Havana", "Asia/Beirut", "Australia/Lord_Howe", "Asia/Kolkata", "Pacific/Apia"])
    func everyInstantIsBetweenTwoDueTimesADayApart(name: String) throws {
        let zone = try #require(TimeZone(identifier: name))
        var generator = Seeded(31)
        for _ in 0..<2000 {
            let instant = base + Double(Int.random(in: 0..<365 * 86_400_000, using: &generator)) / 1000
            let minute = Int.random(in: 0...1439, using: &generator)
            let (from, to) = (
                ScheduleClock.latestDue(atOrBefore: instant, minuteOfDay: minute, zone: zone),
                ScheduleClock.nextDue(after: instant, minuteOfDay: minute, zone: zone)
            )
            #expect(from <= instant && instant < to, "\(minute) at \(instant)")
            #expect(22.5 * 3600...25.5 * 3600 ~= to.timeIntervalSince(from), "\(minute) at \(instant)")
            #expect(ScheduleClock.nextDue(after: from, minuteOfDay: minute, zone: zone) == to, "\(minute) at \(instant)")
            #expect(ScheduleClock.latestDue(atOrBefore: to - 0.001, minuteOfDay: minute, zone: zone) == from, "\(minute) at \(instant)")
        }
    }

    // MARK: Outstanding

    /// On since the day before, with nothing logged unless given.
    private func dose(loggedThrough: Date? = nil, from: Date? = at(12, day: -1).instant, isOn: Bool = true) -> ScheduledDose {
        scheduled(19, 30, isOn: isOn, from: from, loggedThrough: loggedThrough)
    }

    @Test func anOccurrenceIsOutstandingFromItsDueTimeUnlessLoggedOrEnded() {
        let due = at(19, 30).instant
        func outstanding(_ dose: ScheduledDose, at now: Date) -> Date? {
            ScheduleClock.outstanding(dose, now: now, zone: .gmt)?.due
        }

        #expect(ScheduleClock.outstanding(dose(), now: due, zone: .gmt) == Occurrence(schedule: dose().id, due: due))
        #expect(outstanding(dose(), at: due + 86_399) == due)
        #expect(outstanding(dose(), at: due + 86_400) == due + 86_400)
        // Logged at its time, or before it (11.9, 11.10).
        #expect(outstanding(dose(loggedThrough: due), at: due + 60) == nil)
        #expect(outstanding(dose(loggedThrough: due - 86_400), at: due + 60) == due)
        // Switched on at its very time, it is first due the day after.
        #expect(outstanding(dose(from: due), at: due + 60) == nil)
        #expect(outstanding(dose(from: due - 0.001), at: due + 60) == due)
        #expect(outstanding(dose(isOn: false), at: due + 60) == nil)
    }

    /// The due time is worked out on the clock of the place the phone is in (Q33).
    @Test func afterAChangeOfZoneTheOccurrenceFollowsTheNewClock() throws {
        let helsinki = try #require(TimeZone(identifier: "Europe/Helsinki"))
        let now = at(18).instant
        #expect(ScheduleClock.outstanding(dose(), now: now, zone: .gmt)?.due == at(19, 30, day: -1).instant)
        // 18:00 UTC is 20:00 there.
        #expect(ScheduleClock.outstanding(dose(), now: now, zone: helsinki)?.due == at(17, 30).instant)
    }

    // MARK: The one Home shows (11.8)

    /// The due time of the occurrence shown at `now`, and the dose it is of, whatever the order of the doses.
    private func shown(_ doses: [ScheduledDose], at now: Date = at(6).instant, zone: TimeZone = .gmt) -> Occurrence? {
        let occurrence = ScheduleClock.shown(doses, now: now, zone: zone)
        #expect(ScheduleClock.shown(doses.reversed(), now: now, zone: zone) == occurrence)
        return occurrence
    }

    @Test func theLatestDueIsShownAndNoEarlierOneOnceItHasEnded() {
        let (early, now) = (scheduled(5, from: at(6, day: -1).instant, id: 301), at(6).instant)
        func late(from: Date = at(6, day: -1).instant, isOn: Bool = true, loggedThrough: Date? = nil) -> ScheduledDose {
            scheduled(5, 30, isOn: isOn, from: from, loggedThrough: loggedThrough, id: 302)
        }
        let (first, second) = (Occurrence(schedule: early.id, due: at(5).instant), Occurrence(schedule: late().id, due: at(5, 30).instant))
        #expect(shown([early, late()]) == second)

        #expect(shown([early, late(loggedThrough: second.due)]) == nil)
        #expect(ScheduleClock.outstanding(early, now: now, zone: .gmt) == first, "its reminders run on")

        // A dose that is off, or was switched on at its very time, has not come due.
        #expect(shown([early, late(isOn: false)]) == first)
        #expect(shown([early, late(from: second.due)]) == first)
    }

    @Test func anOutstandingOccurrenceIsShownBeforeOneToCome() {
        let doses = [scheduled(5, 30, from: at(6, day: -1).instant, id: 302), scheduled(7, from: at(0).instant, id: 301)]
        #expect(shown(doses) == Occurrence(schedule: doses[0].id, due: at(5, 30).instant))
    }

    /// Switched on at midnight, so none is outstanding at 06:00.
    @Test func theNextToComeIsShownFromTwoHoursBefore() {
        func coming(_ hour: Int, _ minute: Int = 0, isOn: Bool = true, loggedThrough: Date? = nil) -> ScheduledDose {
            scheduled(hour, minute, isOn: isOn, from: at(0).instant, loggedThrough: loggedThrough, id: 300 + hour + minute)
        }
        #expect(shown([coming(8)])?.due == at(8).instant)
        #expect(shown([coming(8, 1)]) == nil)
        #expect(shown([coming(7), coming(7, 30)])?.due == at(7).instant)
        let logged = coming(7, loggedThrough: at(7).instant)
        #expect(shown([logged, coming(7, 30)])?.due == at(7, 30).instant)
        #expect(shown([logged]) == nil)
        #expect(shown([coming(7, isOn: false)]) == nil)
    }

    /// Both as the latest due and as the next to come.
    @Test(arguments: [5, 7])
    func ofTwoDueAtOneInstantTheLowerIdentityIsShownThenTheOther(hour: Int) {
        let from = at(hour, day: -1).instant
        let second = scheduled(hour, kind: .bolus, from: from, id: 302)
        #expect(shown([scheduled(hour, from: from, id: 301), second], at: at(6).instant)?.schedule == id(301))
        #expect(shown([scheduled(hour, from: from, loggedThrough: at(hour).instant, id: 301), second])?.schedule == id(302))
    }

    /// Two hours pass between, whatever the clock then reads, and across midnight.
    @Test func theTwoHoursAreThoseThatPass() throws {
        // On 28 March 2027 01:00 becomes 02:00, and on 31 October 02:00 becomes 01:00.
        let (spring, autumn) = (try utc(3, 28, 0), try utc(10, 30, 23))
        #expect(shown([scheduled(3, from: spring - 60)], at: spring, zone: Self.dublin)?.due == spring + 2 * 3600)
        #expect(shown([scheduled(2, from: autumn - 60)], at: autumn, zone: Self.dublin) == nil, "three hours ahead")
        let night = scheduled(0, 30, from: at(12).instant)
        #expect(shown([night], at: at(22, 30).instant)?.due == at(0, 30, day: 1).instant)
        #expect(shown([night], at: at(22, 29).instant) == nil)
        #expect(shown([scheduled(23, 30, from: at(12).instant)], at: at(1, day: 1).instant)?.due == at(23, 30).instant)
    }

    /// A reminder carries the local day its occurrence was due, and is taken back to it. In Santiago
    /// the clock skips midnight on 2027-09-05, so that day starts at 01:00.
    @Test(arguments: ["Europe/Dublin", "America/Santiago", "Pacific/Kiritimati"])
    func aLocalDayNamesOneOccurrence(name: String) throws {
        let zone = try #require(TimeZone(identifier: name))
        for minute in [0, 90, 1439] {
            let dose = scheduled(0, minute)
            var due = ScheduleClock.nextDue(after: base, minuteOfDay: minute, zone: zone)
            for _ in 0..<366 {
                let day = ScheduleClock.day(of: due, zone: zone)
                #expect(ScheduleClock.occurrence(of: dose, on: day, zone: zone) == Occurrence(schedule: dose.id, due: due), "\(day)")
                due = ScheduleClock.nextDue(after: due, minuteOfDay: minute, zone: zone)
            }
        }
        #expect(ScheduleClock.day(of: base, zone: .gmt) == "20270115")
        #expect(ScheduleClock.occurrence(of: scheduled(7, 30), on: "today", zone: zone) == nil)
    }
}
