import Foundation

/// The words Records puts on a record, in one place (records design).
public enum EventText {
    /// The label of the control that saves this draft: `Save 62 g`, `Save 17 g · 2.2 std`,
    /// `Save 12 U bolus`, `Save Walk 45 min` (3.3, 5.3; records design, Entry sheet).
    public static func saveLabel(_ draft: EventDraft) -> String {
        let value = draft.value.map { String(Int($0)) }
        switch draft.type {
        case .intake:
            var alcohol: Double?
            if case .number(let drinks) = draft.detail[HandEntry.Key.alcohol] {
                alcohol = drinks
            }
            return "Save \(intakeAmount(carbs: Int(draft.value ?? 0), alcohol: alcohol))"
        case .insulin:
            return "Save \(value ?? "0") U \(draft.kind ?? "")"
        case .activity:
            let kind = activityKind(draft.kind ?? "")
            return value.map { "Save \(kind) \($0) min" } ?? "Save \(kind)"
        default:
            return "Save"
        }
    }

    /// `Save 6.2 mmol/L` (records design, Entry sheet).
    public static func saveLabel(_ draft: ReadingDraft) -> String {
        "Save \(oneDecimal(draft.value)) mmol/L"
    }

    /// An intake's amount: `62 g`, or `17 g · 2.2 std` where alcohol is recorded.
    public static func intakeAmount(carbs: Int, alcohol: Double?) -> String {
        alcohol.map { "\(carbs) g · \(oneDecimal($0)) std" } ?? "\(carbs) g"
    }

    /// An activity kind as it is shown: `Walk`, `Water polo`.
    public static func activityKind(_ kind: String) -> String {
        capitalised(kind)
    }

    /// What a row shows for a record: its value, and the word beside it where the type has one.
    public struct ValueLine: Equatable, Sendable {
        public let value: String
        public let note: String?
    }

    /// An event's value line (records 9.1): `47 g carbs · ≈ 214 g`, `30 g` with `manual`,
    /// `12 U` with `Bolus`, `Walk 45 min`. A meal's markers are estimation's to draw.
    public static func valueLine(_ event: Event) -> ValueLine {
        let whole = event.value.map { String(Int($0)) }
        switch event.type {
        case .meal:
            var parts = whole.map { ["\($0) g carbs"] } ?? []
            if case .number(let plate) = event.detail["plate_g"] {
                parts.append("≈ \(Int(plate)) g")
            }
            return ValueLine(value: parts.isEmpty ? "Meal" : parts.joined(separator: " · "), note: nil)
        case .intake:
            return ValueLine(value: intakeAmount(carbs: Int(event.value ?? 0), alcohol: event.alcohol), note: event.mark)
        case .insulin:
            return ValueLine(value: units(event.value ?? 0), note: event.kind.map(capitalised))
        case .activity:
            let kind = capitalised(event.kind ?? "")
            return ValueLine(value: whole.map { "\(kind) \($0) min" } ?? kind, note: nil)
        default:
            return ValueLine(value: whole ?? "", note: event.kind)
        }
    }

    /// A dose's units: `12 U`.
    public static func units(_ units: Double) -> String {
        "\(Int(units)) U"
    }

    /// A target range as the Graph's options name it: `3.9–10.0 mmol/L`.
    public static func targetRange(_ range: ClosedRange<Double>) -> String {
        "\(oneDecimal(range.lowerBound))–\(oneDecimal(range.upperBound)) mmol/L"
    }

    /// A reading's value line: `6.2 mmol/L` with `cgm` or `bgl`.
    public static func valueLine(_ reading: Reading) -> ValueLine {
        ValueLine(value: "\(oneDecimal(reading.value)) mmol/L", note: reading.kind)
    }

    /// A collapsed run's line: `cgm · 31 readings`.
    public static func valueLine(_ run: Run) -> ValueLine {
        ValueLine(value: "cgm · \(run.count) readings", note: nil)
    }

    /// The line said of a stored record written by voice (voice 1.3): `4 units bolus, 14:05`,
    /// `40 g carbohydrate, 14:05`, `Walk, 30 min, 14:05`, `Swim, 14:05`, and for a quick add said by
    /// name `A pint: 17 g carbohydrate, quick add`. It is written to be spoken, where `valueLine` is read.
    public static func spoken(_ event: Event, zone: TimeZone = .current) -> String {
        let whole = Int(event.value ?? 0)
        let at = time(event.time, zone: zone)
        switch event.type {
        case .insulin:
            return "\(whole) \(whole == 1 ? "unit" : "units") \(event.kind ?? ""), \(at)"
        case .intake:
            if let name = event.food, event.mark == HandEntry.quickAdd {
                return "\(name): \(whole) g carbohydrate, \(HandEntry.quickAdd)"
            }
            return "\(whole) g carbohydrate, \(at)"
        case .activity:
            let kind = activityKind(event.kind ?? "")
            return event.value == nil ? "\(kind), \(at)" : "\(kind), \(whole) min, \(at)"
        default:
            return "\(valueLine(event).value), \(at)"
        }
    }

    /// The line said of a stored reading: `6.4 mmol/L, 14:05`.
    public static func spoken(_ reading: Reading, zone: TimeZone = .current) -> String {
        "\(valueLine(reading).value), \(time(reading.time, zone: zone))"
    }

    /// The action of a delete confirmation: `Delete 1 Record`, `Delete 31 Records` (records 10.6).
    public static func deleteLabel(count: Int) -> String {
        count == 1 ? "Delete 1 Record" : "Delete \(count) Records"
    }

    /// A date and time as every surface shows one: `25 Aug 2026, 14:32` (records 1.3).
    public static func dateTime(_ date: Date, zone: TimeZone = .current) -> String {
        let style = Date.FormatStyle(locale: locale, timeZone: zone)
        return "\(date.formatted(style.day().month(.abbreviated).year())), \(time(date, zone: zone))"
    }

    /// A time of day: `14:32`.
    public static func time(_ date: Date, zone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: zone).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// A run's date with its first and last times: `25 Aug 2026, 11:10 – 13:35`.
    public static func dateTimes(of run: Run, zone: TimeZone = .current) -> String {
        "\(dateTime(run.first, zone: zone)) – \(time(run.last, zone: zone))"
    }

    private static let locale = Locale(identifier: "en_IE")

    private static func capitalised(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }

    private static func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(locale))
    }
}
