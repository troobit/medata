import Foundation

/// A remote model's valid answer (12.3): the food for each number sent, and any the outlines missed.
public struct RemoteAnswer: Sendable, Codable, Equatable {
    public var foods: [RemoteFood]
    /// Each with its outline, in the photo's unit square.
    public var added: [RemoteFood]

    public init(foods: [RemoteFood], added: [RemoteFood] = []) {
        self.foods = foods
        self.added = added
    }

    enum CodingKeys: String, CodingKey {
        case foods, added
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        foods = try container.decode([RemoteFood].self, forKey: .foods)
        added = try container.decodeIfPresent([RemoteFood].self, forKey: .added) ?? []
    }

    /// Why an answer is invalid.
    enum Invalid: Error, Equatable {
        case unparsable, number, name, closest, amount, outline
        /// It names no food at all.
        case empty
    }

    /// The most grams an answer may give a food.
    static let mostGrams = 9999.0

    /// The answer in a model's text to a request that sent `numbers`. Outlines are in the unit
    /// square of the image sent.
    static func validate(_ text: String, numbers: [Int]) throws -> RemoteAnswer {
        guard var answer = try? JSONDecoder().decode(RemoteAnswer.self, from: Data(text.utf8)) else { throw Invalid.unparsable }
        try answer.check(numbers: numbers)
        for index in answer.foods.indices { answer.foods[index].outline = nil }
        for index in answer.added.indices { answer.added[index].number = nil }
        return answer
    }

    func check(numbers: [Int]) throws {
        guard !(foods.isEmpty && added.isEmpty) else { throw Invalid.empty }
        guard foods.compactMap(\.number).sorted() == numbers.sorted(), foods.allSatisfy({ $0.number != nil }) else { throw Invalid.number }
        for food in foods + added {
            guard !food.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Invalid.name }
            if let closest = food.closest, FoodList.index(of: closest) == nil { throw Invalid.closest }
            for value in [food.grams, food.carbohydrate] {
                guard value.isFinite, (0...Self.mostGrams).contains(value) else { throw Invalid.amount }
            }
            guard food.carbohydrate <= food.grams else { throw Invalid.amount }
        }
        for food in added {
            guard let outline = food.outline, outline.count >= 3, outline.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else {
                throw Invalid.outline
            }
        }
    }

    /// The answer with its outlines turned from the upright image sent to the photo as it is kept.
    func turned(from orientation: Orientation) -> RemoteAnswer {
        let square = PixelSize(width: 1, height: 1)
        var answer = self
        for index in answer.added.indices {
            answer.added[index].outline = answer.added[index].outline?.map { orientation.photo($0, in: square) }
        }
        return answer
    }

    /// The answer's form as a JSON schema, in the part of the language both providers accept:
    /// every property is required and nothing else is allowed. Ranges are `check`'s.
    public static let schema = """
    {
      "type": "object",
      "additionalProperties": false,
      "required": ["foods", "added"],
      "properties": {
        "foods": {
          "type": "array",
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": ["number", "name", "closest", "grams", "carbohydrate"],
            "properties": {
              "number": {"type": "integer"},
              "name": {"type": "string"},
              "closest": {"type": ["string", "null"]},
              "grams": {"type": "number"},
              "carbohydrate": {"type": "number"}
            }
          }
        },
        "added": {
          "type": "array",
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": ["name", "closest", "grams", "carbohydrate", "outline"],
            "properties": {
              "name": {"type": "string"},
              "closest": {"type": ["string", "null"]},
              "grams": {"type": "number"},
              "carbohydrate": {"type": "number"},
              "outline": {
                "type": "array",
                "items": {
                  "type": "object",
                  "additionalProperties": false,
                  "required": ["x", "y"],
                  "properties": {"x": {"type": "number"}, "y": {"type": "number"}}
                }
              }
            }
          }
        }
      }
    }
    """
}
