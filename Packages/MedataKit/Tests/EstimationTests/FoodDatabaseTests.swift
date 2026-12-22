import Foundation
import Platform
import Testing
@testable import Estimation

/// The food list's class order (3.2; estimation design, Segmenter) and the bundled food database's
/// runtime form (5.3 to 5.6; design, Mass, carbohydrate and the food database).
struct FoodListTests {
    @Test func theSolidsThenTheLiquidsInTheOrderOfTheRequirements() {
        #expect(FoodList.keys == [
            "white_rice", "brown_rice", "pasta", "white_bread", "wholemeal_bread", "boiled_potato", "mashed_potato", "chips",
            "chicken", "beef", "pork", "white_fish", "egg", "cheese", "salad_leaves", "broccoli", "carrot", "peas",
            "baked_beans", "lentils", "apple", "banana", "tomato", "mixed_vegetables", "cereal",
            "water", "coffee", "tea", "milk", "fruit_juice", "soup", "beer", "wine",
        ])
        #expect((0..<25).allSatisfy { FoodList.kind(of: $0) == .solid })
        #expect((25..<33).allSatisfy { FoodList.kind(of: $0) == .liquid })
    }

    @Test func theThreeSpecialClassesFollowTheFoods() {
        #expect(FoodList.background == 33)
        #expect(FoodList.unknownFood == 34)
        #expect(FoodList.unsupportedLiquid == 35)
        #expect(FoodList.classCount == 36)
        #expect([33, 34, 35].allSatisfy { FoodList.kind(of: $0) == nil })
        #expect(!FoodList.version.isEmpty)
    }
}

struct FoodDatabaseTests {
    static let fixture = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/FoodDatabase.json")

    static func fixtureJSON() throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
    }

    @Test func theFixtureHoldsEveryFoodWithADensityTheFiveValuesAndASourceForEach() throws {
        let database = try FoodDatabase.load(Data(contentsOf: Self.fixture))
        #expect(database.foodListVersion == FoodList.version)
        #expect(database.foods.map(\.id) == FoodList.keys)
        for (index, food) in database.foods.enumerated() {
            #expect(food.kind == FoodList.kind(of: index))
            #expect(food.density.value > 0, "\(food.id)")
            for value in [food.density, food.energy, food.carbohydrate, food.protein, food.fat, food.fibre] {
                #expect(value.value.isFinite && value.value >= 0, "\(food.id)")
                #expect(!value.source.isEmpty, "\(food.id)")
            }
            #expect(!food.name.isEmpty)
        }
        // A serving is optional.
        #expect(database.foods.contains { $0.serving != nil })
        #expect(database.foods.contains { $0.serving == nil })
        #expect(!database.licence.isEmpty)
    }

    @Test func aFileForAnotherFoodListVersionFailsToLoad() throws {
        var json = try Self.fixtureJSON()
        json["food_list_version"] = FoodList.version + "x"
        #expect(throws: FoodDatabaseError.foodListDiffers) {
            try FoodDatabase.load(JSONSerialization.data(withJSONObject: json))
        }
    }

    @Test func aFileWhoseFoodsDifferFromTheListFailsToLoad() throws {
        var json = try Self.fixtureJSON()
        var foods = try #require(json["foods"] as? [[String: Any]])
        foods.swapAt(0, 1)
        json["foods"] = foods
        #expect(throws: FoodDatabaseError.foodListDiffers) {
            try FoodDatabase.load(JSONSerialization.data(withJSONObject: json))
        }
        foods.swapAt(0, 1)
        foods[25]["kind"] = "solid"
        json["foods"] = foods
        #expect(throws: FoodDatabaseError.foodListDiffers) {
            try FoodDatabase.load(JSONSerialization.data(withJSONObject: json))
        }
        json["foods"] = Array(foods.dropLast())
        #expect(throws: FoodDatabaseError.foodListDiffers) {
            try FoodDatabase.load(JSONSerialization.data(withJSONObject: json))
        }
    }

    @Test func decodingReadsSnakeCaseKeys() throws {
        let text = """
        {
          "calibration": { "code_commit": "abc", "datasets": ["nutrition5k"], "estimator_commit": "def",
                           "samples_sha256": "0123", "split_seed": 7 },
          "edition": "e1", "food_list_version": "v", "foods": [], "licence": [],
          "sources": [{ "dataset": "cofid", "version": "2024" }]
        }
        """
        let database = try JSONDecoder().decode(FoodDatabase.self, from: Data(text.utf8))
        #expect(database.foodListVersion == "v")
        #expect(database.calibration == CalibrationLineage(
            codeCommit: "abc", datasets: ["nutrition5k"], samplesSha256: "0123", splitSeed: 7, estimatorCommit: "def"
        ))
        #expect(database.sources == [SourceTable(dataset: "cofid", version: "2024")])

        let factor = try JSONDecoder().decode(
            CalibrationFactor.self, from: Data(#"{ "factor": 1.12, "status": "calibrated", "device_verified": true }"#.utf8)
        )
        #expect(factor == CalibrationFactor(factor: 1.12, status: .calibrated, deviceVerified: true))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(factor), as: UTF8.self) == #"{"device_verified":true,"factor":1.12,"status":"calibrated"}"#)
    }

    @Test func aConversionSurvivesARoundTrip() throws {
        let converted = Sourced(value: 27.5, source: "usda_fdc 168878", conversion: "by_difference: fibre subtracted, starch × 1.10")
        let plain = Sourced(value: 32.0, source: "cofid 13-089", conversion: nil)
        for value in [converted, plain] {
            let decoded = try JSONDecoder().decode(Sourced<Double>.self, from: JSONEncoder().encode(value))
            #expect(decoded == value)
        }
        #expect(!String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("conversion"))
    }

    @Test func theFoodsCalibrationIsKeyedByMethodName() throws {
        let text = #"{ "depth": { "factor": 0.9, "status": "uncalibrated", "device_verified": false }, "my_method": { "factor": 1, "status": "calibrated", "device_verified": false } }"#
        let calibration = try JSONDecoder().decode([String: CalibrationFactor].self, from: Data(text.utf8))
        #expect(Set(calibration.keys) == ["depth", "my_method"])
    }
}
