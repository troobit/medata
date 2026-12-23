/// The foods the change-food sheet offers first (10.3, 10.4).
public struct Shortlist: Sendable, Equatable {
    /// Nothing for an empty shortlist, which has no section.
    public var heading: Heading?
    public var foods: [Food]

    public static let limit = 5

    /// The list foods the user chose for the row's estimated food in recorded meals, most recent
    /// first, then the row's other foods (3.8) in rank order. Repeats, the row's current food and
    /// foods of the other kind are dropped, and five are kept. An `Unknown food` row takes both kinds.
    /// An added row was not estimated, so it has neither and its shortlist is empty.
    public static func make(for row: MealState.Row, in estimate: Estimate, store: MealStore, db: FoodDatabase) -> Shortlist {
        guard let estimated = estimate.foods.first(where: { $0.number == row.number && !row.added }) else {
            return Shortlist(heading: nil, foods: [])
        }
        // A read that throws leaves the segmenter's other foods.
        let recent = (try? store.recentChoices(forEstimated: estimated.food)) ?? []
        return make(for: row, recent: recent, others: estimated.others.compactMap { db.food(at: $0.index)?.id }, db: db)
    }

    /// `recent` and `others` are food-list keys in the order each source gives them.
    public static func make(for row: MealState.Row, recent: [String], others: [String], db: FoodDatabase) -> Shortlist {
        var foods: [Food] = []
        var recentKept = 0
        for (key, isRecent) in recent.map({ ($0, true) }) + others.map({ ($0, false) }) where foods.count < limit {
            guard key != row.food, !foods.contains(where: { $0.id == key }), let food = db.food(key), isKind(food, of: row) else { continue }
            foods.append(food)
            if isRecent { recentKept += 1 }
        }
        let heading: Heading? = foods.isEmpty ? nil : recentKept == foods.count ? .recent : .suggested
        return Shortlist(heading: heading, foods: foods)
    }

    /// The foods `All foods` lists for a row: those of its kind, or every food for `Unknown food`.
    public static func allFoods(for row: MealState.Row, db: FoodDatabase) -> [Food] {
        db.foods.filter { isKind($0, of: row) }
    }

    private static func isKind(_ food: Food, of row: MealState.Row) -> Bool {
        switch row.kind {
        case .solid: food.kind == .solid
        case .liquid: food.kind == .liquid
        case .unknown: true
        }
    }
}
