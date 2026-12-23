import Estimation
import SwiftUI
import Tokens

/// One food of a meal (estimation 9.4, 10.8, 10.10, 10.11): its number, name, amount and
/// carbohydrate, with a stepper. Tapping the name opens the change-food sheet and tapping the
/// amount the gram editor. A removed food is dimmed and offers `Restore`. `Unknown food` with no
/// food chosen shows its volume and no amount controls.
struct FoodRow: View {
    let row: MealState.Row
    let state: MealState
    let database: FoodDatabase
    let change: () -> Void
    let editAmount: () -> Void
    /// Given the grams the row is to show.
    let setAmount: (Double) -> Void
    let restore: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            Button(action: change) { name }
                .disabled(row.removed)
                .accessibilityIdentifier("FoodRow.\(row.number)")
            Spacer()
            if row.removed {
                Button("Restore", action: restore)
                    .accessibilityIdentifier("FoodRestore.\(row.number)")
            } else if let amount = state.amount(of: row) {
                amountControls(amount)
            } else if let volume = row.volume {
                Text(MealText.volume(volume))
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("FoodVolume.\(row.number)")
            }
        }
        .buttonStyle(.borderless)
        .opacity(row.removed ? 0.4 : 1)
    }

    private var name: some View {
        let caption = state.caption(of: row)
        return HStack(spacing: Spacing.m) {
            Text("\(row.number)")
                .font(.badgeDigit.monospacedDigit())
                .padding(Spacing.xs)
                .background(Color.surfaceElevated, in: .circle)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(row.name)
                        .font(.row)
                    if let tag = caption.tag { ModelTag(tag: tag) }
                }
                if let words = Self.words(of: caption) {
                    Text(words)
                        .font(.metadata)
                        .foregroundStyle(Color.textSecondary)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .foregroundStyle(Color.textPrimary)
        .contentShape(.rect)
    }

    private func amountControls(_ amount: Double) -> some View {
        HStack(spacing: Spacing.s) {
            VStack(alignment: .trailing, spacing: Spacing.xs) {
                Button(MealText.amount(amount, serving: row.food.flatMap(database.food)?.serving), action: editAmount)
                    .font(.secondaryValue.monospacedDigit())
                    .accessibilityIdentifier("FoodAmount.\(row.number)")
                if let carbohydrate = state.carbohydrate(of: row) {
                    Text(MealText.total(carbohydrate))
                        .font(.metadata.monospacedDigit())
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("FoodCarbs.\(row.number)")
                }
            }
            // By the food's serving step, or 10 g; never below zero (10.8).
            Stepper("Amount") {
                setAmount(amount + row.step(in: database))
            } onDecrement: {
                setAmount(max(0, amount - row.step(in: database)))
            }
            .labelsHidden()
            .accessibilityIdentifier("FoodStepper.\(row.number)")
        }
    }

    /// `estimated 160 g`, `added`, or both.
    private static func words(of caption: MealState.Caption) -> String? {
        let words = (caption.added ? [MealText.added] : []) + (caption.estimatedGrams.map { [MealText.estimated($0)] } ?? [])
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }
}
