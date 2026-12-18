import Foundation

/// One day, week or month of a calendar: what the Graph charts and steps through (records 1.6,
/// 11.10). With `Calendar.medata` a day is local midnight to the next, a week is Monday to Sunday
/// and a month is the calendar month.
public struct Period: Equatable, Sendable {
    public enum Range: Hashable, CaseIterable, Sendable {
        case day, week, month
    }

    public let range: Range
    /// From the period's first instant up to, and not including, the next period's first.
    public let interval: DateInterval
    private let calendar: Calendar

    /// The period of `range` holding `containing`.
    public init(_ range: Range, containing: Date, calendar: Calendar) {
        let component: Calendar.Component = switch range {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        self.range = range
        self.calendar = calendar
        // A Gregorian calendar has a day, a week and a month around every date.
        interval = calendar.dateInterval(of: component, for: containing) ?? DateInterval(start: containing, duration: 0)
    }

    public var previous: Period {
        // The instant before a period's first is in the period before it, whatever its length.
        Period(range, containing: interval.start - 1, calendar: calendar)
    }

    public var next: Period {
        Period(range, containing: interval.end, calendar: calendar)
    }

    /// Whether the period holds the moment `at`.
    public func isCurrent(at: Date) -> Bool {
        interval.start <= at && at < interval.end
    }
}
