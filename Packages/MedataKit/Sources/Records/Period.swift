import Foundation

/// One day, week or month of the Graph, in the calendar it was made with (1.6, 11.1, 11.10). Make
/// it with `Calendar.medata`, so a week runs from Monday whatever the device's region.
public struct Period: Equatable, Sendable {
    public enum Range: String, CaseIterable, Sendable {
        case day, week, month
    }

    public let range: Range
    /// From the period's first local midnight to the first midnight after it; 23 or 25 hours for a
    /// clock-change day.
    public let interval: DateInterval
    let calendar: Calendar

    public init(_ range: Range, containing date: Date, calendar: Calendar) {
        self.range = range
        self.calendar = calendar
        // A Gregorian calendar always has a day, week and month around any date.
        interval = calendar.dateInterval(of: range.component, for: date)!
    }

    /// The period before this one: the one holding the last instant before its start.
    public var previous: Period {
        Period(range, containing: interval.start - 0.001, calendar: calendar)
    }

    /// The period after this one, which starts where this one ends.
    public var next: Period {
        Period(range, containing: interval.end, calendar: calendar)
    }

    /// True while `date` is in the period: from its start, up to but not including its end.
    public func isCurrent(at date: Date) -> Bool {
        interval.start <= date && date < interval.end
    }
}

extension Period.Range {
    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}
