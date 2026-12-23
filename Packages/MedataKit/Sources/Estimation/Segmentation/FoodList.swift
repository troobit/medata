/// The food list (3.2) and the segmenter's class order: indices 0 to 24 the solid foods and 25 to
/// 32 the liquids, in the order of 3.2; 33 background; 34 `Unknown food`; 35 unsupported liquid.
/// A model and a food database are for this list when they carry this version.
public enum FoodList {
    public static let version = "2026-12-11.1"

    public struct Entry: Sendable, Equatable {
        /// The food-list key, which is the food's `id` in the food database.
        public var key: String
        public var kind: FoodKind
    }

    public static let foods: [Entry] = solids.map { Entry(key: $0, kind: .solid) } + liquids.map { Entry(key: $0, kind: .liquid) }

    public static let background = 33
    public static let unknownFood = 34
    public static let unsupportedLiquid = 35
    public static let classCount = 36

    /// The name `Unknown food` is shown by.
    public static let unknownFoodName = "Unknown food"

    /// Every class in order, as training's tools read them.
    public static let channelNames: [String] = foods.map(\.key) + ["background", "unknown_food", "unsupported_liquid"]

    /// Whether the class is a food in the list.
    public static func isListFood(_ index: Int) -> Bool {
        index >= 0 && index < foods.count
    }

    /// Whether a pixel of the class is part of a photo's food area: a food in the list or `Unknown food`.
    public static func isFoodArea(_ index: Int) -> Bool {
        isListFood(index) || index == unknownFood
    }

    /// Solid or liquid for a food in the list, and nothing for any other class.
    public static func kind(of index: Int) -> FoodKind? {
        isListFood(index) ? foods[index].kind : nil
    }

    public static func index(of key: String) -> Int? {
        foods.firstIndex { $0.key == key }
    }

    private static let solids = [
        "white_rice", "brown_rice", "pasta", "white_bread", "wholemeal_bread", "boiled_potato", "mashed_potato", "chips",
        "chicken", "beef", "pork", "white_fish", "egg", "cheese", "salad_leaves", "broccoli", "carrot", "peas",
        "baked_beans", "lentils", "apple", "banana", "tomato", "mixed_vegetables", "cereal",
    ]

    private static let liquids = ["water", "coffee", "tea", "milk", "fruit_juice", "soup", "beer", "wine"]
}
