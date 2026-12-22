/// A remote model's answer (12.3): a name, the closest food of the list or none, grams and
/// carbohydrate grams for each numbered food, and the same with an outline for each food the
/// outlines missed.
public struct RemoteAnswer: Sendable, Codable, Equatable {
    public var foods: [RemoteFood]
    public var added: [RemoteFood]

    public init(foods: [RemoteFood], added: [RemoteFood]) {
        self.foods = foods
        self.added = added
    }
}

/// One food of a remote answer.
public struct RemoteFood: Sendable, Codable, Equatable {
    /// The row it answers for; nil for a food the outlines missed.
    public var number: Int?
    public var name: String
    /// A food-list key.
    public var closest: String?
    public var grams: Double
    public var carbohydrate: Double
    /// For a food the outlines missed: at least three points in the photo's unit square.
    public var outline: [OutlinePoint]?

    public init(number: Int?, name: String, closest: String?, grams: Double, carbohydrate: Double, outline: [OutlinePoint]?) {
        self.number = number
        self.name = name
        self.closest = closest
        self.grams = grams
        self.carbohydrate = carbohydrate
        self.outline = outline
    }
}

/// A point in a photo's unit square: (0, 0) its top-left corner and (1, 1) its bottom-right.
public struct OutlinePoint: Sendable, Codable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A remote answer as applied to a meal: one correction for the whole answer (12.4), in one way
/// (12.12), carrying the model's tag as it stood when the answer was made (12.11).
public struct RemoteApplication: Sendable, Codable, Equatable {
    public var way: RemoteWay
    /// Lowercase, as `sonnet5.5`.
    public var tag: String
    public var answer: RemoteAnswer

    public init(way: RemoteWay, tag: String, answer: RemoteAnswer) {
        self.way = way
        self.tag = tag
        self.answer = answer
    }
}
