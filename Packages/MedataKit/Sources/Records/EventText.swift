import Foundation

/// The words and numbers a surface shows for a record. Every figure is written with `.` as the
/// decimal point, as `en_IE` writes it.
public enum EventText {
    /// `62 g`, or `17 g · 2.2 std` where alcohol is given (3.3, 9.1).
    public static func amount(carbs: Int, alcohol: Double?) -> String {
        guard let alcohol else { return "\(carbs) g" }
        return "\(carbs) g · \(tenths(alcohol)) std"
    }

    /// `Save 62 g`, `Save 17 g · 2.2 std`, or `Save` while there is no amount (3.3).
    public static func saveLabel(carbs: Int?, alcohol: Double?) -> String {
        guard let carbs else { return "Save" }
        return "Save \(amount(carbs: carbs, alcohol: alcohol))"
    }

    /// The amount form's second action, naming both what it saves and the preset (3.4).
    public static func saveAndAddPresetLabel(carbs: Int?, alcohol: Double?) -> String {
        "\(saveLabel(carbs: carbs, alcohol: alcohol)) and add preset"
    }

    /// `Save 12 U bolus` (5.3).
    public static func saveLabel(units: Int?, kind: String) -> String {
        guard let units else { return "Save" }
        return "Save \(units) U \(kind)"
    }

    /// `Save 6.2 mmol/L`.
    public static func saveLabel(glucose: Double?) -> String {
        guard let glucose else { return "Save" }
        return "Save \(tenths(glucose)) mmol/L"
    }

    /// `Save Walk`, `Save Walk 45 min`.
    public static func saveLabel(activity kind: ActivityKind, minutes: Int?) -> String {
        "Save \(activity(kind, minutes: minutes))"
    }

    /// `Walk`, `Water polo 45 min` (9.1).
    public static func activity(_ kind: ActivityKind, minutes: Int?) -> String {
        guard let minutes else { return name(kind) }
        return "\(name(kind)) \(minutes) min"
    }

    public static func name(_ kind: ActivityKind) -> String {
        switch kind {
        case .swim: "Swim"
        case .waterPolo: "Water polo"
        case .cycle: "Cycle"
        case .run: "Run"
        case .walk: "Walk"
        case .gym: "Gym"
        case .other: "Other"
        }
    }

    /// `Bolus` or `Basal`; any other kind as stored.
    public static func insulinKind(_ kind: String) -> String {
        kind.prefix(1).uppercased() + kind.dropFirst()
    }

    // MARK: Rows (9.1, 9.3)

    /// The line under an event's symbol in Records and the Graph's Day list (9.1). A meal shows its
    /// total and plate mass where it has them, and no figure in place of one it lacks (estimation 5.7).
    public static func valueLine(_ event: Event) -> String {
        let parts: [String?]
        switch event.type {
        case .meal:
            parts = [event.value.map { "\(whole($0)) g carbs" }, event.detail["plate_g"]?.number.map { "≈ \(whole($0)) g" }]
        case .intake:
            let amount = event.value.map { amount(carbs: Int($0.rounded()), alcohol: event.detail["alcohol_std"]?.number) }
            parts = [amount, event.mark]
        case .insulin:
            parts = [event.value.map(units), event.kind.map(insulinKind)]
        case .activity:
            let name = event.kind.map { ActivityKind(rawValue: $0).map(name) ?? $0 }
            return [name, event.value.map { "\(whole($0)) min" }].compactMap(\.self).joined(separator: " ")
        default:
            parts = []
        }
        return parts.compactMap(\.self).joined(separator: " · ")
    }

    /// `6.2 mmol/L · cgm`.
    public static func valueLine(_ reading: Reading) -> String {
        "\(glucose(reading.value)) · \(reading.kind)"
    }

    /// `6.2 mmol/L`.
    public static func glucose(_ value: Double) -> String {
        "\(tenths(value)) mmol/L"
    }

    /// A collapsed run: `cgm · 31 readings` (`visual/pages/records.md`).
    public static func runLine(count: Int) -> String {
        "cgm · \(count) readings"
    }

    /// A deletion's confirming action, `Delete 1 Record` or `Delete 31 Records` (10.3–10.6).
    public static func deleteLabel(count: Int) -> String {
        "Delete \(count.formatted(.number.locale(locale))) \(count == 1 ? "Record" : "Records")"
    }

    /// `25 Aug 2026, 14:32`: `en_IE`, medium date and short time, in `zone` (1.3).
    public static func dateTime(_ date: Date, zone: TimeZone = .current) -> String {
        "\(date.formatted(dateStyle(zone))), \(date.formatted(timeStyle(zone)))"
    }

    /// A run's day and its first and last times, `25 Aug 2026, 11:10 – 13:35`. A run never
    /// crosses midnight, so one date serves both.
    public static func timeSpan(first: Date, last: Date, zone: TimeZone = .current) -> String {
        "\(first.formatted(dateStyle(zone))), \(first.formatted(timeStyle(zone))) – \(last.formatted(timeStyle(zone)))"
    }

    // MARK: Graph (11.5, 11.8, 11.10)

    /// `12 U`: a dose's units on its marker in the Day range and in its row.
    public static func units(_ value: Double) -> String {
        "\(whole(value)) U"
    }

    /// `3.9–10.0 mmol/L`: the target range beside its switch in the Graph's options.
    public static func glucoseRange(_ range: ClosedRange<Double>) -> String {
        "\(tenths(range.lowerBound))–\(tenths(range.upperBound)) mmol/L"
    }

    /// The period showing, in its own calendar: `Wed 14 Jan 2026`, `12 Jan – 18 Jan 2026` or
    /// `January 2026`.
    public static func title(_ period: Period) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: period.calendar, timeZone: period.calendar.timeZone)
        let start = period.interval.start
        switch period.range {
        case .day:
            return start.formatted(style.weekday(.abbreviated).day().month(.abbreviated).year())
        case .week:
            // The last instant before the next Monday is on Sunday.
            let sunday = period.interval.end - 0.001
            return "\(start.formatted(style.day().month(.abbreviated))) – \(sunday.formatted(style.day().month(.abbreviated).year()))"
        case .month:
            return start.formatted(style.month(.wide).year())
        }
    }

    // MARK: Formats

    private static let locale = Locale(identifier: "en_IE")

    private static func dateStyle(_ zone: TimeZone) -> Date.FormatStyle {
        Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: .medata(zone: zone), timeZone: zone)
    }

    private static func timeStyle(_ zone: TimeZone) -> Date.FormatStyle {
        Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: .medata(zone: zone), timeZone: zone)
    }

    /// One decimal place: `2.2`, `12.0`.
    private static func tenths(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// No decimal places: `47`.
    private static func whole(_ value: Double) -> String {
        String(format: "%.0f", value)
    }
}
