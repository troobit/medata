import Foundation
@testable import Records
import Testing

/// Days, weeks and months as the Graph steps through them (records 1.6, 11.10). Times are local
/// to `Europe/Dublin`, whose clocks go forward on 28 March 2027 and back on 31 October 2027.
struct PeriodTests {
    private let calendar: Calendar
    private let hour = 3600.0

    init() throws {
        calendar = .medata(zone: try #require(TimeZone(identifier: "Europe/Dublin")))
    }

    /// A local time in Dublin.
    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    private func period(_ range: Period.Range, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) throws -> Period {
        Period(range, containing: try at(year, month, day, hour), calendar: calendar)
    }

    // MARK: Intervals (1.6)

    @Test func aDayRunsFromLocalMidnightToTheNext() throws {
        let day = try period(.day, 2027, 1, 15, 23)
        #expect(day.interval.start == (try at(2027, 1, 15)))
        #expect(day.interval.end == (try at(2027, 1, 16)))
        #expect(day.interval.duration == 24 * hour)
    }

    @Test func theDayTheClocksGoForwardIs23HoursAndTheDayTheyGoBackIs25() throws {
        let spring = try period(.day, 2027, 3, 28)
        #expect(spring.interval.start == (try at(2027, 3, 28)))
        #expect(spring.interval.end == (try at(2027, 3, 29)))
        #expect(spring.interval.duration == 23 * hour)

        let autumn = try period(.day, 2027, 10, 31)
        #expect(autumn.interval.start == (try at(2027, 10, 31)))
        #expect(autumn.interval.end == (try at(2027, 11, 1)))
        #expect(autumn.interval.duration == 25 * hour)
    }

    @Test func aWeekRunsFromMondayAndIsAnHourShortOrLongAcrossAClockChange() throws {
        // 28 March 2027 is a Sunday: its week began on Monday the 22nd.
        let spring = try period(.week, 2027, 3, 28)
        #expect(spring.interval.start == (try at(2027, 3, 22)))
        #expect(spring.interval.end == (try at(2027, 3, 29)))
        #expect(spring.interval.duration == (7 * 24 - 1) * hour)

        let autumn = try period(.week, 2027, 10, 31)
        #expect(autumn.interval.start == (try at(2027, 10, 25)))
        #expect(autumn.interval.end == (try at(2027, 11, 1)))
        #expect(autumn.interval.duration == (7 * 24 + 1) * hour)
    }

    @Test func aMonthIsTheCalendarMonthAcrossAClockChange() throws {
        let march = try period(.month, 2027, 3, 10)
        #expect(march.interval.start == (try at(2027, 3, 1)))
        #expect(march.interval.end == (try at(2027, 4, 1)))
        #expect(march.interval.duration == (31 * 24 - 1) * hour)

        let october = try period(.month, 2027, 10, 31, 23)
        #expect(october.interval.start == (try at(2027, 10, 1)))
        #expect(october.interval.end == (try at(2027, 11, 1)))
        #expect(october.interval.duration == (31 * 24 + 1) * hour)

        let february = try period(.month, 2028, 2, 29)
        #expect(february.interval.end == (try at(2028, 3, 1)))
    }

    @Test func periodsCrossAYearEnd() throws {
        // 31 December 2026 is a Thursday.
        let week = try period(.week, 2026, 12, 31)
        #expect(week.interval.start == (try at(2026, 12, 28)))
        #expect(week.interval.end == (try at(2027, 1, 4)))
        #expect(try period(.week, 2027, 1, 2) == week)

        let newYearsDay = try period(.day, 2027, 1, 1)
        #expect(newYearsDay.previous == (try period(.day, 2026, 12, 31)))
        #expect(try period(.day, 2026, 12, 31).next == newYearsDay)

        let december = try period(.month, 2026, 12, 15)
        #expect(december.next == (try period(.month, 2027, 1, 1)))
        #expect(december.next.previous == december)
    }

    @Test func aPeriodHoldsItsStartAndNotItsEnd() throws {
        let day = try period(.day, 2027, 1, 15)
        #expect(Period(.day, containing: day.interval.start, calendar: calendar) == day)
        #expect(Period(.day, containing: day.interval.end, calendar: calendar) == day.next)
    }

    // MARK: Monday (1.6)

    /// The calendar is Medata's own, so a week starts on Monday where the device's region would
    /// start it on Sunday.
    @Test func weeksStartOnMondayWithADeviceRegionOfTheUnitedStates() throws {
        var american = Calendar(identifier: .gregorian)
        american.locale = Locale(identifier: "en_US")
        american.timeZone = calendar.timeZone
        // Sunday 17 January 2027.
        let sunday = try at(2027, 1, 17, 12)
        #expect(american.dateInterval(of: .weekOfYear, for: sunday)?.start == (try at(2027, 1, 17)), "the region's own week")

        let week = Period(.week, containing: sunday, calendar: calendar)
        #expect(week.interval.start == (try at(2027, 1, 11)))
        #expect(calendar.component(.weekday, from: week.interval.start) == 2)
        #expect(calendar.firstWeekday == 2)
        #expect(calendar.locale?.identifier == "en_IE")
    }

    // MARK: Stepping (11.10)

    @Test(arguments: Period.Range.allCases)
    func previousAndNextAreInverses(_ range: Period.Range) throws {
        // From before the spring clock change to after the autumn one, and over the year end.
        var period = Period(range, containing: try at(2027, 3, 1, 12), calendar: calendar)
        let last = try at(2028, 1, 20)
        while period.interval.start < last {
            let next = period.next
            #expect(next.interval.start == period.interval.end, "periods meet with no gap")
            #expect(next.previous == period)
            #expect(period.previous.next == period)
            period = next
        }
    }

    @Test func steppingKeepsTheRange() throws {
        let week = try period(.week, 2027, 1, 15)
        #expect(week.next.range == .week)
        #expect(week.previous.interval.duration == 7 * 24 * hour)
    }

    @Test func aPeriodIsCurrentWhileItHoldsThePresentMoment() throws {
        let day = try period(.day, 2027, 1, 15)
        #expect(day.isCurrent(at: day.interval.start))
        #expect(day.isCurrent(at: try at(2027, 1, 15, 23, 59)))
        #expect(!day.isCurrent(at: day.interval.end))
        #expect(!day.isCurrent(at: day.interval.start - 0.001))
        #expect(!day.previous.isCurrent(at: try at(2027, 1, 15, 12)))
        #expect(try period(.month, 2027, 1, 1).isCurrent(at: try at(2027, 1, 31, 23, 59)))
    }

    // MARK: Hours (11.15)

    @Test(arguments: [(Period.Range.threeHours, 3.0), (.sixHours, 6), (.twelveHours, 12)])
    func aPeriodOfHoursEndsAtTheNextWholeFiveMinutes(range: Period.Range, length: Double) throws {
        let period = Period(range, containing: try at(2027, 1, 15, 18, 33) + 20, calendar: calendar)
        #expect(period.interval.end == (try at(2027, 1, 15, 18, 35)))
        #expect(period.interval.duration == length * hour)
        // A moment on a whole 5 minutes is inside, not at the end.
        #expect(Period(range, containing: try at(2027, 1, 15, 18, 35), calendar: calendar).interval.end == (try at(2027, 1, 15, 18, 40)))
    }

    @Test func hoursMeetTheirNeighboursAndKeepTheirLengthOverAClockChange() throws {
        let after = Period(.threeHours, containing: try at(2027, 3, 28, 3, 58), calendar: calendar)
        #expect(after.interval.end == (try at(2027, 3, 28, 4)))
        // The clocks went from 01:00 to 02:00 inside it.
        #expect(after.interval.start == (try at(2027, 3, 28, 0)))
        #expect(after.previous.interval.end == after.interval.start)
        #expect(after.next.interval.start == after.interval.end)
        #expect(after.next.interval.duration == 3 * hour)
    }

    @Test func marksAreWholeStepsOfTheClock() throws {
        let three = Period(.threeHours, containing: try at(2027, 1, 15, 18, 33), calendar: calendar)
        #expect(three.marks(every: 30) == (try [(16, 0), (16, 30), (17, 0), (17, 30), (18, 0), (18, 30)].map { try at(2027, 1, 15, $0.0, $0.1) }))
        // Over midnight, and in a night that has no 01:00.
        let twelve = Period(.twelveHours, containing: try at(2027, 3, 28, 6, 58), calendar: calendar)
        #expect(twelve.marks(every: 120) == (try [at(2027, 3, 27, 18), at(2027, 3, 27, 20), at(2027, 3, 27, 22), at(2027, 3, 28, 0), at(2027, 3, 28, 2), at(2027, 3, 28, 4), at(2027, 3, 28, 6)]))
    }
}
