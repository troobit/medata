import Foundation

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

/// Why a remote answer is invalid (12.3).
public enum RemoteAnswerRejection: Error, Equatable {
    case unparsable
    /// A number that was not drawn on the photo.
    case unsentNumber(Int)
    /// A number drawn on the photo that the answer leaves out.
    case missingNumber(Int)
    case repeatedNumber(Int)
    case emptyName
    /// A `closest` that is not a key of the food list.
    case unknownFood(String)
    /// Grams not finite, negative or above 9,999.
    case grams
    /// Carbohydrate not finite, negative or above 9,999.
    case carbohydrate
    case carbohydrateAboveGrams
    /// An added food's outline of fewer than three points, or with a point outside the unit square.
    case outline
}

extension RemoteAnswer {
    /// The most grams a food or its carbohydrate may be (12.3, 10.8).
    public static let maximumGrams = 9999.0

    /// The answer a model's text gives, where it is valid for a request that numbered `numbers` on
    /// the photo (12.3): it parses as the instructions' JSON object, optionally inside one Markdown
    /// code fence; every number is answered exactly once and no other; every name has text; every
    /// `closest` is a food-list key or null; grams and carbohydrate are finite, from 0 to 9,999,
    /// carbohydrate no more than grams; and each added food has an outline of at least three points
    /// in the unit square. `added` may be left out.
    public static func validate(_ text: String, numbers: Set<Int>) throws(RemoteAnswerRejection) -> RemoteAnswer {
        struct Wire: Decodable {
            var foods: [RemoteFood]
            var added: [RemoteFood]?
        }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(unfenced(text).utf8)) else { throw .unparsable }
        var answered: Set<Int> = []
        var foods: [RemoteFood] = []
        for var food in wire.foods {
            guard let number = food.number else { throw .unparsable }
            guard numbers.contains(number) else { throw .unsentNumber(number) }
            guard answered.insert(number).inserted else { throw .repeatedNumber(number) }
            food.outline = nil
            try check(food)
            foods.append(food)
        }
        if let missing = numbers.subtracting(answered).min() { throw .missingNumber(missing) }
        var added: [RemoteFood] = []
        for var food in wire.added ?? [] {
            food.number = nil
            try check(food)
            guard let outline = food.outline, outline.count >= 3,
                  outline.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) })
            else { throw .outline }
            added.append(food)
        }
        return RemoteAnswer(foods: foods, added: added)
    }

    private static func check(_ food: RemoteFood) throws(RemoteAnswerRejection) {
        guard !food.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw .emptyName }
        if let closest = food.closest, !FoodList.keys.contains(closest) { throw .unknownFood(closest) }
        let allowed = 0...maximumGrams
        guard food.grams.isFinite, allowed.contains(food.grams) else { throw .grams }
        guard food.carbohydrate.isFinite, allowed.contains(food.carbohydrate) else { throw .carbohydrate }
        guard food.carbohydrate <= food.grams else { throw .carbohydrateAboveGrams }
    }

    /// The text inside one Markdown code fence that wraps the whole answer, or the text itself.
    private static func unfenced(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```"), trimmed.hasSuffix("```"), trimmed.count > 6,
              let firstLineEnd = trimmed.firstIndex(of: "\n")
        else { return trimmed }
        return String(trimmed[firstLineEnd..<trimmed.index(trimmed.endIndex, offsetBy: -3)])
    }
}
