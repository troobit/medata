@testable import Estimation
import Foundation
@testable import Medata
import Testing
import Training

/// What the weighed-mass sheet holds (training section 13).
@MainActor
struct WeighedMassTests {
    private let database: FoodDatabase
    private let meal = UUID()
    private let time = Date(timeIntervalSince1970: 1_800_000_500)

    init() throws {
        database = try #require(AppModels.foodDatabase)
    }

    // MARK: Grams (13.1, 13.3)

    @Test func gramsAreWholeNumbersFrom1To5000() {
        let sheet = model(["white_rice"])
        type(0, into: sheet)
        #expect(sheet.foods[0].grams.scaled == nil)
        type(0, 7, into: sheet)
        #expect(sheet.foods[0].grams.scaled == 7)
        type(5, 0, 0, 0, into: sheet)
        #expect(sheet.foods[0].grams.scaled == 5000)
        type(5, 0, 0, 1, into: sheet)
        #expect(sheet.foods[0].grams.scaled == 500, "a digit that makes 5,001 is not taken")
        // `0` typed over the grams the sheet opened with leaves none.
        let filled = model([], saved: [("white_rice", 150)])
        filled.foods[0].grams.type(0)
        #expect(filled.foods[0].grams.scaled == nil)
    }

    @Test func savingNeedsOneMassAndAFoodMayBeLeftWithoutOne() {
        let sheet = model(["white_rice", "chicken"])
        #expect(!sheet.canSave)
        type(9, 0, into: sheet, food: 1)
        #expect(sheet.canSave)
        #expect(sheet.record(at: time).foods.map(\.grams) == [nil, 90])
        #expect(!sheet.record(at: time).isComplete)
        sheet.remove(sheet.foods[1])
        #expect(!sheet.canSave)
        sheet.remove(sheet.foods[0])
        #expect(!sheet.canSave, "nothing is listed")
    }

    // MARK: The foods listed (13.1, 13.2)

    @Test func theMealsDisplayedFoodsAreListedInTheirOrderWithNoGrams() {
        let sheet = model(["white_rice", nil, "chicken"], [
            .food(row: 1, to: .listed("cereal"), from: .allFoods), .remove(row: 3), .add(row: 4, food: "peas", grams: 80),
        ])
        #expect(sheet.foods.map(\.name) == ["Cereal", "Unknown food", "Peas"])
        #expect(sheet.foods.map(\.food) == ["cereal", "Unknown food", "peas"])
        #expect(sheet.foods.allSatisfy { $0.grams.scaled == nil })
    }

    @Test func aFoodCanBeRemovedAndAnyFoodOfTheDatabaseAdded() throws {
        let sheet = model(["white_rice", "chicken"])
        sheet.remove(sheet.foods[0])
        // A drink, a food the food list does not hold, and one that is listed already.
        for food in ["milk", "cofid_11_973", "chicken"] {
            sheet.add(try #require(database.food(food)))
        }
        #expect(sheet.foods.map(\.food) == ["chicken", "milk", "cofid_11_973", "chicken"])
        #expect(Set(sheet.foods.map(\.id)).count == 4)
        type(6, 0, into: sheet, food: 3)
        #expect(sheet.foods.map(\.grams.scaled) == [nil, nil, nil, 60])
        // Of two rows of one food, only the one removed goes.
        sheet.remove(sheet.foods[0])
        #expect(sheet.foods.map(\.food) == ["milk", "cofid_11_973", "chicken"])
        #expect(sheet.canSave)
    }

    /// Q65: a food a remote model named is weighed as its closest food in the database, and one the user
    /// named as not in the database keeps that name and has no carbohydrate.
    @Test func aRowIsWeighedAsItsFoodInTheDatabaseUnlessTheUserSaidItHasNone() {
        let answer = RemoteApplication(way: .whole, tag: "opus", foods: [
            RemoteFood(number: 1, name: "Pilau", closest: "white_rice", grams: 120, carbohydrate: 40),
            RemoteFood(number: 2, name: "Seitan", closest: nil, grams: 60, carbohydrate: 5),
        ])
        let sheet = model(["cereal", "chicken", "white_rice"], [
            .remote(answer), .amount(row: 1, grams: 100), .food(row: 3, to: .named("Paella"), from: .allFoods),
        ])
        #expect(sheet.foods.map(\.food) == ["white_rice", "Seitan", "Paella"])
        #expect(sheet.foods.map(\.name) == ["White rice", "Seitan", "Paella"])
        for index in sheet.foods.indices { type(1, 0, 0, into: sheet, food: index) }
        #expect(sheet.record(at: time).foods.map { $0.carbohydrate == nil } == [false, true, true])
    }

    // MARK: The record (13.4, 13.5)

    @Test func eachWeighedFoodsCarbohydrateIsItsGramsByTheDatabasesValueWithTheEdition() throws {
        let sheet = model(["white_rice", "chicken"])
        type(1, 5, 0, into: sheet)
        let record = sheet.record(at: time)
        let perHundred = try #require(database.food("white_rice")).carbohydrate.value
        #expect(record.meal == meal && record.enteredAt == time && record.databaseEdition == database.edition)
        #expect(record.foods == [
            .init(food: "white_rice", grams: 150, carbohydrate: 150 * perHundred / 100), .init(food: "chicken", grams: nil, carbohydrate: nil),
        ])
    }

    /// The record is listed as it was saved, whatever the meal shows, and is what the next save replaces.
    @Test func aMealWithARecordOpensFilledWithIt() {
        let sheet = model(["chicken"], saved: [("white_rice", 150), ("Paella", nil), ("milk", 200)])
        #expect(sheet.foods.map(\.name) == ["White rice", "Paella", "Milk"])
        #expect(sheet.foods.map(\.grams.text) == ["150", "", "200"])
        #expect(sheet.canSave)
        // The first digit replaces the grams the field opened with.
        sheet.foods[0].grams.type(9)
        sheet.remove(sheet.foods[1])
        #expect(sheet.record(at: time).foods.map(\.grams) == [9, 200])
        #expect(sheet.record(at: time).isComplete)
    }

    /// A link does not close the sheet over weights that are not saved (platform 6.10).
    @Test func theSheetHoldsWorkOnceItWasChanged() throws {
        let sheet = model(["chicken"])
        #expect(!sheet.holdsWork)
        type(9, into: sheet)
        #expect(sheet.holdsWork)
        sheet.foods[0].grams.delete()
        #expect(!sheet.holdsWork, "back as it opened")
        let removed = model(["chicken"])
        removed.remove(removed.foods[0])
        #expect(removed.holdsWork)
        #expect(!model([], saved: [("white_rice", 150)]).holdsWork)
    }

    // MARK: Fixtures

    /// The sheet on a meal of these foods, `Unknown food` for nil, after these changes.
    private func model(_ foods: [String?], _ changes: [Change] = [], saved: [(food: String, grams: Int?)]? = nil) -> WeighedMassModel {
        WeighedMassModel(
            meal: meal, editor: MealEditor(estimate: estimate(foods), corrections: changes.map { Correction(change: $0) }, database: database),
            saved: saved.map { WeighedRecord(meal: meal, enteredAt: time - 60, weights: $0, database: database) }, database: database
        )
    }

    /// Empties a food's field and types digits in it.
    private func type(_ digits: Int..., into sheet: WeighedMassModel, food: Int = 0) {
        while sheet.foods[food].grams.scaled != nil { sheet.foods[food].grams.delete() }
        for digit in digits { sheet.foods[food].grams.type(digit) }
    }

    private func estimate(_ foods: [String?]) -> Estimate {
        let size = PixelSize(width: 1, height: 1)
        let rows = foods.enumerated().map { index, key in
            EstimatedFood(
                number: index + 1, origin: .device, food: key, name: key.flatMap(database.food)?.name ?? "Unknown food", kind: key == nil ? .unknown : .solid,
                volume: 100, mass: key == nil ? nil : 80, carbohydrate: key == nil ? nil : 20, protein: nil, fat: nil, fibre: nil, energy: nil,
                composition: nil, note: nil, methods: [], others: []
            )
        }
        return Estimate(
            path: .oneView, foods: rows, chosenMethod: .depth, order: .default, totals: Totals(), confidence: nil, tier: nil, tierBound: nil,
            segmentationFactor: nil, geometryFactor: nil, factors: [], tiltDeviationTop: 0, tiltDeviationOblique: nil, surface: nil,
            depthCoverage: nil, depthScaleFactor: nil, ownScale: nil, ownScaleReliability: nil, stereoPoints: nil, degraded: nil,
            unsupportedLiquid: false, stub: true, models: [], foodListVersion: "", foodDatabaseEdition: "", buildStamp: "",
            segmenterInputSide: 1, photoSize: size, top: FoodMask(size: size, photo: size, classes: [0]), oblique: nil
        )
    }
}
