import Estimation
import Records
import SwiftUI
import Tokens

/// One food of the review and meal detail (estimation 9.4, 10.8, 10.11; `visual/components.md`,
/// Food row): its number, name, amount and carbohydrate, a stepper, and the gram editor that a tap
/// on the amount opens. `Unknown food` with no food chosen shows its volume and no amount controls.
/// A removed food is dimmed.
struct FoodRow: View {
    let row: MealRow
    let fraction: Fraction
    let caption: RowCaption
    let serving: Serving?
    /// The measured volume, for a row with no amount.
    let volume: Double?
    /// What the stepper moves by, in grams.
    let step: Double
    /// What the gram editor holds, while it shows.
    let grams: Binding<NumberEntry>?
    /// `Couldn't save` beneath the row, for a correction meal detail could not write.
    var failed = false
    let change: (Change) -> Void
    /// Opens the change-food sheet (10.3).
    let open: () -> Void
    /// Opens the gram editor.
    let edit: () -> Void
    /// The gram editor lost the number pad.
    let editingEnded: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Button(action: open) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        Text("\(row.number)")
                            .font(.badgeDigit.monospacedDigit())
                            .foregroundStyle(Color.textSecondary)
                        Text(row.current.name)
                            .font(.row)
                            .foregroundStyle(Color.textPrimary)
                        if let tag = caption.tag {
                            ModelTag(tag: tag)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(([String(row.number), row.current.name] + [caption.tag?.lowercased()].compactMap { $0 }).joined(separator: " "))
                .accessibilityIdentifier("FoodName.\(row.number)")
                if let carbohydrate = row.carbohydrate(fraction) {
                    Text(MealFormat.carbohydrate(carbohydrate))
                        .font(.secondaryValue.monospacedDigit())
                        .foregroundStyle(Color.textPrimary)
                        .accessibilityIdentifier("FoodCarbs.\(row.number)")
                }
            }
            amount
            if let line = captionLine {
                Text(line)
                    .font(.metadata)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("FoodCaption.\(row.number)")
            }
            if let grams, !row.removed {
                NumberField("Amount", entry: grams, unit: "g", focusedOnAppear: true, editingEnded: editingEnded)
                    .accessibilityIdentifier("FoodGrams.\(row.number)")
            }
            if failed {
                Text(SaveButton.failureLine)
                    .font(.metadata)
            }
        }
        .opacity(row.removed ? 0.4 : 1)
    }

    @ViewBuilder
    private var amount: some View {
        if let grams = row.amount(fraction) {
            HStack(spacing: Spacing.s) {
                Button(MealFormat.amount(grams, serving: serving), action: edit)
                    .buttonStyle(.borderless)
                    .font(.secondaryValue.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
                    .disabled(row.removed)
                    .accessibilityIdentifier("FoodAmount.\(row.number)")
                Spacer(minLength: 0)
                if !row.removed {
                    Stepper(
                        "Amount",
                        onIncrement: grams < MealState.maximumGrams ? { set(grams + step) } : nil,
                        onDecrement: grams > 0 ? { set(grams - step) } : nil
                    )
                    .labelsHidden()
                    .accessibilityIdentifier("FoodStepper.\(row.number)")
                }
            }
        } else if let volume {
            Text(MealFormat.volume(volume))
                .font(.secondaryValue.monospacedDigit())
                .foregroundStyle(Color.textSecondary)
                .accessibilityIdentifier("FoodAmount.\(row.number)")
        }
    }

    /// `estimated N g` and `added`, joined.
    private var captionLine: String? {
        let parts = [caption.estimatedGrams.map(MealFormat.estimated), caption.added ? "added" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Never below zero and never above 9,999 g (10.8).
    private func set(_ grams: Double) {
        change(.amount(row: row.number, grams: min(max(grams, 0), MealState.maximumGrams)))
    }
}
