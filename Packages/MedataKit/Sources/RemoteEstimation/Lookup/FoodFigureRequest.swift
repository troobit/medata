import Foundation

/// What a remote model is asked about a food: fixed instructions and one line naming the food and
/// the place (lookup design, Online). No amount is sent: Medata does the arithmetic (2.5).
public struct FoodFigureRequest: Sendable, Equatable {
    /// The version of the wording: it changes whenever `instructions`, `message` or `schema` does.
    public static let wording = "1"

    public var food: String
    public var place: String?

    public init(food: String, place: String?) {
        self.food = food
        self.place = place
    }

    public var instructions: String {
        """
        You find the nutrition figures of one food. The message names the food and may name the place it was bought: a shop, café, pub \
        or maker.

        Search the web for the figures the food's maker or seller publishes, at the place named where one is. Answer with one JSON \
        object holding one list, `foods`, with one entry for each size or version of that food you find, best match first, and no \
        entry for any other food. Each entry has:
        - `name`: the food's name as the page gives it.
        - `publisher`: the name of whoever publishes the page.
        - `page`: the https address of the page you read the figures on.
        - `carbohydrate`: grams of carbohydrate, without fibre.
        - `protein` and `fat`: grams, or null where the page gives none.
        - `per`: `100 g` where the figures are for 100 g or 100 ml, and `serving` where they are for one serving or dish.
        - `serving_grams`: the weight of one serving in grams, or null where the page does not state it.

        Give the figures as the page gives them, not worked out for another amount. Where you find no such page, give one entry with \
        your own estimate: `page` null, and `publisher` the place named, or empty where none is.
        """
    }

    public var message: String {
        (["Food: \(food)"] + (place.map { ["Place: \($0)"] } ?? [])).joined(separator: "\n")
    }

    /// The answer's form as a JSON schema, in the part of the language both providers accept.
    public static let schema = """
        {"type":"object","additionalProperties":false,"required":["foods"],"properties":{"foods":{"type":"array","items":{\
        "type":"object","additionalProperties":false,\
        "required":["name","publisher","page","carbohydrate","protein","fat","per","serving_grams"],"properties":{\
        "name":{"type":"string"},"publisher":{"type":"string"},"page":{"type":["string","null"]},\
        "carbohydrate":{"type":"number"},"protein":{"type":["number","null"]},"fat":{"type":["number","null"]},\
        "per":{"type":"string","enum":["100 g","serving"]},"serving_grams":{"type":["number","null"]}}}}}}
        """
}
