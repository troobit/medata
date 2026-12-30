import SwiftUI
import Tokens

/// A meal's total with its markers, the suggested dose and the mass line (estimation 9.1, 11.1).
/// It draws nothing for a meal with no total. The tier goes to the pill and nowhere else (6.5).
struct TotalBlock: View {
    /// In grams, unrounded; nil is no total.
    let carbohydrate: Double?
    let plateMass: Double?
    let fat: Double?
    let markers: MealMarkers
    /// Whole units; nil shows no pill.
    let suggestedDose: Int?
    let tier: ConfidenceTier?
    /// Meal detail's `estimated N g`, while the estimated total differs (11.1).
    var estimated: String?
    /// Meal detail's `Placeholder estimate`, for a stub meal (7.6).
    var placeholder = false
    let showWorking: () -> Void

    var body: some View {
        if let carbohydrate {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    // The markers go beneath the total where they do not fit beside it and the dose.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                            total(carbohydrate)
                            markerRow
                        }
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            total(carbohydrate)
                            markerRow
                        }
                    }
                    Spacer(minLength: 0)
                    if let suggestedDose {
                        DosePill(units: suggestedDose, tier: tier, onTap: showWorking)
                    }
                }
                if let estimated {
                    Text(estimated)
                        .accessibilityIdentifier("EstimatedTotal")
                }
                if let plateMass {
                    Text(MealText.massLine(plate: plateMass, fat: fat))
                        .accessibilityIdentifier("MassLine")
                }
            }
            .font(.secondaryValue)
            .foregroundStyle(Color.textSecondary)
            .buttonStyle(.borderless)
        }
    }

    private func total(_ carbohydrate: Double) -> some View {
        Text(MealText.total(carbohydrate))
            .font(.largeNumber)
            .foregroundStyle(Color.textPrimary)
            .fixedSize()
            .accessibilityIdentifier("MealTotal")
    }

    private var markerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            if markers.corrected { CorrectedMarker() }
            if let tag = markers.tag { ModelTag(tag: tag) }
            if placeholder {
                Text(MealText.placeholderEstimate)
                    .font(.tag)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("PlaceholderEstimate")
            }
        }
    }
}
