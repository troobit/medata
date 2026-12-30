import Foundation
import Testing
@testable import Estimation

/// The shortlist of the change-food sheet (10.3, 10.4; estimation tasks, 19).
struct ShortlistTests {
    private let foods: FoodDatabase

    init() throws {
        foods = try Fixtures.foodDatabase()
    }

    private func row(_ key: String?, changedTo current: String? = nil) -> MealState.ShownRow {
        let estimate = TestMeal.estimate([TestMeal.food(1, key, volume: 100, in: foods)], in: foods)
        let corrections = current.map { [Correction(change: .food(row: 1, to: .listed($0), from: .allFoods))] } ?? []
        return MealState(estimate: estimate, corrections: corrections, database: foods).shown[0]
    }

    private func keys(_ shortlist: Shortlist) -> [String] {
        shortlist.foods.map(\.id)
    }

    @Test func recentChoicesComeFirstThenTheOtherFoodsInRankOrder() {
        let shortlist = Shortlist.make(for: row("white_rice"), recent: ["pasta", "chips"], others: ["brown_rice", "cereal"], db: foods)
        #expect(keys(shortlist) == ["pasta", "chips", "brown_rice", "cereal"])
        #expect(shortlist.heading == .suggested)
    }

    @Test func repeatsTheCurrentFoodAndFoodsOfTheOtherKindAreDropped() {
        let shortlist = Shortlist.make(
            for: row("white_rice", changedTo: "pasta"), recent: ["pasta", "chips", "milk", "chips"], others: ["chips", "soup", "brown_rice"],
            db: foods
        )
        #expect(keys(shortlist) == ["chips", "brown_rice"])
    }

    @Test func fiveAtMost() {
        let shortlist = Shortlist.make(
            for: row("white_rice"), recent: ["pasta", "chips", "cereal"], others: ["brown_rice", "egg", "cheese", "peas"], db: foods
        )
        #expect(keys(shortlist) == ["pasta", "chips", "cereal", "brown_rice", "egg"])
    }

    @Test func theHeadingIsRecentOnlyWhenEveryEntryIsARecentChoice() {
        #expect(Shortlist.make(for: row("white_rice"), recent: ["pasta"], others: [], db: foods).heading == .recent)
        // The other food repeats a recent choice, so every entry kept is recent.
        #expect(Shortlist.make(for: row("white_rice"), recent: ["pasta"], others: ["pasta"], db: foods).heading == .recent)
        #expect(Shortlist.make(for: row("white_rice"), recent: [], others: ["pasta"], db: foods).heading == .suggested)
    }

    @Test func anEmptyShortlistHasNoHeading() {
        let shortlist = Shortlist.make(for: row("white_rice"), recent: ["white_rice", "milk"], others: [], db: foods)
        #expect(shortlist.foods.isEmpty)
        #expect(shortlist.heading == nil)
    }

    @Test func anUnknownFoodRowListsBothKinds() {
        let row = row(nil)
        #expect(keys(Shortlist.make(for: row, recent: ["milk", "pasta"], others: [], db: foods)) == ["milk", "pasta"])
        #expect(row.foodKind == nil)
        #expect(self.row("milk").foodKind == .liquid && self.row("white_rice").foodKind == .solid)
    }

    @Test func recentChoicesAreReadFromRecordedMealsMostRecentFirst() throws {
        let database = try MealDatabase()
        let rice = TestMeal.food(1, "white_rice", volume: 100, in: foods)
        func record(_ changes: [(String, Double)], author: Author = .user, estimated: EstimatedFood? = nil) throws {
            let draft = MealDraft(
                estimate: TestMeal.estimate([estimated ?? rice], in: foods), input: TestMeal.input(),
                corrections: changes.map { key, seconds in
                    Correction(at: TestMeal.takenAt.addingTimeInterval(seconds), author: author, change: .food(row: 1, to: .listed(key), from: .allFoods))
                }
            )
            try database.record(draft)
        }
        try record([("pasta", 10), ("chips", 30)])
        try record([("cofid_11_973", 20)])
        // Not the user's, and not for rice: neither is a recent choice for a rice row.
        try record([("egg", 40)], author: .model(identifier: "m"))
        try record([("peas", 50)], estimated: TestMeal.food(1, "chicken", volume: 100, in: foods))
        try record([("milk", 60)], estimated: TestMeal.food(1, nil, volume: 100, in: foods))

        #expect(try database.store.recentChoices(forEstimated: "white_rice") == ["chips", "cofid_11_973", "pasta"])
        #expect(try database.store.recentChoices(forEstimated: nil) == ["milk"])

        let estimate = TestMeal.estimate([rice], in: foods)
        let state = MealState(estimate: estimate, database: foods)
        let shortlist = Shortlist.make(for: state.shown[0], in: estimate, store: database.store, db: foods)
        #expect(keys(shortlist) == ["chips", "cofid_11_973", "pasta"])
        #expect(shortlist.heading == .recent)

        // An added row was not estimated: the choices made for `Unknown food` are not its own.
        try record([("banana", 70)], estimated: TestMeal.food(1, nil, volume: 100, in: foods))
        let added = MealState(
            estimate: estimate, corrections: [Correction(at: TestMeal.takenAt, author: .user, change: .add(row: 2, food: "cereal", grams: 40))],
            database: foods
        )
        let addedShortlist = Shortlist.make(for: added.shown[1], in: estimate, store: database.store, db: foods)
        #expect(addedShortlist.foods.isEmpty)
        #expect(addedShortlist.heading == nil)
    }

    @Test func aMergedRowTakesTheShortlistOfItsLowestNumberedEstimatedPart() throws {
        let database = try MealDatabase()
        var (chicken, rice) = (TestMeal.food(2, "chicken", volume: 100, in: foods), TestMeal.food(3, "white_rice", volume: 100, in: foods))
        chicken.others = [OtherFood(index: try #require(FoodList.index(of: "egg")), thousandths: 100)]
        rice.others = [OtherFood(index: try #require(FoodList.index(of: "pasta")), thousandths: 100)]
        let estimate = TestMeal.estimate([chicken, rice], in: foods)
        // The first part was added, and has no estimate.
        let state = MealState(estimate: estimate, corrections: [
            Correction(change: .add(row: 1, food: "peas", grams: 40)), Correction(change: .food(row: 2, to: .listed("peas"), from: .allFoods)),
            Correction(change: .food(row: 3, to: .listed("peas"), from: .allFoods)),
        ], database: foods)
        #expect(state.shown.map { $0.parts.map(\.number) } == [[1, 2, 3]])
        #expect(keys(Shortlist.make(for: state.shown[0], in: estimate, store: database.store, db: foods)) == ["egg"])
    }
}
