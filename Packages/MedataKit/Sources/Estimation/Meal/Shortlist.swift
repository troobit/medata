/// The foods the change-food sheet offers first (10.3, 10.4).
public struct Shortlist: Sendable, Equatable {
    /// Nothing for an empty shortlist, which has no section.
    public var heading: Heading?
    public var foods: [Food]

    public static let limit = 5

    /// The foods the user chose for the row's estimated food in recorded meals, most recent
    /// first, then the row's other foods (3.8) in rank order. Repeats, the row's current food and
    /// foods of the other kind are dropped, and five are kept. An `Unknown food` row takes both kinds.
    /// An added row was not estimated, so it has neither and its shortlist is empty; a merged row
    /// takes those of its first part that was.
    public static func make(for row: MealState.ShownRow, in estimate: Estimate, store: MealStore, db: FoodDatabase) -> Shortlist {
        let first = row.parts.lazy.filter { !$0.added }.compactMap { part in estimate.foods.first { $0.number == part.number } }.first
        guard let estimated = first else {
            return Shortlist(heading: nil, foods: [])
        }
        // A read that throws leaves the segmenter's other foods.
        let recent = (try? store.recentChoices(forEstimated: estimated.food)) ?? []
        return make(for: row, recent: recent, others: estimated.others.compactMap { db.food(at: $0.index)?.id }, db: db)
    }

    /// `recent` and `others` are foods' identifiers in the order each source gives them.
    public static func make(for row: MealState.ShownRow, recent: [String], others: [String], db: FoodDatabase) -> Shortlist {
        var foods: [Food] = []
        var recentKept = 0
        for (key, isRecent) in recent.map({ ($0, true) }) + others.map({ ($0, false) }) where foods.count < limit {
            guard key != row.food, !foods.contains(where: { $0.id == key }), let food = db.food(key),
                  row.foodKind == nil || row.foodKind == food.kind else { continue }
            foods.append(food)
            if isRecent { recentKept += 1 }
        }
        let heading: Heading? = foods.isEmpty ? nil : recentKept == foods.count ? .recent : .suggested
        return Shortlist(heading: heading, foods: foods)
    }
}
