import Foundation
import Testing
@testable import Records

/// `Period` in `Europe/Dublin`: the Graph's day, week and month (records 1.6, 11.10). Dublin's clocks
/// go forward at 01:00 on 29 March 2026 and back at 02:00 on 25 October 2026.
struct PeriodTests {
    private let calendar: Calendar

    init() throws {
        calendar = .medata(zone: try #require(TimeZone(identifier: "Europe/Dublin")))
    }

    /// Local time in Dublin.
    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    private func interval(_ start: Date, _ end: Date) -> DateInterval {
        DateInterval(start: start, end: end)
    }

    // MARK: Day (1.6)

    @Test func aDayRunsFromLocalMidnightToTheNextAcrossBothClockChanges() throws {
        let spring = Period(.day, containing: try at(2026, 3, 29, 12), calendar: calendar)
        #expect(try spring.interval == interval(at(2026, 3, 29), at(2026, 3, 30)))
        #expect(spring.interval.duration == 23 * 3600)

        let autumn = Period(.day, containing: try at(2026, 10, 25, 12), calendar: calendar)
        #expect(try autumn.interval == interval(at(2026, 10, 25), at(2026, 10, 26)))
        #expect(autumn.interval.duration == 25 * 3600)

        let ordinary = Period(.day, containing: try at(2026, 1, 15, 23, 59), calendar: calendar)
        #expect(ordinary.interval.duration == 24 * 3600)
    }

    @Test func theDayAfterTheLastOfTheYearIsTheFirstOfTheNext() throws {
        let last = Period(.day, containing: try at(2026, 12, 31, 18), calendar: calendar)
        #expect(try last.interval == interval(at(2026, 12, 31), at(2027, 1, 1)))
        #expect(try last.next.interval == interval(at(2027, 1, 1), at(2027, 1, 2)))
    }

    // MARK: Week (1.6)

    /// 29 March and 25 October 2026 are Sundays, so each clock change falls in the last day of its week.
    @Test func aWeekRunsFromMondayToSundayAcrossBothClockChanges() throws {
        let spring = Period(.week, containing: try at(2026, 3, 29, 12), calendar: calendar)
        #expect(try spring.interval == interval(at(2026, 3, 23), at(2026, 3, 30)))
        #expect(spring.interval.duration == 7 * 86400 - 3600)

        let autumn = Period(.week, containing: try at(2026, 10, 19), calendar: calendar)
        #expect(try autumn.interval == interval(at(2026, 10, 19), at(2026, 10, 26)))
        #expect(autumn.interval.duration == 7 * 86400 + 3600)
    }

    @Test func aWeekSpansTheYearEnd() throws {
        // Thursday 31 December 2026.
        let week = Period(.week, containing: try at(2026, 12, 31, 9), calendar: calendar)
        #expect(try week.interval == interval(at(2026, 12, 28), at(2027, 1, 4)))
        #expect(try week.next.interval == interval(at(2027, 1, 4), at(2027, 1, 11)))
    }

    /// A device in the United States starts its weeks on Sunday; the Medata calendar does not read
    /// the device's region, so the Graph's weeks still start on Monday (1.6, records Q9).
    @Test func weeksStartOnMondayWhateverTheDeviceRegion() throws {
        var american = Calendar(identifier: .gregorian)
        american.locale = Locale(identifier: "en_US")
        american.timeZone = calendar.timeZone
        #expect(american.firstWeekday == 1, "the device's own calendar would start on Sunday")

        let medata = Calendar.medata(zone: calendar.timeZone)
        for day in 14 ... 20 {                                       // Monday 14 to Sunday 20 December 2026
            let week = Period(.week, containing: try at(2026, 12, day, 12), calendar: medata)
            #expect(try week.interval == interval(at(2026, 12, 14), at(2026, 12, 21)), "day \(day)")
            #expect(medata.component(.weekday, from: week.interval.start) == 2)
        }
    }

    // MARK: Month (1.6)

    @Test func aMonthIsTheCalendarMonthAcrossBothClockChangesAndTheYearEnd() throws {
        let march = Period(.month, containing: try at(2026, 3, 31, 23), calendar: calendar)
        #expect(try march.interval == interval(at(2026, 3, 1), at(2026, 4, 1)))
        #expect(march.interval.duration == 31 * 86400 - 3600)

        let october = Period(.month, containing: try at(2026, 10, 1), calendar: calendar)
        #expect(october.interval.duration == 31 * 86400 + 3600)

        let february = Period(.month, containing: try at(2026, 2, 14), calendar: calendar)
        #expect(february.interval.duration == 28 * 86400)

        let december = Period(.month, containing: try at(2026, 12, 19), calendar: calendar)
        #expect(try december.interval == interval(at(2026, 12, 1), at(2027, 1, 1)))
        #expect(try december.next.interval == interval(at(2027, 1, 1), at(2027, 2, 1)))
        #expect(try december.next.previous.interval == interval(at(2026, 12, 1), at(2027, 1, 1)))
    }

    // MARK: Stepping (11.10)

    /// Seeded random instants from 2020 to 2040, in every range: each period holds its instant, the
    /// next starts where it ends, and `previous` and `next` undo each other.
    @Test(arguments: [1, 2, 3]) func previousAndNextAreInversesAndLeaveNoGap(seed: Int) throws {
        var random = SplitMix64(seed: UInt64(seed))
        for _ in 0 ..< 500 {
            let instant = Date(timeIntervalSince1970: Double.random(in: 1_577_836_800 ... 2_208_988_800, using: &random))
            for range in [Period.Range.day, .week, .month] {
                let period = Period(range, containing: instant, calendar: calendar)
                #expect(period.interval.start <= instant && instant < period.interval.end, "\(range) holds \(instant)")
                #expect(period.next.interval.start == period.interval.end, "\(range) at \(instant)")
                #expect(period.previous.interval.end == period.interval.start, "\(range) at \(instant)")
                #expect(period.next.previous == period, "\(range) at \(instant)")
                #expect(period.previous.next == period, "\(range) at \(instant)")
                #expect(period.next.range == range)
            }
        }
    }

    @Test func aPeriodIsCurrentWhileItHoldsThePresentMoment() throws {
        let now = try at(2026, 12, 19, 14, 30)
        for range in [Period.Range.day, .week, .month] {
            let period = Period(range, containing: now, calendar: calendar)
            #expect(period.isCurrent(at: now))
            #expect(period.isCurrent(at: period.interval.start))
            #expect(!period.isCurrent(at: period.interval.end), "the end belongs to the next period")
            #expect(!period.previous.isCurrent(at: now))
            #expect(!period.next.isCurrent(at: now))
            #expect(period.next.isCurrent(at: period.interval.end))
        }
    }
}
