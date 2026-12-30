import Foundation

/// Thursday 31 December 2026, 14:20 in Dublin, for every test of a time.
enum Clock {
    static let zone = TimeZone(identifier: "Europe/Dublin")!
    static let now = today(14, 20)

    static func today(_ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: hour, minute: minute))!
    }

    static func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
}
