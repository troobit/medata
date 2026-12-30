import FoodLookup
import SwiftUI
import Tokens

/// One food the lookup found (lookup 2.1, 2.2, 2.5): its name, amount, carbohydrate and source. A tap shows how the
/// carbohydrate is worked out, with the source's page as a link where it has one. It writes nothing.
struct FoodAnswerRow: View {
    let match: FoodMatch

    @State private var showsWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button { showsWorking.toggle() } label: { summary }
                .accessibilityIdentifier("FoodAnswerRow")
            if showsWorking {
                working
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("FoodAnswerWorking")
            }
        }
        // Each tap area of a list row is then its own.
        .buttonStyle(.borderless)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Text(match.food)
                    .font(.row)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let carbohydrate = match.carbohydrate {
                    Text(MealText.total(carbohydrate))
                        .font(.row.monospacedDigit())
                        .fixedSize()
                }
            }
            .foregroundStyle(Color.textPrimary)
            Text(MealText.amount(match))
                .font(.secondaryValue.monospacedDigit())
            Text(match.source.name)
                .font(.metadata)
        }
        .foregroundStyle(Color.textSecondary)
        .multilineTextAlignment(.leading)
        .contentShape(.rect)
    }

    private var working: some View {
        let lines = MealText.working(match)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(Array(lines.dropLast().enumerated()), id: \.offset) { Text($0.element) }
            // The last line is the source of the carbohydrate.
            if let page = match.source.page {
                Link(match.source.name, destination: page)
                    .underline()
            } else {
                Text(match.source.name)
            }
        }
        .font(.metadata.monospacedDigit())
        .foregroundStyle(Color.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
