import Foundation
import Testing
@testable import Estimation

/// The change-food sheet's shortlist and the recent choices it starts with (10.3, 10.4).
struct ShortlistTests {
    /// White rice with brown rice, pasta, water and white bread as its other foods, chicken with
    /// none, and an `Unknown food` with chips as its other food.
    static func state(_ changes: Change...) -> MealState {
        var estimate = Estimates.make([(Scores.rice, 200), (Scores.chicken, 100), (Scores.unknown, 50)])
        estimate.foods[0].others = [Scores.brownRice, Scores.pasta, Scores.water, Scores.whiteBread]
            .map { OtherFood(classIndex: $0, thousandths: 100) }
        estimate.foods[2].others = [OtherFood(classIndex: 7, thousandths: 100)]
        return MealState(estimate: estimate, corrections: changes.map(Estimates.user), database: Estimates.database)
    }

    static func shortlist(_ number: Int, recent: [String], in state: MealState = state()) -> Shortlist {
        Shortlist.make(for: state.rows.first { $0.number == number }!, in: state, recent: recent)
    }

    @Test func recentChoicesComeFirstThenTheOtherFoodsInRankOrder() {
        let shortlist = Self.shortlist(1, recent: ["chips", "pasta"])
        #expect(shortlist.foods.map(\.id) == ["chips", "pasta", "brown_rice", "white_bread"])
        #expect(shortlist.heading == .suggested)
    }

    @Test func repeatsTheCurrentFoodAndFoodsOfTheOtherKindAreDropped() {
        let shortlist = Self.shortlist(1, recent: ["white_rice", "milk", "chips", "chips", "brown_rice"])
        #expect(shortlist.foods.map(\.id) == ["chips", "brown_rice", "pasta", "white_bread"])

        let changed = Self.state(.food(row: 1, to: .listed("pasta"), from: .allFoods))
        #expect(Self.shortlist(1, recent: [], in: changed).foods.map(\.id) == ["brown_rice", "white_bread"])
    }

    @Test func itHoldsFiveAtMost() {
        let shortlist = Self.shortlist(1, recent: ["chips", "beef", "egg", "apple"])
        #expect(shortlist.foods.map(\.id) == ["chips", "beef", "egg", "apple", "brown_rice"])
    }

    @Test func itIsRecentWhenEveryEntryIsARecentChoice() {
        #expect(Self.shortlist(2, recent: ["beef", "pork"]).heading == .recent)
        let full = Self.shortlist(1, recent: ["chips", "beef", "egg", "apple", "banana"])
        #expect(full.heading == .recent && full.foods.count == 5)
    }

    @Test func anEmptyShortlistHasNoHeading() {
        let shortlist = Self.shortlist(2, recent: [])
        #expect(shortlist.foods.isEmpty && shortlist.heading == nil)
    }

    @Test func anUnknownFoodRowListsBothKinds() {
        let shortlist = Self.shortlist(3, recent: ["milk", "pasta"])
        #expect(shortlist.foods.map(\.id) == ["milk", "pasta", "chips"])
        let state = Self.state()
        #expect(Shortlist.kinds(of: state.rows[2], in: state) == [.solid, .liquid])
        #expect(Shortlist.kinds(of: state.rows[0], in: state) == [.solid])
    }

    @Test func anAddedRowListsItsFoodsKind() {
        let state = Self.state(.add(row: 4, food: "milk", grams: 100))
        #expect(Shortlist.kinds(of: state.rows[3], in: state) == [.liquid])
        #expect(Self.shortlist(4, recent: [], in: state).foods.isEmpty)
    }

    // MARK: Recent choices

    /// A meal recorded with `corrections`, its estimate that of `state()`, under its own identifier.
    static func record(_ corrections: [Correction], in meals: MealDatabase) throws {
        var input = Captures.input()
        input.attempt = UUID()
        try meals.insert(MealDraft(input: input, estimate: state().estimate, corrections: corrections, remote: nil))
    }

    static func user(_ change: Change, at seconds: TimeInterval) -> Correction {
        Correction(id: UUID(), at: Estimates.at + seconds, author: .user, change: change)
    }

    @Test func recentChoicesAreTheUsersListedFoodsForTheSameEstimatedFoodMostRecentFirst() async throws {
        let meals = try MealDatabase()
        let suggested = ChoiceSource.shortlist(position: 1, heading: .suggested)
        try Self.record([
            Self.user(.food(row: 1, to: .listed("pasta"), from: suggested), at: 1),
            Self.user(.food(row: 1, to: .listed("chips"), from: .allFoods), at: 2),
            Self.user(.food(row: 2, to: .listed("beef"), from: suggested), at: 3),
            Self.user(.food(row: 1, to: .named("Grandma's stew"), from: .allFoods), at: 4),
            Self.user(.amount(row: 1, grams: 80), at: 5),
        ], in: meals)
        try Self.record([
            Self.user(.food(row: 1, to: .listed("brown_rice"), from: suggested), at: 10),
            Self.user(.food(row: 1, to: .listed("pasta"), from: suggested), at: 11),
            Self.user(.food(row: 3, to: .listed("egg"), from: .allFoods), at: 12),
        ], in: meals)

        let estimate = Self.state().estimate
        #expect(try await meals.store.recentChoices(for: estimate.foods[0]) == ["pasta", "brown_rice", "chips"])
        #expect(try await meals.store.recentChoices(for: estimate.foods[1]) == ["beef"])
        #expect(try await meals.store.recentChoices(for: estimate.foods[2]) == ["egg"])
    }

    @Test func aRemoteModelsChoicesAreNotRecentChoices() async throws {
        let meals = try MealDatabase()
        let answer = RemoteAnswer(
            foods: [RemoteFood(number: 1, name: "Basmati rice", closest: "white_rice", grams: 150, carbohydrate: 42, outline: nil)], added: []
        )
        try Self.record([
            Estimates.model(RemoteApplication(way: .named, tag: "sonnet5.5", answer: answer)),
            Correction(
                id: UUID(), at: Estimates.at, author: .model(identifier: "claude-sonnet-5-5"),
                change: .food(row: 1, to: .listed("pasta"), from: .allFoods)
            ),
        ], in: meals)
        #expect(try await meals.store.recentChoices(for: Self.state().estimate.foods[0]).isEmpty)
    }
}
