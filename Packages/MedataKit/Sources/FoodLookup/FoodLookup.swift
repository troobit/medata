import Foundation

/// How much of a food was eaten, as the user said it (lookup 1.1).
public enum FoodAmount: Sendable, Equatable {
    case grams(Double)
    /// `two slices` is 2 of `slice`; `two muffins` is 2 of nil, the food's own usual serving.
    case count(Double, of: String?)
}

/// One food to look up, in the user's words without its amount.
public struct FoodQuestion: Sendable, Equatable {
    public var food: String
    public var amount: FoodAmount?

    public init(food: String, amount: FoodAmount? = nil) {
        self.food = food
        self.amount = amount
    }
}

/// Where a figure was found (lookup 2.2, 2.7).
public struct FoodSource: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable {
        case quickAdd, table, publisher
        /// A remote model's answer, with the page it read.
        case model
        /// A remote model's own estimate, with no page.
        case estimate
    }

    public var kind: Kind
    /// As it is shown: `Quick add`, `CoFID 2021`, the maker's or place's name, or the model's.
    public var name: String
    /// The page an online figure was read from.
    public var page: URL?
    /// When it was looked up.
    public var read: Date?

    public init(kind: Kind, name: String, page: URL? = nil, read: Date? = nil) {
        self.kind = kind
        self.name = name
        self.page = page
        self.read = read
    }
}

/// What a source says a food holds.
public enum NutrientFigure: Sendable, Equatable {
    case per100Grams(Double)
    case perServing(Double)
    /// A drink whose label gives its figures by volume; worked out from `MatchedAmount.millilitres`.
    case per100Millilitres(Double)
}

/// The amount a match is worked out for.
public struct MatchedAmount: Sendable, Equatable {
    /// 1 where the user gave no count.
    public var servings: Double
    /// All of it. Nil where the source gives carbohydrate for a serving or by volume, and no weight.
    public var grams: Double?
    /// Whether the user stated it; otherwise it is one usual serving (2.1).
    public var isStated: Bool
    /// Where the serving's size, or the density of a volume, is from; nil where the user's own amount needed neither.
    public var source: FoodSource?
    /// The volume of a drink asked for by volume, or labelled by it (1.3); nil otherwise.
    public var millilitres: Double?

    public init(servings: Double = 1, grams: Double?, isStated: Bool, source: FoodSource?, millilitres: Double? = nil) {
        self.servings = servings
        self.grams = grams
        self.isStated = isStated
        self.source = source
        self.millilitres = millilitres
    }
}

/// One food a source has, for the amount asked about.
public struct FoodMatch: Sendable, Equatable {
    public var food: String
    /// Carbohydrate.
    public var figure: NutrientFigure
    /// Nil where the carbohydrate's source gives none (2.6).
    public var proteinFigure: NutrientFigure?
    public var fatFigure: NutrientFigure?
    /// Grams of alcohol; nil where the carbohydrate's source gives none (2.8).
    public var alcoholFigure: NutrientFigure?
    public var source: FoodSource
    /// Nil where neither the user nor a source gives one (2.3).
    public var amount: MatchedAmount?

    public init(
        food: String, figure: NutrientFigure, protein: NutrientFigure? = nil, fat: NutrientFigure? = nil,
        alcohol: NutrientFigure? = nil, source: FoodSource, amount: MatchedAmount?
    ) {
        self.food = food
        self.figure = figure
        proteinFigure = protein
        fatFigure = fat
        alcoholFigure = alcohol
        self.source = source
        self.amount = amount
    }

    /// Grams, not rounded; nil where the amount is missing (2.5).
    public var carbohydrate: Double? { grams(of: figure) }
    public var protein: Double? { proteinFigure.flatMap(grams) }
    public var fat: Double? { fatFigure.flatMap(grams) }
    /// Grams of alcohol, not rounded; a standard drink is 10 g.
    public var alcohol: Double? { alcoholFigure.flatMap(grams) }

    private func grams(of figure: NutrientFigure) -> Double? {
        guard let amount else { return nil }
        return switch figure {
        case .per100Grams(let value): amount.grams.map { $0 * value / 100 }
        case .perServing(let value): amount.servings * value
        case .per100Millilitres(let value): amount.millilitres.map { $0 * value / 100 }
        }
    }
}

/// The answer for one food.
public enum FoodAnswer: Sendable, Equatable {
    case match(FoodMatch)
    /// Several that differ by more than 10 g, the best first, for the user to choose from (2.4).
    case choice([FoodMatch])
    case none
}

/// The food lookup, whichever part of Medata asks (lookup 1.2).
public protocol FoodLookingUp: Sendable {
    /// One answer for each question, in their order. `place` is one the user named.
    func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer]
}
