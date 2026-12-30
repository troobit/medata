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

    /// The file's foods that are not in the food list.
    private func further() throws -> ArraySlice<Food> {
        try Fixtures.foodDatabase().foods.dropFirst(FoodList.foods.count)
    }

    @Test func theFoodListsFoodsComeFirstEachWithEveryValueAndItsSource() throws {
        let database = try FoodDatabase.load(Fixtures.foodDatabaseData())
        #expect(database.foodListVersion == FoodList.version)
        #expect(!database.edition.isEmpty)
        #expect(database.foods.prefix(FoodList.foods.count).map(\.id) == FoodList.foods.map(\.key))
        for (food, entry) in zip(database.foods, FoodList.foods) {
            #expect(food.kind == entry.kind)
            for sourced in try [food.density, food.energy, food.carbohydrate, food.protein, food.fat, #require(food.fibre)] {
                #expect(!sourced.source.isEmpty, "\(food.id) has a value with no source")
            }
        }
        for food in database.foods {
            #expect(!food.name.isEmpty)
            #expect(food.density.value > 0)
            for sourced in [food.density, food.energy, food.carbohydrate, food.protein, food.fat, food.fibre].compactMap(\.self) {
                #expect(sourced.value >= 0 && sourced.value.isFinite, "\(food.id)")
            }
        }
    }

    /// 5.3, 5.5: every other CoFID food eaten as its record describes it.
    @Test func theFurtherFoodsFollowByName() throws {
        let foods = try further()
        #expect((1900...2300).contains(foods.count))
        #expect(foods.map(\.id) == FoodIndex(foods).foods().map(\.id))
        #expect(try Set(Fixtures.foodDatabase().foods.map(\.id)).count == FoodList.foods.count + foods.count)
        #expect(Set(foods.map { $0.name.lowercased() }).count == foods.count)
        for food in foods {
            let record = "CoFID 2021, " + food.id.dropFirst("cofid_".count).replacing("_", with: "-")
            #expect(food.id.wholeMatch(of: /cofid_\d\d_\d{3,4}/) != nil, "\(food.id)")
            #expect([food.energy, food.carbohydrate, food.protein, food.fat].allSatisfy { $0.source == record }, "\(food.id)")
            #expect(food.fibre == nil || food.fibre?.source == record, "\(food.id)")
            #expect(!food.density.source.isEmpty, "\(food.id)")
            #expect(!food.name.contains("  ") && food.calibration.isEmpty, "\(food.id)")
        }
    }

    @Test func aFurtherFoodHasItsRecordsValuesAndTheMiddleDensityOfTheFoodsLikeIt() throws {
        let database = try Fixtures.foodDatabase()
        let naan = try #require(database.food("cofid_11_973"))
        #expect(naan.name == "Bread, naan, retail" && naan.kind == .solid)
        #expect([naan.energy, naan.carbohydrate, naan.protein, naan.fat].map(\.value) == [1206, 50.2, 7.8, 7.3])
        #expect(naan.density == Sourced(value: 0.574, source: "density of Flatbread"))
        // CoFID gives this code to two foods. The list's aubergine is the other.
        #expect(database.food("cofid_13_669")?.name == "Watercress, raw")
        // A record with no value for fibre.
        #expect(try #require(database.food("cofid_14_870")).fibre == nil)
    }

    /// The numbers after the food list's are of classes that are no food, whatever the file holds there.
    @Test func aClassPastTheFoodListHasNoFood() throws {
        let database = try Fixtures.foodDatabase()
        #expect(database.food(at: FoodList.foods.count - 1)?.id == "wine")
        for index in [-1, FoodList.background, FoodList.unknownFood, FoodList.unsupportedLiquid] {
            #expect(database.foods.indices.contains(index) == (index > 0))
            #expect(database.food(at: index) == nil)
        }
    }

    /// 5.3: every composition value is traced by its record, as `CoFID 2021, 11-720`.
    @Test func everyCompositionValueNamesItsRecordAfterItsTable() throws {
        for food in try Fixtures.foodDatabase().foods {
            for sourced in [food.energy, food.carbohydrate, food.protein, food.fat, food.fibre].compactMap(\.self) {
                let record = /(CoFID 2021, .*\d\d-\d{3,4}|Australian Food Composition Database Release 3, F\d{6}|USDA SR Legacy, \d+)/
                #expect(sourced.source.wholeMatch(of: record) != nil, "\(food.id): \(sourced.source)")
            }
        }
    }

    /// A source works energy out from the other three, so a value from another record shows here.
    /// A further food's values are all from one record, and CoFID counts alcohol and acids too.
    @Test func energyFollowsFromProteinFatAndCarbohydrate() throws {
        for food in try Fixtures.foodDatabase().foods.prefix(FoodList.foods.count) where !["beer", "wine"].contains(food.id) {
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
        #expect(bread.serving == Serving(
            unit: "slice", plural: "slices", gramsPerUnit: 36, step: 0.5, source: "BDA Food Fact Sheet: Portion sizes April 2021, Bread"
        ))
        #expect(try #require(database.food("water")).serving == nil)
        #expect(database.food(at: 3) == bread)
    }

    /// Lookup 2.2: a weight names the table it was published in.
    @Test func everyServingAndUsualServingNamesItsSource() throws {
        let tables = /(Irish Food Portion Sizes Database|BDA Food Fact Sheet|Food Portion Sizes|USDA)[^\n]*/
        for food in try Fixtures.foodDatabase().foods {
            if let serving = food.serving {
                #expect(serving.source.wholeMatch(of: tables) != nil && serving.gramsPerUnit > 0, "\(food.id)")
            }
            if let usual = food.usual {
                // A usual serving names its record too, after the table's name.
                #expect(usual.source.wholeMatch(of: tables) != nil && usual.source.contains(", ") && usual.value > 0, "\(food.id)")
            }
        }
    }

    @Test func theFoodsOfTheLookupHaveTheirPublishedServings() throws {
        let database = try Fixtures.foodDatabase()
        let irish = "Irish Food Portion Sizes Database First edition, 2013, "
        for (id, grams, record) in [
            ("cofid_11_737", 100.0, "Muffins"), ("cofid_11_738", 100, "Muffins"), ("cofid_11_849", 88, "Doughnuts"),
            ("cofid_11_850", 88, "Doughnuts"), ("cofid_11_970", 80, "Bagels"), ("cofid_11_1106", 210, "Porridge"),
            ("banana", 100, "Bananas, flesh only"), ("orange", 132, "Oranges, flesh only"), ("mashed_potato", 175, "Potatoes, mashed"),
            ("boiled_potato", 181, "Potatoes, boiled"), ("chips", 150, "Chips/wedges"), ("cofid_11_742", 45, "Cornflakes"),
            ("cofid_11_780", 75, "Muesli"), ("baked_beans", 120, "Baked beans in tomato sauce"), ("ice_cream", 72, "Ice cream"),
            ("cofid_12_580", 200, "Rice pudding"), ("pancakes", 127, "Pancakes, sweet"), ("milk", 284, "Milk as a beverage"),
        ] {
            #expect(database.food(id)?.usual == Sourced(value: grams, source: irish + record), "\(id)")
        }
        for id in ["apple", "egg", "pear", "kiwi", "plum", "yoghurt", "crisps"] {
            let food = try #require(database.food(id))
            #expect(food.usual?.value == food.serving?.gramsPerUnit && food.usual?.source == food.serving?.source, "\(id)")
        }
        #expect(database.food("cofid_11_737")?.serving == Serving(unit: "muffin", plural: "muffins", gramsPerUnit: 100, step: 0.5, source: irish + "Muffins"))
        #expect(database.food("cofid_11_970")?.serving?.gramsPerUnit == 85)
        #expect(database.food("milk")?.serving == Serving(
            unit: "glass", plural: "glasses", gramsPerUnit: 200, step: 0.5, source: irish + "Milk as a beverage [Average glass milk = 200g]"
        ))
        for id in ["cofid_17_175", "cofid_17_179", "cofid_17_505"] {
            #expect(database.food(id)?.serving?.unit == "can" && database.food(id)?.usual?.value == 330, "\(id)")
        }
    }

    @Test func aServingsSourceAndAUsualServingSurviveARoundTrip() throws {
        var rice = try #require(try Fixtures.foodDatabase().food("white_rice"))
        rice.serving = Serving(unit: "spoon", plural: "spoons", gramsPerUnit: 50, step: 1, source: "a table, a record")
        rice.usual = Sourced(value: 180, source: "another")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(rice)
        let decoded = try JSONDecoder().decode(Food.self, from: data)
        #expect(decoded == rice)
        #expect(try encoder.encode(decoded) == data)
        rice.usual = nil
        let without = try encoder.encode(rice)
        #expect(!String(decoding: without, as: UTF8.self).contains("usual"))
        #expect(try JSONDecoder().decode(Food.self, from: without).usual == nil)
    }

    @Test func aFileForAnotherFoodListFailsToLoad() throws {
        var object = try #require(JSONSerialization.jsonObject(with: Fixtures.foodDatabaseData()) as? [String: Any])
        object["food_list_version"] = "another"
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: FoodDatabaseError.foodListVersion(file: "another", estimator: FoodList.version)) {
            try FoodDatabase.load(data)
        }
    }

    @Test func aFileWhoseFirstFoodsAreNotTheFoodListsFailsToLoad() throws {
        let database = try Fixtures.foodDatabase()
        func load(_ change: (inout [Food]) -> Void) throws -> FoodDatabase {
            var changed = database
            change(&changed.foods)
            return try FoodDatabase.load(changed.encoded())
        }
        #expect(throws: FoodDatabaseError.foodsDiffer) { try load { $0.swapAt(0, 1) } }
        #expect(throws: FoodDatabaseError.foodsDiffer) { try load { $0.remove(at: FoodList.foods.count - 1) } }
        #expect(throws: FoodDatabaseError.foodsDiffer) { try load { $0[0].kind = .liquid } }
        // The further foods may be any.
        #expect(try load { $0.removeLast() }.foods.count == database.foods.count - 1)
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
           "serving": {"unit": "spoon", "plural": "spoons", "grams_per_unit": 50, "step": 1, "source": "g"},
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
