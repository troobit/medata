import Foundation
import Testing
@testable import Estimation

/// `FoodList` and `FoodDatabase` (estimation 3.2, 5.3 to 5.6).
struct FoodDatabaseTests {
    // MARK: Food list

    @Test func theFoodListHoldsTheSolidsThenTheLiquidsInTheOrderOf3Point2() {
        let solids = [
            "white_rice", "brown_rice", "pasta", "white_bread", "wholemeal_bread", "boiled_potato", "mashed_potato", "chips",
            "chicken", "beef", "pork", "white_fish", "egg", "cheese", "salad_leaves", "broccoli", "carrot", "peas",
            "baked_beans", "lentils", "apple", "banana", "tomato", "mixed_vegetables", "cereal", "breaded_chicken", "cordon_bleu",
            "breaded_fish", "salmon", "prawns", "sausages", "bacon", "ham", "salami", "tofu", "yoghurt", "hummus", "avocado",
            "strawberries", "blueberries", "raspberries", "grapes", "orange", "pear", "kiwi", "melon", "mango", "pineapple",
            "peach", "plum", "cherries", "fruit_salad", "lemon", "green_beans", "cucumber", "pepper", "onion", "mushrooms",
            "courgette", "aubergine", "cauliflower", "cabbage", "sweetcorn", "asparagus", "beetroot", "spinach", "sweet_potato",
            "pumpkin", "olives", "nuts", "chickpeas", "kidney_beans", "couscous", "quinoa", "risotto", "noodles", "lasagne",
            "pizza", "burger", "sushi", "curry", "croissant", "biscuits", "cake", "fruit_pie", "quiche", "ice_cream",
            "chocolate", "crisps", "pancakes", "flatbread", "crackers", "dried_fruit",
        ]
        let liquids = ["water", "coffee", "tea", "milk", "fruit_juice", "soup", "beer", "wine"]
        #expect(FoodList.foods.map(\.key) == solids + liquids)
        #expect(FoodList.foods.prefix(solids.count).allSatisfy { $0.kind == .solid })
        #expect(FoodList.foods.suffix(liquids.count).allSatisfy { $0.kind == .liquid })
        #expect(Set(FoodList.foods.map(\.key)).count == FoodList.foods.count)
    }

    @Test func theSpecialClassesFollowTheFoodsAndTheListHasAVersion() {
        let foods = FoodList.foods.count
        #expect(FoodList.background == foods)
        #expect(FoodList.unknownFood == foods + 1)
        #expect(FoodList.unsupportedLiquid == foods + 2)
        #expect(FoodList.classCount == foods + 3)
        #expect(FoodList.channelNames.count == FoodList.classCount)
        #expect(FoodList.channelNames[foods...] == ["background", "unknown_food", "unsupported_liquid"])
        // A mask holds a class in one byte.
        #expect(FoodList.classCount <= 256)
        #expect(!FoodList.version.isEmpty)
    }

    @Test func aClassIsFoodAreaWhenItIsAListFoodOrUnknownFood() {
        #expect(FoodList.isFoodArea(0))
        #expect(FoodList.isFoodArea(FoodList.foods.count - 1))
        #expect(FoodList.isFoodArea(FoodList.unknownFood))
        #expect(!FoodList.isFoodArea(FoodList.background))
        #expect(!FoodList.isFoodArea(FoodList.unsupportedLiquid))
        #expect(FoodList.kind(of: FoodList["white_rice"]) == .solid)
        #expect(FoodList.kind(of: FoodList["wine"]) == .liquid)
        #expect(FoodList.kind(of: FoodList.unknownFood) == nil)
        #expect(FoodList.index(of: "pasta") == 2)
        #expect(FoodList.index(of: "background") == nil)
    }

    // MARK: Food database

    @Test func everyFoodListEntryIsInTheFixtureWithEveryValueAndItsSource() throws {
        let database = try FoodDatabase.load(Fixtures.foodDatabaseData())
        #expect(database.foodListVersion == FoodList.version)
        #expect(!database.edition.isEmpty)
        #expect(database.foods.map(\.id) == FoodList.foods.map(\.key))
        for (food, entry) in zip(database.foods, FoodList.foods) {
            #expect(food.kind == entry.kind)
            #expect(!food.name.isEmpty)
            #expect(food.density.value > 0)
            for sourced in [food.density, food.energy, food.carbohydrate, food.protein, food.fat, food.fibre] {
                #expect(sourced.value >= 0 && sourced.value.isFinite)
                #expect(!sourced.source.isEmpty, "\(food.id) has a value with no source")
            }
        }
    }

    /// 5.3: every composition value is traced by its record, as `CoFID 2021, 11-720`.
    @Test func everyCompositionValueNamesItsRecordAfterItsTable() throws {
        for food in try Fixtures.foodDatabase().foods {
            for sourced in [food.energy, food.carbohydrate, food.protein, food.fat, food.fibre] {
                let record = /(CoFID 2021, .*\d\d-\d{3,4}|Australian Food Composition Database Release 3, F\d{6}|USDA SR Legacy, \d+)/
                #expect(sourced.source.wholeMatch(of: record) != nil, "\(food.id): \(sourced.source)")
            }
        }
    }

    /// A source works energy out from the other three, so a value from another record shows here.
    @Test func energyFollowsFromProteinFatAndCarbohydrate() throws {
        for food in try Fixtures.foodDatabase().foods where !["beer", "wine"].contains(food.id) {
            let energy = 17 * food.protein.value + 37 * food.fat.value + 16 * food.carbohydrate.value
            #expect(abs(food.energy.value - energy) <= max(4, 0.03 * energy), "\(food.id): \(food.energy.value) kJ, worked out \(energy)")
        }
    }

    @Test func cerealAndPastaAreAsServed() throws {
        let database = try Fixtures.foodDatabase()
        #expect(database.food("cereal")?.carbohydrate.value == 20)
        #expect(database.food("pasta")?.carbohydrate.value == 32.9)
    }

    @Test func aServingIsOptional() throws {
        let database = try FoodDatabase.load(Fixtures.foodDatabaseData())
        let bread = try #require(database.food("white_bread"))
        #expect(bread.serving == Serving(unit: "slice", plural: "slices", gramsPerUnit: 36, step: 0.5))
        #expect(try #require(database.food("water")).serving == nil)
        #expect(database.food(at: 3) == bread)
        #expect(database.food(at: FoodList.unknownFood) == nil)
    }

    @Test func aFileForAnotherFoodListFailsToLoad() throws {
        var object = try #require(JSONSerialization.jsonObject(with: Fixtures.foodDatabaseData()) as? [String: Any])
        object["food_list_version"] = "another"
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: FoodDatabaseError.foodListVersion(file: "another", estimator: FoodList.version)) {
            try FoodDatabase.load(data)
        }
    }

    @Test func aFileWhoseFoodsAreNotTheFoodListsFailsToLoad() throws {
        var object = try #require(JSONSerialization.jsonObject(with: Fixtures.foodDatabaseData()) as? [String: Any])
        var foods = try #require(object["foods"] as? [[String: Any]])
        foods.swapAt(0, 1)
        object["foods"] = foods
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: FoodDatabaseError.foodsDiffer) { try FoodDatabase.load(data) }
    }

    @Test func decodingReadsSnakeCaseKeys() throws {
        let json = """
        {"edition": "e1", "food_list_version": "v", "sources": [{"dataset": "cofid", "version": "2021"}],
         "calibration": {"code_commit": "abc", "datasets": ["d"], "samples_sha256": "s", "split_seed": 7, "estimator_commit": "def"},
         "licence": [{"sources": [], "strictest": [], "note": "licence not recorded"}],
         "foods": [{"id": "white_rice", "name": "White rice", "kind": "solid",
           "density": {"value": 0.73, "source": "a"}, "energy": {"value": 580, "source": "b"},
           "carbohydrate": {"value": 32, "source": "c", "conversion": "by difference less fibre, × 1.1"},
           "protein": {"value": 2.7, "source": "d"}, "fat": {"value": 0.3, "source": "e"}, "fibre": {"value": 0.1, "source": "f"},
           "serving": {"unit": "spoon", "plural": "spoons", "grams_per_unit": 50, "step": 1},
           "calibration": {"depth": {"factor": 0.9, "status": "calibrated", "device_verified": true}}}]}
        """
        let database = try FoodDatabase.decode(Data(json.utf8))
        #expect(database.foodListVersion == "v")
        #expect(database.sources == [SourceTable(dataset: "cofid", version: "2021")])
        #expect(database.calibration == CalibrationLineage(codeCommit: "abc", datasets: ["d"], samplesSHA256: "s", splitSeed: 7, estimatorCommit: "def"))
        let rice = try #require(database.foods.first)
        #expect(rice.serving?.gramsPerUnit == 50)
        #expect(rice.calibration["depth"] == CalibrationFactor(factor: 0.9, status: .calibrated, deviceVerified: true))
        #expect(rice.carbohydrate.conversion == "by difference less fibre, × 1.1")
        #expect(rice.density.conversion == nil)
    }

    @Test func aSourcedValuesConversionSurvivesARoundTrip() throws {
        let value = Sourced(value: 32.0, source: "USDA SR Legacy 20045", conversion: "by difference less fibre")
        let decoded = try JSONDecoder().decode(Sourced<Double>.self, from: JSONEncoder().encode(value))
        #expect(decoded == value)

        var database = try FoodDatabase.load(Fixtures.foodDatabaseData())
        database.foods[0].carbohydrate.conversion = "by difference less fibre"
        database.foods[0].calibration["depth+fused"] = CalibrationFactor(factor: 1.1, status: .uncalibrated, deviceVerified: false)
        let again = try FoodDatabase.load(database.encoded())
        #expect(again == database)
        // Method names are data, not keys the coder may rewrite.
        #expect(again.foods[0].calibration["depth+fused"]?.factor == 1.1)
    }

    @Test func theFixtureEncodesBackToItsOwnMembers() throws {
        let data = try Fixtures.foodDatabaseData()
        let database = try FoodDatabase.load(data)
        let original = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let encoded = try #require(JSONSerialization.jsonObject(with: database.encoded()) as? NSDictionary)
        #expect(original == encoded)
    }
}

enum Fixtures {
    static func foodDatabaseData() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "FoodDatabase", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    static func foodDatabase() throws -> FoodDatabase {
        try FoodDatabase.load(foodDatabaseData())
    }
}
