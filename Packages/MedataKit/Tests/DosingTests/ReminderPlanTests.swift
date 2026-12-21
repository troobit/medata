import Foundation
import Records
import Testing
@testable import Dosing

/// Which reminders are planned (requirements 12.1, 12.2, 12.6, 12.7). Times are in Dublin, which
/// is on UTC in January 2027; `utc(day, hour, minute)` counts from 2027-01-15.
struct ReminderPlanTests {
    private func plan(_ schedules: [ScheduledDose], interval: Int = 30, repeats: Int = 4, now: Date) -> [PlannedReminder] {
        ReminderPlan.make(schedules: schedules, interval: interval, repeats: repeats, now: now, zone: dublin)
    }

    private func identifier(_ number: Int, _ day: String, _ repeatNumber: Int) -> String {
        "dose.\(id(number).uuidString).\(day).\(repeatNumber)"
    }

    /// The instant a planned reminder fires at in Dublin.
    private func instant(_ reminder: PlannedReminder) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = dublin
        return try #require(calendar.date(from: reminder.fire))
    }

    // MARK: The limit and the days covered (12.6)

    /// Every reminder that is due within the days of 12.6 is in the plan: for each schedule and
    /// each due instant, `due + k × interval` where that is after now and before the next due
    /// instant. `outstanding` puts the clock at 12:00 the next day, with every schedule's
    /// occurrence outstanding and part of its reminders still to come.
    @Test(arguments: [false, true], [30, 240])
    func thePlanNeverExceeds64AndCoversTheDaysForEverySchedule(outstanding: Bool, interval: Int) throws {
        let now = outstanding ? utc(1, 12) : utc(0, 1)
        for count in 1...4 {
            let schedules = (1...count).map { schedule($0, 6 + $0, 30) }
            for repeats in 0...12 {
                let made = plan(schedules, interval: interval, repeats: repeats, now: now)
                #expect(made.count <= 64)
                #expect(Set(made.map(\.identifier)).count == made.count)

                let days = min(7, 64 / (count * (repeats + 1)))
                let end = now + Double(days) * 86_400
                var expected: Set<String> = []
                for number in 1...count {
                    for day in 0...(days + 1) {
                        let due = utc(day, 6 + number, 30)
                        for repeatNumber in 0...repeats {
                            let fire = due + Double(repeatNumber * interval) * 60
                            guard fire > now, fire <= end, fire < due + 86_400 else { continue }
                            expected.insert(identifier(number, String(format: "202701%02d", 15 + day), repeatNumber))
                        }
                    }
                }
                #expect(!expected.isEmpty)
                #expect(
                    expected.isSubset(of: made.map(\.identifier)),
                    "\(count) schedules, \(repeats) repeats: missing \(expected.subtracting(made.map(\.identifier)).sorted())"
                )
            }
        }
    }

    @Test
    func aPlanOverTheLimitKeepsTheFirst64ByFireTime() throws {
        // Four outstanding occurrences with 21 reminders left today, then 13 for each tomorrow.
        let schedules = [schedule(1, 7, 30), schedule(2, 8), schedule(3, 9), schedule(4, 10)]
        let made = plan(schedules, repeats: 12, now: utc(1, 12))
        #expect(made.count == 64)
        let fires = try made.map(instant)
        #expect(fires == fires.sorted())
        #expect(fires.first == utc(1, 12, 30))
        // The last of the 73 is 10:00 + 12 × 30 minutes tomorrow; the cut ends before it.
        #expect(try #require(fires.last) < utc(2, 16))
    }

    @Test
    func schedulesThatAreOffDoNotCountTowardsTheDays() {
        let made = plan([schedule(1, 7, 30), schedule(2, 19, 30, isOn: false)], repeats: 12, now: utc(0, 1))
        // One schedule on with 13 reminders a day: min(7, ⌊64 ÷ 13⌋) = 4 days.
        #expect(Set(made.map(\.dueDay)) == ["20270115", "20270116", "20270117", "20270118"])
        #expect(made.count == 52)
    }

    // MARK: Which reminders (12.1, 12.2)

    @Test
    func anOccurrenceHasAReminderAtItsDueTimeAndAtEachIntervalAfterIt() throws {
        let made = plan([schedule(1, 7, 30)], interval: 45, repeats: 3, now: utc(0, 1)).filter { $0.dueDay == "20270115" }
        #expect(made.map(\.identifier) == (0...3).map { identifier(1, "20270115", $0) })
        #expect(try made.map(instant) == [utc(0, 7, 30), utc(0, 8, 15), utc(0, 9), utc(0, 9, 45)])
    }

    @Test
    func aRepeatCountOfZeroGivesOneReminderForEachOccurrence() {
        let made = plan([schedule(1, 7, 30)], repeats: 0, now: utc(0, 1))
        #expect(made.count == 7)
        #expect(made.allSatisfy { $0.identifier.hasSuffix(".0") })
    }

    @Test
    func remindersStopBeforeTheNextDueInstant() throws {
        // 240 minutes apart: the sixth repeat would be at 07:30 the next day, the next due instant.
        let made = plan([schedule(1, 7, 30)], interval: 240, repeats: 12, now: utc(0, 1)).filter { $0.dueDay == "20270115" }
        #expect(made.map(\.identifier) == (0...5).map { identifier(1, "20270115", $0) })
        #expect(try instant(#require(made.last)) == utc(1, 3, 30))
    }

    @Test
    func aReminderAtTheInstantOfNowIsNotPlanned() {
        let made = plan([schedule(1, 7, 30)], now: utc(1, 8))
        #expect(made.prefix(3).map(\.identifier) == [2, 3, 4].map { identifier(1, "20270116", $0) })
    }

    // MARK: Which occurrences (12.1, 11.4)

    @Test
    func anOutstandingOccurrenceKeepsItsRemainingReminders() throws {
        let made = plan([schedule(1, 7, 30)], now: utc(1, 8, 10))
        let today = made.filter { $0.dueDay == "20270116" }
        #expect(today.map(\.identifier) == [2, 3, 4].map { identifier(1, "20270116", $0) })
        #expect(try today.map(instant) == [utc(1, 8, 30), utc(1, 9), utc(1, 9, 30)])
    }

    @Test
    func aLoggedOccurrenceHasNoReminders() {
        let made = plan([schedule(1, 7, 30, logged: utc(1, 7, 30))], now: utc(1, 8, 10))
        #expect(!made.contains { $0.dueDay == "20270116" })
        #expect(made.first?.identifier == identifier(1, "20270117", 0))
    }

    @Test
    func anOccurrenceLoggedEarlyHasNoReminders() {
        // Logged at 07:00 for the 07:30 to come.
        let made = plan([schedule(1, 7, 30, logged: utc(1, 7, 30))], now: utc(1, 7))
        #expect(!made.contains { $0.dueDay == "20270116" })
        // The days of 12.6 are counted in occurrences not logged.
        #expect(Set(made.map(\.dueDay)).count == 7)
        #expect(made.first?.identifier == identifier(1, "20270117", 0))
    }

    @Test
    func aScheduleThatIsOffHasNoReminders() {
        #expect(plan([schedule(1, 7, 30, isOn: false)], now: utc(1, 8, 10)).isEmpty)
        #expect(plan([], now: utc(1, 8, 10)).isEmpty)
    }

    @Test
    func aScheduleSwitchedOnAfterTodaysTimeHasNoneForToday() {
        let made = plan([schedule(1, 7, 30, from: utc(1, 8))], now: utc(1, 8, 10))
        #expect(made.first?.identifier == identifier(1, "20270117", 0))
    }

    // MARK: What a reminder holds (12.1, 12.7)

    @Test
    func aReminderIsNamedByItsScheduleDueDayAndRepeat() throws {
        let made = plan([schedule(1, 19, 30, units: 15)], now: utc(0, 1))
        let first = try #require(made.first)
        #expect(first.identifier == "dose.\(id(1).uuidString).20270115.0")
        #expect(first.schedule == id(1))
        #expect(first.dueDay == "20270115")
        #expect(first.title == "15 U basal")
        #expect(plan([schedule(1, 12, units: 4, kind: .bolus)], now: utc(0, 1)).first?.title == "4 U bolus")
    }

    @Test
    func theFireTimeIsTheLocalYearMonthDayHourAndMinuteWithNoZone() throws {
        let made = plan([schedule(1, 19, 30)], now: utc(0, 1))
        let fire = try #require(made.first).fire
        #expect(fire == DateComponents(year: 2027, month: 1, day: 15, hour: 19, minute: 30))
        #expect(fire.timeZone == nil)
        #expect(fire.calendar == nil)
        #expect(fire.second == nil)
    }

    @Test
    func theFireTimeAndDueDayAreInTheZoneGiven() throws {
        // 19:30 in Auckland on 16 January is 06:30 UTC that day.
        let auckland = try #require(TimeZone(identifier: "Pacific/Auckland"))
        let made = ReminderPlan.make(schedules: [schedule(1, 19, 30)], interval: 30, repeats: 0, now: utc(0, 12), zone: auckland)
        let first = try #require(made.first)
        #expect(first.dueDay == "20270116")
        #expect(first.fire == DateComponents(year: 2027, month: 1, day: 16, hour: 19, minute: 30))
    }

    @Test
    func aRepeatPastMidnightKeepsItsOccurrencesDueDay() throws {
        let made = plan([schedule(1, 23, 30)], interval: 60, repeats: 1, now: utc(0, 1))
        let second = try #require(made.dropFirst().first)
        #expect(second.identifier == identifier(1, "20270115", 1))
        #expect(second.fire == DateComponents(year: 2027, month: 1, day: 16, hour: 0, minute: 30))
    }
}
