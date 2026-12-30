import Foundation

/// What a model is asked about a food: fixed instructions and one line naming the food and the place
/// (lookup design, Online).
public struct FoodFigureRequest: Sendable, Equatable {
    /// The version of the wording. It changes whenever the text below, `message` or `schema` does.
    public static let wording = "1"

    public var food: String
    public var place: String?

    public init(food: String, place: String? = nil) {
        self.food = food
        self.place = place
    }

    /// The model copies figures and Medata does the arithmetic (lookup 2.5).
    public var instructions: String {
        """
        You find the published nutrition figures of one food. The message names the food and may name the place that sells it. The \
        figures are used to work out an insulin dose, so a wrong one does harm.

        Search the web for the page where the food's maker or seller publishes its nutrition figures: the place's own page where a \
        place is named. Prefer the page for the United Kingdom or Ireland.

        Answer with one JSON object holding one list, `foods`, with an entry for each food on that page that the message can mean, the \
        closest first. Most often that is one. Each entry has:
        - `name`: the food's name as the page gives it.
        - `publisher`: the name of the maker or seller whose figures they are.
        - `page`: the full https address of the page you read the figures on.
        - `carbohydrate`, `protein`, `fat`: the grams the page gives, copied and not worked out. `protein` and `fat` are null where the \
        page does not give them.
        - `per`: what those figures are for, `100 g` or `serving`. For a drink, `100 g` also stands for 100 ml.
        - `serving_grams`: the weight of one serving in grams where the page gives it, otherwise null.

        Leave out a food whose carbohydrate the page does not give. Where you find no such page, answer with one entry of your own \
        estimate, with `page` null and `publisher` empty. Never give a page you did not read.
        """
    }

    public var message: String {
        "Food: \(food)" + (place.map { "\nPlace: \($0)" } ?? "")
    }

    /// The answer's form as a JSON schema, in the part of the language both providers accept.
    public static let schema = """
    {
      "type": "object",
      "additionalProperties": false,
      "required": ["foods"],
      "properties": {
        "foods": {
          "type": "array",
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": ["name", "publisher", "page", "carbohydrate", "protein", "fat", "per", "serving_grams"],
            "properties": {
              "name": {"type": "string"},
              "publisher": {"type": "string"},
              "page": {"type": ["string", "null"]},
              "carbohydrate": {"type": "number"},
              "protein": {"type": ["number", "null"]},
              "fat": {"type": ["number", "null"]},
              "per": {"type": "string", "enum": ["100 g", "serving"]},
              "serving_grams": {"type": ["number", "null"]}
            }
          }
        }
      }
    }
    """
}

/// A model's answer in the form of `FoodFigureRequest.schema`.
struct FoodFigureAnswer: Decodable {
    struct Food: Decodable {
        enum Basis: String, Decodable {
            case hundredGrams = "100 g"
            case serving
        }

        var name: String
        var publisher: String?
        var page: String?
        var carbohydrate: Double?
        var protein: Double?
        var fat: Double?
        var per: Basis
        var servingGrams: Double?

        enum CodingKeys: String, CodingKey {
            case name, publisher, page, carbohydrate, protein, fat, per
            case servingGrams = "serving_grams"
        }
    }

    var foods: [Food]
}
