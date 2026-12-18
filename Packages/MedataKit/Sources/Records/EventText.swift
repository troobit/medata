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
        kind.prefix(1).uppercased() + kind.dropFirst()
    }

    private static func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_IE")))
    }
}
