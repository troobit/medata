import SwiftUI
import Tokens

/// How sure an estimated meal's total is (estimation 6.3), by its name. It is the tint of the
/// suggested dose and a line of its working, and shows nowhere else (estimation 6.5).
enum ConfidenceTier: String, CaseIterable {
    case high = "High", moderate = "Moderate", low = "Low", veryLow = "Very low"

    var tint: Color {
        switch self {
        case .high: .confidenceHigh
        case .moderate: .confidenceModerate
        case .low: .confidenceLow
        case .veryLow: .confidenceVeryLow
        }
    }
}

/// The suggested dose (dosing 6.3, 6.4; `visual/pages/meal-review.md`, Dose pill): the syringe and
/// whole units, tinted by an estimated meal's tier and neutral with none. A tap opens the working.
/// Every surface that shows a suggested dose shows it with this, at this size, which is below
/// that of any carbohydrate figure.
struct DosePill: View {
    let units: Int
    let tier: ConfidenceTier?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Label("\(units) U", systemImage: "syringe")
                .labelStyle(.titleAndIcon)
                .font(.secondaryValue.monospacedDigit())
                // White on the dark tint of the lowest tier; dark on the others and on neutral white.
                .foregroundStyle(tier == .veryLow ? Color.textPrimary : Color.surfacePrimary)
        }
        .buttonStyle(.glassProminent)
        .tint(tier?.tint ?? Color.textPrimary)
        .controlSize(.small)
        // The dose is shown whole and on one line; what is beside it gives way (6.8).
        .fixedSize()
        .accessibilityIdentifier("DosePill")
    }
}
