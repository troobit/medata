import Foundation

/// A remote answer as it is applied to a meal: the payload of the one `remote` correction (12.4).
public struct RemoteApplication: Sendable, Codable, Equatable {
    /// Whole or named (12.12).
    public var way: RemoteWay
    /// The selected entry's tag as it stood when the answer was made (12.11).
    public var tag: String
    /// The answer for each numbered food.
    public var foods: [RemoteFood]
    /// Foods the outlines missed. They become rows only when the answer is applied whole.
    public var added: [RemoteFood]

    public init(way: RemoteWay, tag: String, foods: [RemoteFood], added: [RemoteFood] = []) {
        self.way = way
        self.tag = tag
        self.foods = foods
        self.added = added
    }

    /// The way an answer of the model is applied before the review: that of the higher of the
    /// model's entries placed above the chosen method's. Nothing where none is, and the answer is
    /// then held (12.4).
    public static func decide(order: PathOrder, chosen: MethodName?, model: String) -> RemoteWay? {
        way(of: model, in: order.entries.prefix { $0.name != chosen })
    }

    /// The way `Use <model tag>` applies a held answer: that of the model's highest entry
    /// anywhere in the order, or whole where the order holds none (12.4).
    public static func wayWhenUsed(order: PathOrder, model: String) -> RemoteWay {
        way(of: model, in: order.entries[...]) ?? .whole
    }

    private static func way(of model: String, in entries: ArraySlice<OrderEntry>) -> RemoteWay? {
        for case .remote(model, let way) in entries { return way }
        return nil
    }
}

/// One food of a remote answer.
public struct RemoteFood: Sendable, Codable, Equatable {
    /// The row it answers; nothing for a food the outlines missed. After a refusal there are no
    /// outlines, and each food carries the number of the row it became (12.8).
    public var number: Int?
    public var name: String
    /// The closest food in the food list, by its key, or none.
    public var closest: String?
    public var grams: Double
    public var carbohydrate: Double
    /// For a food the outlines missed: its outline, as points in the photo's unit square.
    public var outline: [PixelPoint]?

    public init(number: Int?, name: String, closest: String?, grams: Double, carbohydrate: Double, outline: [PixelPoint]? = nil) {
        self.number = number
        self.name = name
        self.closest = closest
        self.grams = grams
        self.carbohydrate = carbohydrate
        self.outline = outline
    }
}
