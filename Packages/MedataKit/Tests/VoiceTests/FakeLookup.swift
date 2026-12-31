import FoodLookup

/// A lookup that gives set answers and counts what it was asked.
actor FakeLookup: FoodLookingUp {
    private var replies: [FoodAnswer]
    private(set) var asked: [FoodQuestion] = []
    private(set) var places: [String?] = []

    /// The answers are given in turn, one for each call; the last is given to every call after it.
    init(_ replies: FoodAnswer...) {
        self.replies = replies
    }

    func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
        asked += questions
        places.append(place)
        let reply = replies.count > 1 ? replies.removeFirst() : replies.first ?? .none
        return questions.map { _ in reply }
    }
}

extension FoodMatch {
    static let table = FoodSource(kind: .table, name: "CoFID 2021")

    /// A food of the table, per 100 g, with the weight eaten; nil grams is a food with no usual serving.
    static func food(
        _ name: String, carbs: Double, protein: Double? = nil, fat: Double? = nil, grams: Double?, stated: Bool = false
    ) -> FoodMatch {
        FoodMatch(
            food: name, figure: .per100Grams(carbs), protein: protein.map { .per100Grams($0) }, fat: fat.map { .per100Grams($0) },
            source: table, amount: grams.map { MatchedAmount(grams: $0, isStated: stated, source: stated ? nil : table) }
        )
    }

    /// The lookup's match for a quick add of that name.
    static func quickAdd(_ name: String, carbs: Double, servings: Double = 1) -> FoodMatch {
        FoodMatch(
            food: name, figure: .perServing(carbs), source: FoodSource(kind: .quickAdd, name: "Quick add"),
            amount: MatchedAmount(servings: servings, grams: nil, isStated: servings != 1, source: nil)
        )
    }
}
