import FoodLookup
import Records
import SwiftUI
import Tokens
import Voice

/// What a dictated food was found to be, above the amounts of the amount form (voice 6.3): the foods to
/// choose from where there are several, the food with its source, and its grams on a wheel.
struct FoodRows: View {
    let item: SpokenEntryModel.Item
    let choose: (VoiceResolver.Choice) -> Void

    var body: some View {
        if let question = item.question {
            ChoiceRow(question: question, chosen: item.chosen, choose: choose)
        }
        if let (name, detail) = food {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(name)
                    .accessibilityIdentifier("SpokenFood")
                if let detail {
                    Text(detail)
                        .font(.metadata.monospacedDigit())
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("SpokenFoodSource")
                }
            }
        }
        if let match = item.match, weighs(match) {
            AmountWheel(grams: match.amount?.grams) { choose(.amount(.grams($0), of: match)) }
                .id(choiceIndex)
        }
    }

    /// Which of several foods is chosen: another starts a wheel of its own.
    private var choiceIndex: Int? {
        if case .whichFood(let matches) = item.question { matches.firstIndex { .food($0) == item.chosen } } else { nil }
    }

    /// The food's name and what its figure rests on.
    private var food: (String, String?)? {
        if let match = item.match {
            // An amount the user did not say is shown as assumed (2.2), and one still wanted by the figure it is for.
            let amount: String? = if let amount = match.amount { amount.isStated ? nil : "usual serving" } else { MealText.figure(match.figure) }
            return (match.food, [match.source.name, amount].compactMap(\.self).joined(separator: " · "))
        }
        if item.lacksFigure {
            guard let intake = item.intake, let words = intake.spoken ?? intake.name else { return nil }
            return (words, "No figure found")
        }
        guard case .complete(.intake(let intake)) = item.resolution, let name = intake.name else { return nil }
        return (name, intake.mark == HandEntry.quickAdd ? "Quick add" : nil)
    }

    /// Whether a weight gives the figure: one is known, or the figure is by weight and one is wanted.
    private func weighs(_ match: FoodMatch) -> Bool {
        if let amount = match.amount { return amount.grams != nil }
        if case .per100Grams = match.figure { return true }
        return false
    }
}

/// The foods, or the quick adds of one name, with none chosen until the user does.
private struct ChoiceRow: View {
    let question: Missing
    let chosen: VoiceResolver.Choice?
    let choose: (VoiceResolver.Choice) -> Void

    private var options: [(title: String, choice: VoiceResolver.Choice)] {
        switch question {
        case .whichFood(let matches): matches.map { (MealText.option($0), .food($0)) }
        case .whichQuickAdd(let presets): presets.map { ("\($0.name), \($0.carbs) g", .quickAdd($0)) }
        default: []
        }
    }

    var body: some View {
        let options = options
        Picker("Which one?", selection: Binding(
            get: { options.firstIndex { $0.choice == chosen } }, set: { $0.map { choose(options[$0].choice) } }
        )) {
            ForEach(options.indices, id: \.self) { index in
                Text(options[index].title)
                    .accessibilityIdentifier("SpokenChoice.\(index)")
                    .tag(Int?.some(index))
            }
        }
        .pickerStyle(.inline)
    }
}

/// A food's grams: every 5 g from 5 to 1,000, and the weight it was matched with (Q22).
private struct AmountWheel: View {
    let turned: (Double) -> Void
    /// The weight it opened with is among them, and can be turned back to.
    @State private var weights: [Double]
    /// Where the wheel stands. It is the wheel's own: the figures follow a turn a moment later, and must
    /// not set back a wheel that is turning again.
    @State private var grams: Double?

    init(grams: Double?, turned: @escaping (Double) -> Void) {
        self.turned = turned
        _weights = State(initialValue: Set(stride(from: 5.0, through: 1000, by: 5)).union([grams].compactMap(\.self)).sorted())
        _grams = State(initialValue: grams)
    }

    var body: some View {
        // The turn is handed on as it is set. A wheel passes several weights in one frame, and SwiftUI then
        // drops calls of `onChange`, the last one included: the wheel would show 50 g over the figures of 60 g.
        Picker("Amount", selection: Binding(get: { grams }, set: { turn(to: $0) })) {
            if grams == nil {
                Text("–").tag(Double?.none)
            }
            ForEach(weights, id: \.self) { weight in
                Text(MealText.grams(weight)).tag(Double?.some(weight))
            }
        }
        .pickerStyle(.wheel)
        .frame(height: 110)
        .accessibilityIdentifier("SpokenAmount")
    }

    private func turn(to weight: Double?) {
        grams = weight
        if let weight { turned(weight) }
    }
}
