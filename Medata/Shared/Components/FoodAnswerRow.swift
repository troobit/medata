import FoodLookup
import SwiftUI
import Tokens

/// One food the lookup found (lookup 2.1, 2.2, 2.5): its name and carbohydrate, the amount that is
/// for, and where the figure is from. A tap shows the working and the source's page. A choice is one
/// of these for each match. It writes nothing.
struct FoodAnswerRow: View {
    let match: FoodMatch

    @State private var showsWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button { showsWorking.toggle() } label: { summary }
                .accessibilityIdentifier("FoodAnswerRow")
            if showsWorking { working }
        }
        // Each tappable on its own in a list row.
        .buttonStyle(.borderless)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            // The figure goes beneath the name where the two do not fit on one line.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    name.lineLimit(1)
                    Spacer(minLength: 0)
                    figure
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    name
                    figure
                }
            }
            Group {
                Text(MealText.portion(match.amount))
                Text(match.source.name)
            }
            .font(.metadata)
            .foregroundStyle(Color.textSecondary)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    private var name: some View {
        Text(match.food)
            .font(.row)
            .foregroundStyle(Color.textPrimary)
    }

    private var figure: some View {
        Text(MealText.figure(match))
            .font(.secondaryValue.monospacedDigit())
            .foregroundStyle(Color.textPrimary)
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(Array(MealText.working(match).enumerated()), id: \.offset) { _, line in
                Text(line)
            }
            // Named by its host, so the site is known before it is opened.
            if let page = match.source.page {
                Link(page.host() ?? page.absoluteString, destination: page)
                    .foregroundStyle(.tint)
            }
        }
        .font(.metadata.monospacedDigit())
        .foregroundStyle(Color.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("FoodAnswerWorking")
    }
}
