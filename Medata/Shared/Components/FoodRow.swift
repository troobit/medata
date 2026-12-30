import Estimation
import SwiftUI
import Tokens

/// One food of a meal (estimation 9.4, 10.8, 10.10, 10.11, 10.15): its number, name, amount and
/// carbohydrate, with a stepper. Rows of one food are one row with `Split`, and once split each has `Merge`. Tapping the name opens the change-food sheet and tapping the
/// amount the gram editor. A removed food is dimmed and offers `Restore`. `Unknown food` with no
/// food chosen shows its volume and no amount controls.
struct FoodRow: View {
    let row: MealState.ShownRow
    let state: MealState
    let database: FoodDatabase
    let change: () -> Void
    let editAmount: () -> Void
    /// Given the grams the row is to show.
    let setAmount: (Double) -> Void
    let restore: () -> Void
    let split: () -> Void
    let merge: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    /// The amount stands beneath the name where the text is too large for both on one line.
    private var isStacked: Bool { textSize >= .xxLarge }

    private var layout: AnyLayout {
        isStacked ? AnyLayout(VStackLayout(spacing: Spacing.s)) : AnyLayout(HStackLayout(spacing: Spacing.m))
    }

    var body: some View {
        layout {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Button(action: change) { name }
                    .disabled(row.removed)
                    .accessibilityIdentifier("FoodRow.\(row.number)")
                if row.isMerged, !row.removed {
                    beneathName("Split", action: split)
                        .accessibilityIdentifier("FoodSplit.\(row.number)")
                } else if row.offersMerge {
                    beneathName("Merge", action: merge)
                        .accessibilityIdentifier("FoodMerge.\(row.number)")
                }
            }
            .frame(maxWidth: isStacked ? .infinity : nil, alignment: .leading)
            if !isStacked { Spacer(minLength: 0) }
            controls
                .frame(maxWidth: isStacked ? .infinity : nil, alignment: .trailing)
        }
        .buttonStyle(.borderless)
        .opacity(row.removed ? 0.4 : 1)
    }

    @ViewBuilder
    private var controls: some View {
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

    private var badge: some View {
        Text("\(row.number)")
            .font(.badgeDigit.monospacedDigit())
            .padding(Spacing.xs)
            .background(Color.surfaceElevated, in: .circle)
    }

    /// A button in line with the name, past the badge's width.
    private func beneathName(_ title: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: Spacing.m) {
            badge.hidden()
            Button(title, action: action)
                .buttonStyle(.glass)
                .controlSize(.small)
        }
    }

    private var name: some View {
        let caption = state.caption(of: row)
        return HStack(spacing: Spacing.m) {
            badge
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(row.name)
                        .font(.row)
                    if let tag = caption.tag { ModelTag(tag: tag) }
                }
                ForEach(MealText.captions(caption), id: \.self) { words in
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
                    .multilineTextAlignment(.trailing)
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
}
