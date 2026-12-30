import Foundation

/// One day, week or month of a calendar: what the Graph charts and steps through (records 1.6,
/// 11.10). With `Calendar.medata` a day is local midnight to the next, a week is Monday to Sunday
/// and a month is the calendar month. A period of hours is as long as its name in elapsed time.
public struct Period: Equatable, Sendable {
    public enum Range: Hashable, CaseIterable, Sendable {
        case threeHours, sixHours, twelveHours, day, week, month

        /// The length of a range of hours; nil for a day, a week and a month.
        public var hours: Int? {
            switch self {
            case .threeHours: 3
            case .sixHours: 6
            case .twelveHours: 12
            case .day, .week, .month: nil
            }
        }
    }

    /// Sensor readings come every 5 minutes, and a period of hours ends on a whole one.
    private static let step: TimeInterval = 5 * 60

    public let range: Range
    /// From the period's first instant up to, and not including, the next period's first.
    public let interval: DateInterval
    private let calendar: Calendar

    /// The period of `range` holding `containing`. One of hours ends at the next whole 5 minutes
    /// after it, so its latest reading is inside (11.15).
    public init(_ range: Range, containing: Date, calendar: Calendar) {
        self.range = range
        self.calendar = calendar
        if let hours = range.hours {
            let end = Date(timeIntervalSince1970: (floor(containing.timeIntervalSince1970 / Self.step) + 1) * Self.step)
            interval = DateInterval(start: end - Double(hours) * 3600, end: end)
            return
        }
        let component: Calendar.Component = switch range {
        case .week: .weekOfYear
        case .month: .month
        default: .day
        }
        // A Gregorian calendar has a day, a week and a month around every date.
        interval = calendar.dateInterval(of: component, for: containing) ?? DateInterval(start: containing, duration: 0)
    }

    public var previous: Period {
        // The instant before a period's first is in the period before it, whatever its length.
        Period(range, containing: interval.start - 1, calendar: calendar)
    }

    public var next: Period {
        guard range.hours != nil else { return Period(range, containing: interval.end, calendar: calendar) }
        return Period(range, containing: interval.end + interval.duration - 1, calendar: calendar)
    }

    /// The times of the clock in the period that are a whole number of `minutes` from local midnight.
    public func marks(every minutes: Int) -> [Date] {
        var marks: [Date] = []
        var day = calendar.startOfDay(for: interval.start)
        while day <= interval.end {
            for minute in stride(from: 0, to: 24 * 60, by: minutes) {
                // A time the clocks skip gives the one after it, which may be a mark already.
                guard let mark = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day),
                      interval.start <= mark, mark <= interval.end, mark != marks.last else { continue }
                marks.append(mark)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return marks
    }

    /// Whether the period holds the moment `at`.
    public func isCurrent(at: Date) -> Bool {
        interval.start <= at && at < interval.end
    }
}
