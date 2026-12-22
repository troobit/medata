import Estimation
import SwiftUI
import Tokens

/// The total block of the review and meal detail (estimation 9.1, 11.1, 11.5; `visual/components.md`,
/// Total block): the carbohydrate total with its markers, dosing's suggested-dose pill, and the mass
/// line. It draws nothing while the meal has no total (5.7).
struct TotalBlock: View {
    let totals: Totals
    let corrected: Bool
    let tag: String?
    /// Whole units, where dosing suggests a dose.
    let dose: Int?
    /// Passed to the pill and used nowhere else (6.5).
    let tier: ConfidenceTier?
    /// `Placeholder estimate`, for a stub meal on meal detail (7.6).
    var placeholder = false
    var showWorking: () -> Void = {}

    var body: some View {
        if let total = totals.carbohydrate {
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Text("\(MealFormat.whole(total))")
                            .font(.largeNumber)
                        Text("g carbs")
                            .font(.largeNumberUnit)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(MealFormat.total(total))
                    .accessibilityIdentifier("MealTotal")
                    MealMarkers(corrected: corrected, tag: tag)
                    if placeholder {
                        PlaceholderChip()
                    }
                    Spacer(minLength: 0)
                    if let dose {
                        DosePill(units: dose, tier: tier, onTap: showWorking)
                    }
                }
                if let mass = totals.mass {
                    Text(MealFormat.massLine(mass: mass, fat: totals.fat))
                        .font(.secondaryValue.monospacedDigit())
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("MealMassLine")
                }
            }
        }
    }
}

/// `corrected` and the model tag after a meal's total or value line (11.5). Records and the Graph's
/// Day list draw the same markers.
struct MealMarkers: View {
    let corrected: Bool
    let tag: String?

    var body: some View {
        if corrected {
            CorrectedMarker()
        }
        if let tag {
            ModelTag(tag: tag)
        }
    }
}

/// `corrected`: a correction by the user is in effect on the meal (11.5).
struct CorrectedMarker: View {
    static let copy = "corrected"

    var body: some View {
        Text(Self.copy)
            .font(.tag)
            .foregroundStyle(Color.textSecondary)
            .accessibilityIdentifier("MealCorrected")
    }
}

/// A remote model's tag, lowercase and verbatim; plain text, not a control (12.11).
struct ModelTag: View {
    let tag: String

    var body: some View {
        Text(tag.lowercased())
            .font(.tag)
            .foregroundStyle(Color.textSecondary)
            .accessibilityIdentifier("MealModelTag")
    }
}

/// `Placeholder estimate` beside a stub meal's total (7.6, Q6).
struct PlaceholderChip: View {
    static let copy = "Placeholder estimate"

    var body: some View {
        Text(Self.copy)
            .font(.tag)
            .foregroundStyle(Color.placeholderFG)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xs)
            .background(Color.placeholderBG, in: .capsule)
            .accessibilityIdentifier("MealPlaceholder")
    }
}

extension ConfidenceTier {
    /// The tier an estimate records, by its name.
    init(_ tier: Confidence.Tier) {
        switch tier {
        case .high: self = .high
        case .moderate: self = .moderate
        case .low: self = .low
        case .veryLow: self = .veryLow
        }
    }
}
