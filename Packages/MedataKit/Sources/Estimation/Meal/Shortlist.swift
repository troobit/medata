/// The change-food sheet's shortlist (10.3, 10.4): at most five foods of the row's kind.
public struct Shortlist: Sendable, Equatable {
    public static let limit = 5

    /// `Recent` or `Suggested`; nil for an empty shortlist, which has no section.
    public var heading: Heading?
    public var foods: [Food]

    public init(heading: Heading?, foods: [Food]) {
        self.heading = heading
        self.foods = foods
    }

    /// The shortlist for `row`: first `recent`, the food-list keys the user chose for the row's
    /// estimated food in recorded meals, most recent first (`MealStore.recentChoices`); then the
    /// estimated food's other foods (3.8) in rank order. Repeats, the row's current food and foods of
    /// another kind are dropped. `Recent` when every entry came from `recent`, otherwise `Suggested`.
    public static func make(for row: MealRow, in state: MealState, recent: [String]) -> Shortlist {
        let kinds = kinds(of: row, in: state)
        let others = state.estimate.foods.first { $0.number == row.number }?.others ?? []
        let candidates = recent.compactMap { state.database.food($0).map { (food: $0, recent: true) } }
            + others.compactMap { state.database.food(classIndex: $0.classIndex).map { (food: $0, recent: false) } }
        var seen: Set<String> = row.current.food.map { [$0] } ?? []
        var foods: [Food] = []
        var allRecent = true
        for candidate in candidates where foods.count < limit && kinds.contains(candidate.food.kind) {
            guard seen.insert(candidate.food.id).inserted else { continue }
            foods.append(candidate.food)
            allRecent = allRecent && candidate.recent
        }
        return Shortlist(heading: foods.isEmpty ? nil : allRecent ? .recent : .suggested, foods: foods)
    }

    /// The kinds of food the sheet lists for `row` (10.3): its estimated food's, both for
    /// `Unknown food`, and for an added row its food's.
    public static func kinds(of row: MealRow, in state: MealState) -> Set<FoodKind> {
        if let estimated = state.estimate.foods.first(where: { $0.number == row.number }) {
            switch estimated.kind {
            case .solid: return [.solid]
            case .liquid: return [.liquid]
            case .unknown: return [.solid, .liquid]
            }
        }
        return row.current.food.flatMap(state.database.food).map { [$0.kind] } ?? [.solid, .liquid]
    }
}
