import Foundation
import Records
import Testing
@testable import Dosing

/// Which reminders are planned for the scheduled doses, and when (dosing 12.1, 12.2, 12.6). The
/// present is 08:00 UTC on 2027-01-15 unless a test says otherwise.
struct ReminderPlanTests {
    private func plan(_ schedules: [ScheduledDose], interval: Int = 30, repeats: Int = 4, now: Date = base, zone: TimeZone = .gmt) -> [PlannedReminder] {
        ReminderPlan.make(schedules: schedules, interval: interval, repeats: repeats, now: now, zone: zone)
    }

    /// `15 19:30`: the day of the month and the time a reminder fires at, on the phone's clock.
    private func times(_ reminders: [PlannedReminder]) -> [String] {
        reminders.map { String(format: "%d %02d:%02d", $0.fire.day ?? 0, $0.fire.hour ?? 0, $0.fire.minute ?? 0) }
    }

    // MARK: How far ahead (12.6)

    /// Every reminder that falls within the days of 12.6 is planned, for each dose, whatever is
    /// outstanding as the plan is made, and the plan is inside the system's limit.
    @Test(arguments: 1...4, 0...12)
    func thePlanCoversItsDaysWithinTheLimit(on: Int, repeats: Int) {
        let day = 24 * 60
        let minutes = [450, 1170, 1171, 5]
        let schedules = minutes.prefix(on).enumerated().map { scheduled($1 / 60, $1 % 60, id: 301 + $0) }
        let days = min(7, 64 / (on * (repeats + 1)))
        #expect(days >= 1)
        let midnight = at(0).instant

        for interval in [5, 30, 240] {
            // Around the due times, and in the middle of each run of reminders.
            for start in [0, 5, 449, 450, 451, 480, 1170, 1200, 1439] {
                let plan = plan(schedules, interval: interval, repeats: repeats, now: midnight + Double(start * 60))
                #expect(plan.count <= 64)
                #expect(Set(plan.map(\.identifier)).count == plan.count)

                for schedule in schedules {
                    // From the occurrence of the day before, which can still have reminders left.
                    let expected = (-1...days).flatMap { index in
                        (0...repeats).filter { $0 * interval < day }.map { index * day + schedule.minuteOfDay + $0 * interval }
                    }.filter { $0 > start && $0 <= start + days * day }
                    let planned = Set(plan.filter { $0.schedule == schedule.id }.map { minute(of: $0, from: midnight) })
                    #expect(planned.isSuperset(of: expected), "every \(interval) minutes from minute \(start)")
                }
            }
        }
    }

    /// When a reminder fires, in minutes after `midnight`, both in UTC.
    private func minute(of reminder: PlannedReminder, from midnight: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: reminder.fire).map { Int($0.timeIntervalSince(midnight) / 60) } ?? .min
    }

    /// A dose that is off takes none of the system's limit from the others.
    @Test func onlyTheDosesThatAreOnShareTheLimit() {
        let on = scheduled(19, 30, id: 301)
        let off = (302...304).map { scheduled(12, isOn: false, id: $0) }
        #expect(plan([on] + off, repeats: 7) == plan([on], repeats: 7))
        #expect(plan([on], repeats: 7).count == 56, "seven days of eight")
        #expect(plan(off).isEmpty)
        #expect(plan([]).isEmpty)
    }

    // MARK: When each fires (12.1, 12.2)

    @Test func aReminderFiresAtTheDueTimeAndAtEachInterval() {
        let evening = plan([scheduled(19, 30)], interval: 45, repeats: 3)
        #expect(times(Array(evening.prefix(5))) == ["15 19:30", "15 20:15", "15 21:00", "15 21:45", "16 19:30"])
        #expect(times(plan([scheduled(19, 30)], repeats: 0)) == (15...21).map { "\($0) 19:30" })
    }

    @Test func remindersStopBeforeTheNextDueTime() {
        // Twelve repeats of four hours would run for two days. The sixth falls on the next due time.
        // Switched on at 08:00, so nothing is left of the evening before.
        let evening = plan([scheduled(19, 30, from: base)], interval: 240, repeats: 12)
        #expect(times(Array(evening.prefix(7))) == ["15 19:30", "15 23:30", "16 03:30", "16 07:30", "16 11:30", "16 15:30", "16 19:30"])
        #expect(evening[6].identifier.hasSuffix(".20270116.0"))
    }

    @Test func thePlanIsInTheOrderItFires() {
        let plan = plan([scheduled(19, 30, id: 301), scheduled(9, 0, id: 302)], repeats: 1)
        #expect(times(Array(plan.prefix(5))) == ["15 09:00", "15 09:30", "15 19:30", "15 20:00", "16 09:00"])
    }

    // MARK: Which occurrences

    /// Due at 07:30, with the reminder of 08:00 falling on the present itself.
    @Test func anOutstandingOccurrenceKeepsItsRemainingReminders() {
        let morning = plan([scheduled(7, 30)])
        #expect(times(Array(morning.prefix(4))) == ["15 08:30", "15 09:00", "15 09:30", "16 07:30"])
        #expect(morning.prefix(3).map { String($0.identifier.suffix(11)) } == [".20270115.2", ".20270115.3", ".20270115.4"])
    }

    @Test func anOccurrenceThatEndedHasNone() {
        let logged = scheduled(7, 30, loggedThrough: at(7, 30).instant)
        #expect(times(plan([logged])).first == "16 07:30")
        // Switched on at 08:00, half an hour after its time.
        let late = scheduled(7, 30, from: base)
        #expect(times(plan([late])).first == "16 07:30")
    }

    /// The days are counted from the first occurrence that is still to come due.
    @Test func anOccurrenceLoggedEarlyHasNone() {
        let evening = scheduled(19, 30, loggedThrough: at(19, 30).instant)
        #expect(times(plan([evening], repeats: 0)) == (16...22).map { "\($0) 19:30" })
    }

    // MARK: What a reminder holds

    @Test func aReminderNamesItsDoseAndTheDayItWasDue() throws {
        let late = scheduled(23, 45, units: 4, kind: .bolus)
        let reminders = plan([late])
        let first = try #require(reminders.first)
        #expect(first.identifier == "dose.\(id(301).uuidString).20270115.0")
        #expect(first.title == "4 U bolus")
        #expect(first.schedule == id(301))
        #expect(first.dueDay == "20270115")
        #expect(first.fire == DateComponents(year: 2027, month: 1, day: 15, hour: 23, minute: 45))
        #expect(first.fire.timeZone == nil)

        // The next fires after midnight and is still the 15th's.
        #expect(reminders[1].identifier == "dose.\(id(301).uuidString).20270115.1")
        #expect(reminders[1].dueDay == "20270115")
        #expect(reminders[1].fire == DateComponents(year: 2027, month: 1, day: 16, hour: 0, minute: 15))
        #expect(plan([scheduled(19, 30)]).first?.title == "15 U basal")
    }

    // MARK: The phone's clock

    @Test func remindersAreOnTheClockOfTheZone() throws {
        let helsinki = try #require(TimeZone(identifier: "Europe/Helsinki"))
        // 08:00 UTC is 10:00 there.
        #expect(times(plan([scheduled(9, 30)], repeats: 1, zone: helsinki)).prefix(2) == ["16 09:30", "16 10:00"])
        #expect(times(plan([scheduled(10, 30)], repeats: 1, zone: helsinki)).prefix(2) == ["15 10:30", "15 11:00"])
    }

    /// The clock goes from 01:00 to 02:00 on 2027-03-28 in Dublin. The interval is time that passes.
    @Test func anIntervalRunsThroughAClockChange() throws {
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        let evening = at(23, day: 71).instant       // 23:00 on the 27th
        let reminders = plan([scheduled(23, 30)], interval: 60, repeats: 3, now: evening, zone: dublin)
        #expect(times(Array(reminders.prefix(5))) == ["27 23:30", "28 00:30", "28 02:30", "28 03:30", "28 23:30"])
    }
}
