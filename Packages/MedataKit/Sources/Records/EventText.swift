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

    /// One decimal place: `2.2`, `12.0`.
    private static func tenths(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}
