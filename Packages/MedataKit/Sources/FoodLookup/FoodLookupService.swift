import Foundation

/// One online source of figures. A further source is a further conformer, added to the list `AppData` gives the
/// service; no other source changes (3.3).
public protocol OnlineFoodSource: Sendable {
    /// Foods whose name holds the words; with a place, only that place's own. Empty on any failure,
    /// and where the source is not set up.
    func foods(named words: [String], place: [String]?) async -> [OnlineFood]
}

/// One food an online source has.
public struct OnlineFood: Sendable, Equatable {
    public var name: String
    /// Where its figures were published, with the page they were read from (2.2).
    public var source: FoodSource
    /// Carbohydrate.
    public var figure: NutrientFigure
    /// Nil where the source gives none (2.6).
    public var protein: NutrientFigure?
    public var fat: NutrientFigure?
    /// The serving the source states, in grams.
    public var servingGrams: Double?

    public init(
        name: String, source: FoodSource, figure: NutrientFigure, protein: NutrientFigure? = nil, fat: NutrientFigure? = nil,
        servingGrams: Double? = nil
    ) {
        self.name = name
        self.source = source
        self.figure = figure
        self.protein = protein
        self.fat = fat
        self.servingGrams = servingGrams
    }
}

/// Finds where the phone is, for a lookup that names no place (4.2).
public protocol PlaceFinding: Sendable {
    /// The shop, café or pub the phone is at, or nil.
    func place() async -> String?
}
