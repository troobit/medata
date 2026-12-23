import Estimation
import Training

/// The copy of the Benchmark page. Grams go through `MealText`, so an amount reads as it does on
/// the meal's own page.
nonisolated enum BenchmarkText {
    /// Training 1.6.
    static let selection = "Meals were weighed when the developer chose to, not on days fixed in advance."

    /// One figure under a method's or a tier's name.
    struct Line: Equatable {
        let label: String
        let value: String
    }

    /// The figures of 14.2 beside the completion rate of 14.3. An error line is absent where its figure is (14.4).
    static func lines(_ figures: BenchmarkFigures) -> [Line] {
        // A meal weighed at 0 g has no percentage, so this figure can rest on fewer meals than the others (14.5).
        let over = figures.percentageCount == figures.count ? "" : " of \(count(figures.percentageCount, "meal"))"
        return errors(
            count: figures.count, mean: figures.meanAbsoluteError, interval: figures.interval, within: figures.withinTenGrams,
            percentage: figures.meanAbsolutePercentageError.map { percent($0) + over }
        ) + [Line(label: "Completed", value: figures.completionRate.map { "\(percent($0)) of \(count(figures.attempts, "attempt"))" } ?? "no attempts")]
    }

    /// The figures of 14.10.
    static func lines(_ figures: TierFigures) -> [Line] {
        errors(count: figures.count, mean: figures.meanAbsoluteError, interval: nil, within: figures.withinTenGrams, percentage: nil)
    }

    private static func errors(count: Int, mean: Double?, interval: Double?, within: Double?, percentage: String?) -> [Line] {
        [
            Line(label: "Scored meals", value: "\(count)"),
            mean.map { Line(label: "Mean error", value: MealText.grams($0) + (interval.map { " ± \(MealText.grams($0))" } ?? "")) },
            percentage.map { Line(label: "Mean percentage error", value: $0) },
            within.map { Line(label: "Within ± 10 g", value: percent($0)) },
        ].compactMap(\.self)
    }

    /// `chosen in 4 of 5`: of the scored meals, those whose estimate showed this method (14.1).
    static func chosen(_ figures: BenchmarkFigures) -> String? {
        figures.chosenCount == 0 ? nil : "chosen in \(figures.chosenCount) of \(figures.count)"
    }

    /// `Estimated 51 g · weighed 45 g`.
    static func amounts(_ meal: ScoredMeal) -> String {
        "Estimated \(MealText.grams(meal.estimate)) · weighed \(MealText.grams(meal.truth))"
    }

    /// `+6 g` for an estimate above what was weighed, `−6 g` for one below.
    static func difference(_ grams: Double) -> String {
        let sign = MealText.whole(grams) == 0 ? "" : grams > 0 ? "+" : "−"
        return sign + MealText.grams(abs(grams))
    }

    private static func percent(_ share: Double) -> String {
        "\(MealText.whole(share * 100)) %"
    }

    private static func count(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }
}
