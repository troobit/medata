import SwiftUI
import Tokens

/// The suggested dose (dosing 6.3, 6.4; `visual/pages/meal-review.md`, Dose pill): the `syringe`
/// symbol and whole units, and nothing else. It is the same element on every surface that shows
/// a suggested dose. `tier` is the confidence token of the meal's tier; with none the pill is
/// neutral. A tap shows the working. The small control's text is a size below the carbohydrate
/// figure's on every surface, so the pill is never the larger of the two (6.4).
struct DosePill: View {
    let units: Int
    var tier: Color?
    let onTap: () -> Void

    init(units: Int, tier: Color? = nil, onTap: @escaping () -> Void) {
        self.units = units
        self.tier = tier
        self.onTap = onTap
    }

    var body: some View {
        Button(action: onTap) {
            Label {
                Text(Self.text(units))
            } icon: {
                Image(systemName: "syringe")
                    .accessibilityIdentifier("syringe")
            }
            .monospacedDigit()
            // The neutral tint is the app's white, on which the default label would not show.
            .foregroundStyle(tier == nil ? Color.surfacePrimary : Color.textPrimary)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.small)
        .tint(tier)
        .accessibilityLabel(Self.text(units))
        .accessibilityIdentifier("DosePill")
    }

    /// `4 U`, and `0 U` when the dose is zero (6.1).
    static func text(_ units: Int) -> String {
        "\(units) U"
    }
}
