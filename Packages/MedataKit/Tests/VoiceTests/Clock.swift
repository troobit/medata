import Foundation

/// The fixed clock the voice tests read: 14:30 on 31 December 2026 in Dublin.
enum Clock {
    static let zone = TimeZone(identifier: "Europe/Dublin") ?? .gmt
    static let now = today(14, 30)

    /// That hour and minute of the clock's day.
    static func today(_ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = DateComponents(year: 2026, month: 12, day: 31, hour: hour, minute: minute)
        return calendar.date(from: parts) ?? .distantPast
    }

    static func ago(minutes: Double) -> Date {
        now.addingTimeInterval(-minutes * 60)
    }
}
