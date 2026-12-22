/// The segmenter's classes in channel order (3.2; estimation design, Segmenter): the 25 solid foods,
/// then the 8 liquids, then background, `Unknown food` and unsupported liquid. A model, the food
/// database and training's tools are each refused when their food-list version differs from this
/// one's.
public enum FoodList {
    public static let version = "1"

    /// The food-list keys of the solids and the liquids, by class index.
    public static let keys = [
        "white_rice", "brown_rice", "pasta", "white_bread", "wholemeal_bread", "boiled_potato", "mashed_potato", "chips",
        "chicken", "beef", "pork", "white_fish", "egg", "cheese", "salad_leaves", "broccoli", "carrot", "peas",
        "baked_beans", "lentils", "apple", "banana", "tomato", "mixed_vegetables", "cereal",
        "water", "coffee", "tea", "milk", "fruit_juice", "soup", "beer", "wine",
    ]

    static let solidCount = 25

    public static let background = 33
    public static let unknownFood = 34
    public static let unsupportedLiquid = 35
    public static let classCount = 36

    /// Solid or liquid for a food of the list; nil for the three special classes.
    public static func kind(of index: Int) -> FoodKind? {
        switch index {
        case 0..<solidCount: .solid
        case solidCount..<keys.count: .liquid
        default: nil
        }
    }

    /// Whether a class is part of a photo's food area: a food of the list or `Unknown food`.
    public static func isFoodArea(_ index: Int) -> Bool {
        index < keys.count || index == unknownFood
    }
}
