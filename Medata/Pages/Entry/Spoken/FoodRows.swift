import FoodLookup
import Records
import SwiftUI
import Tokens
import Voice

/// What a dictated record gives the form of its mode to open on (voice 6.2). Only what was said: a value that
/// is missing or out of range is nil, and its field is empty (6.5).
extension SpokenEntryModel.Item {
    /// The units and kind of a dose.
    var dose: (units: Int?, kind: InsulinKind?)? {
        if case .complete(.dose(let units, let kind, _)) = resolution { return (units, kind) }
        guard case .dose(let units, let kind, _) = request else { return nil }
        return (units.flatMap { HandEntry.units ~= $0 ? $0 : nil }, kind)
    }

    /// The kind and minutes of an activity. A kind not said is `other`.
    var activity: (kind: ActivityKind, minutes: Int?)? {
        if case .complete(.activity(let kind, let minutes, _)) = resolution { return (kind, minutes) }
        guard case .activity(let kind, let minutes, _) = request else { return nil }
        return (kind ?? .other, minutes.flatMap { HandEntry.minutes ~= $0 ? $0 : nil })
    }
}

extension CarbohydrateAmount {
    /// The amount form of a dictated intake: its figures where it is complete, and empty fields where it is not.
    init(spoken item: SpokenEntryModel.Item) {
        self = Self.figures(of: item.resolution)
        spoken = item.resolution
        if case .food(let phrase, _, _) = item.request { self.phrase = phrase }
    }

    /// The fields as a resolution fills them, each of which the first key typed replaces.
    private static func figures(of resolution: Resolution?) -> CarbohydrateAmount {
        guard case .complete(.intake(let intake)) = resolution else { return CarbohydrateAmount() }
        return CarbohydrateAmount(carbs: intake.carbs, protein: intake.protein, fat: intake.fat, alcohol: intake.alcohol)
    }

    /// The food matched, where there is one food.
    var match: FoodMatch? {
        switch spoken {
        case .complete(.intake(let intake)): intake.match
        case .needs(.amount(let match)): match
        default: nil
        }
    }

    /// Takes what the intake has become, after a choice or a change of amount. A field still holding the figure
    /// it was given follows; one the user has typed in keeps what was typed (6.3).
    mutating func take(_ resolution: Resolution?) {
        let (old, new) = (Self.figures(of: spoken), Self.figures(of: resolution))
        if carbs == old.carbs { carbs = new.carbs }
        if protein == old.protein { protein = new.protein }
        if fat == old.fat { fat = new.fat }
        if alcohol == old.alcohol { alcohol = new.alcohol }
        spoken = resolution
    }

    /// Puts `grams` in the match's amount, as stated, so the figures are the match's own for that weight (6.3).
    /// The servings follow the weight, for a source that gives its figure by the serving.
    mutating func weigh(_ grams: Int) {
        guard var match, grams > 0 else { return }
        var servings = 1.0
        if let amount = match.amount, let weight = amount.grams, weight > 0 { servings = amount.servings * Double(grams) / weight }
        match.amount = MatchedAmount(servings: servings, grams: Double(grams), isStated: true, source: nil)
        guard let intake = SpokenIntake(of: match, spoken: phrase, time: nil) else { return }
        take(.complete(.intake(intake)))
    }

    /// The intake as the form holds it now: the fields' figures, with the name, mark, match and words of what
    /// was dictated. Nil for a typed entry, and while there is no carbohydrate.
    func spokenIntake(at time: Date) -> SpokenIntake? {
        guard let spoken, let carbs = carbs.scaled else { return nil }
        var intake: SpokenIntake
        switch spoken {
        case .complete(.intake(let understood)): intake = understood
        case .needs(.amount(let match)): intake = SpokenIntake(carbs: 0, name: match.food, spoken: phrase)
        case .needs(.carbohydrate(let food)): intake = SpokenIntake(carbs: 0, name: food.isEmpty ? nil : food, spoken: phrase)
        default: intake = SpokenIntake(carbs: 0, spoken: phrase)
        }
        (intake.carbs, intake.protein, intake.fat, intake.alcohol, intake.time) = (carbs, protein.scaled, fat.scaled, alcohol.value, time)
        return intake
    }
}

/// What a dictated food adds above the amount form's fields (voice 6.3, 6.5): the food and its source, its weight
/// on a wheel, or the foods or quick adds to choose from. It shows nothing for a typed entry.
struct FoodRows: View {
    static let usualServing = "usual serving"
    static let quickAdd = "Quick add"
    static let noSource = "No source has it"

    @Binding var amount: CarbohydrateAmount
    let choose: (VoiceResolver.Choice) -> Void

    var body: some View {
        switch amount.spoken {
        case .complete(.intake(let intake)):
            if let match = intake.match {
                food(match.food, [match.source.name, match.amount?.isStated == false ? Self.usualServing : nil])
                if match.amount?.grams != nil { wheel(match) }
            } else if let name = intake.name {
                food(name, [intake.mark == HandEntry.quickAdd ? Self.quickAdd : nil])
            }
        case .needs(.amount(let match)):
            food(match.food, [match.source.name, Self.per100(match)])
            wheel(match)
        case .needs(.whichFood(let matches)):
            choice(matches.map(Self.title)) { choose(.food(matches[$0])) }
        case .needs(.whichQuickAdd(let presets)):
            choice(presets.map { "\($0.name), \($0.carbs) g" }) { choose(.quickAdd(presets[$0])) }
        case .needs(.carbohydrate(let food)) where !food.isEmpty:
            self.food(food, [Self.noSource])
        default:
            EmptyView()
        }
    }

    /// `Blueberry muffin, 110 g: 52 g`, with no weight or figure where the match has none.
    nonisolated static func title(_ match: FoodMatch) -> String {
        let weight = match.amount?.grams.map { ", \(MealText.grams($0))" } ?? ""
        let carbohydrate = match.carbohydrate.map { ": \(MealText.grams($0))" } ?? ""
        return "\(match.food)\(weight)\(carbohydrate)"
    }

    /// `47.5 g carbohydrate in 100 g`, for a food whose weight is still wanted.
    static func per100(_ match: FoodMatch) -> String? {
        guard case .per100Grams(let carbohydrate) = match.figure else { return nil }
        return "\(carbohydrate.formatted(.number.precision(.fractionLength(0...1)))) g carbohydrate in 100 g"
    }

    /// Every 5 g from 5 to 1,000, and the matched weight itself (Q22).
    static func stops(with matched: Int?) -> [Int] {
        Set(stride(from: 5, through: 1000, by: 5)).union(matched.map { [$0] } ?? []).sorted()
    }

    private func food(_ name: String, _ details: [String?]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(name)
            let detail = details.compactMap(\.self).joined(separator: " · ")
            if !detail.isEmpty {
                Text(detail)
                    .font(.metadata)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("SpokenFood")
    }

    /// The weight, with nothing chosen while the match has none.
    private func wheel(_ match: FoodMatch) -> some View {
        let matched = match.amount?.grams.map { Int($0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
        return Picker("Amount", selection: Binding(get: { matched }, set: { grams in grams.map { amount.weigh($0) } })) {
            if matched == nil {
                Text("–").tag(Int?.none)
            }
            ForEach(Self.stops(with: matched), id: \.self) { grams in
                Text(MealText.grams(Double(grams))).tag(Int?.some(grams))
            }
        }
        .pickerStyle(.wheel)
        .frame(height: 110)
        .accessibilityIdentifier("SpokenGrams")
    }

    /// One row for each, none chosen.
    private func choice(_ titles: [String], pick: @escaping (Int) -> Void) -> some View {
        Picker("Which one?", selection: Binding(get: { Int?.none }, set: { index in index.map(pick) })) {
            ForEach(titles.indices, id: \.self) { index in
                Text(titles[index]).tag(Int?.some(index))
            }
        }
        .pickerStyle(.inline)
        .accessibilityIdentifier("SpokenChoice")
    }
}
