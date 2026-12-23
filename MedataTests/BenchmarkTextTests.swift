import Estimation
import Foundation
@testable import Medata
import Testing
import Training

/// What the Benchmark page reads of its figures (training 14.2 to 14.6, 14.10).
struct BenchmarkTextTests {
    private static let depth = BenchmarkKey(path: .oneView, method: "depth")

    private func meal(_ estimate: Double, truth: Double, chosen: Bool = true) throws -> ScoredMeal {
        try #require(ScoredMeal(
            attempt: UUID(), time: .now, key: Self.depth, estimate: estimate, isChosen: chosen, tier: .moderate,
            weighed: WeighedRecord(
                meal: UUID(), enteredAt: .now, databaseEdition: "1", foods: [.init(food: "white_rice", grams: 100, carbohydrate: truth)]
            )
        ))
    }

    private func attempts(_ choosable: [String]...) -> [AttemptOutcome] {
        choosable.map { AttemptOutcome(path: .oneView, modelsBundled: true, result: .estimate, choosable: $0) }
    }

    private func lines(_ meals: [ScoredMeal], _ attempts: [AttemptOutcome]) throws -> [String] {
        BenchmarkText.lines(try #require(benchmark(meals: meals, attempts: attempts).first)).map { "\($0.label): \($0.value)" }
    }

    /// Differences 6 and 10: mean 8, half the interval 3.92; 6 ÷ 45 and 10 ÷ 40 are 19.2 % on average.
    @Test func aMethodsFiguresAreInWholeGramsAndPercentWithTheCompletionRateBesideThem() throws {
        let shown = try lines([meal(51, truth: 45), meal(30, truth: 40)], attempts(["depth"], ["depth"], []))
        #expect(shown == [
            "Scored meals: 2", "Mean error: 8 g ± 4 g", "Mean percentage error: 19 %", "Within ± 10 g: 100 %", "Completed: 67 % of 3 attempts",
        ])
    }

    @Test func oneScoredMealHasItsCountAndNoErrorFigure() throws {
        #expect(try lines([meal(51, truth: 45)], attempts(["depth"])) == ["Scored meals: 1", "Completed: 100 % of 1 attempt"])
        #expect(try lines([meal(51, truth: 45)], []) == ["Scored meals: 1", "Completed: no attempts"])
    }

    /// The percentage names its own count where a meal weighed at 0 g is out of it.
    @Test func thePercentageSaysHowManyMealsItRestsOnWhereTheyAreFewer() throws {
        let shown = try lines([meal(8, truth: 0), meal(45, truth: 50)], attempts(["depth"]))
        #expect(shown.contains("Scored meals: 2") && shown.contains("Mean percentage error: 10 % of 1 meal"))
    }

    @Test func aTiersFiguresHaveNoIntervalAndNoCompletionRate() throws {
        let figures = try #require(tierBenchmark(meals: [meal(51, truth: 45), meal(30, truth: 40)]).first)
        #expect(BenchmarkText.lines(figures).map { "\($0.label): \($0.value)" } == ["Scored meals: 2", "Mean error: 8 g", "Within ± 10 g: 100 %"])
    }

    @Test func aMethodIsMarkedWithHowManyOfItsMealsItWasChosenFor() throws {
        func chosen(_ meals: [ScoredMeal]) throws -> String? {
            BenchmarkText.chosen(try #require(benchmark(meals: meals, attempts: []).first))
        }
        #expect(try chosen([meal(51, truth: 45), meal(51, truth: 45, chosen: false)]) == "chosen in 1 of 2")
        #expect(try chosen([meal(51, truth: 45, chosen: false)]) == nil)
    }

    @Test func aMealShowsBothAmountsAndHowFarTheEstimateIsAbove() throws {
        #expect(BenchmarkText.amounts(try meal(50.6, truth: 45.4)) == "Estimated 51 g · weighed 45 g")
        #expect(BenchmarkText.difference(5.2) == "+5 g")
        #expect(BenchmarkText.difference(-11.6) == "−12 g")
        #expect(BenchmarkText.difference(0.4) == "0 g" && BenchmarkText.difference(-0.4) == "0 g")
    }
}
