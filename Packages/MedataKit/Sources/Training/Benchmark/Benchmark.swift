// Training: what developer mode collects, and the arithmetic the phone and the Mac share. No UIKit
// and no network. Depends on Platform, Records and Estimation (training design).
import Estimation
import Foundation

/// What a figure is for: one capture path and one method. Nothing is pooled across either (14.2).
public struct BenchmarkKey: Hashable, Codable, Sendable {
    public let path: CapturePath
    /// A method's name, or a blend's.
    public let method: String

    public init(path: CapturePath, method: String) {
        self.path = path
        self.method = method
    }
}

/// One weighed meal's carbohydrate by one method, beside its weighed carbohydrate (14.1). The
/// truth can only come from a complete `WeighedRecord` (1.1).
public struct ScoredMeal: Sendable, Equatable {
    /// The attempt's identity, which is the meal's.
    public let attempt: UUID
    public let time: Date
    public let key: BenchmarkKey
    /// In grams, with no correction and no remote answer.
    public let estimate: Double
    public let truth: Double
    /// The method is the one the estimate showed.
    public let isChosen: Bool
    /// The on-device estimate's.
    public let tier: Tier?

    /// Nothing where there is no estimate or no weighed total: a sample without truth has no error (1.2).
    public init?(attempt: UUID, time: Date, key: BenchmarkKey, estimate: Double?, isChosen: Bool, tier: Tier?, weighed: WeighedRecord?) {
        guard let estimate, let truth = weighed?.carbohydrate else { return nil }
        self.attempt = attempt
        self.time = time
        self.key = key
        self.estimate = estimate
        self.truth = truth
        self.isChosen = isChosen
        self.tier = tier
    }

    /// How far the estimate is above the truth, in grams.
    public var difference: Double { estimate - truth }

    /// The rows of one meal: one for each method worked out for it, and one for a blend where that
    /// was chosen. None for a meal without a complete weighed record or an on-device total, on the
    /// fit side of the calibration split, or estimated with a model that was not `bundled` (1.5, 7.6, 14.1).
    public static func rows(attempt: UUID, time: Date, estimate: Estimate, weighed: WeighedRecord?) -> [ScoredMeal] {
        guard let weighed, CalibrationSplit.side(attempt: attempt, isComplete: weighed.isComplete) == .score,
              estimate.models.allSatisfy({ $0.identity.source == .bundled }),
              let chosen = estimate.chosenMethod, estimate.total(by: chosen) != nil
        else { return [] }
        var methods: [MethodName] = []
        for method in estimate.foods.flatMap(\.methods).map(\.method) + [chosen] where !methods.contains(method) {
            methods.append(method)
        }
        let tier = onDeviceTier(estimate)
        return methods.compactMap { method in
            ScoredMeal(
                attempt: attempt, time: time, key: BenchmarkKey(path: estimate.path, method: method.rawValue), estimate: estimate.total(by: method),
                isChosen: method == chosen, tier: tier, weighed: weighed
            )
        }
    }

    /// The tier the phone gave its own estimate (estimation 6.3), worked out again because a remote
    /// answer applied to the meal replaces the recorded one (estimation 6.4).
    private static func onDeviceTier(_ estimate: Estimate) -> Tier? {
        guard let chosen = estimate.chosenMethod else { return nil }
        if let bound = estimate.order.bound(forChosen: chosen), let total = estimate.total(by: chosen) {
            return .of(bound: bound, total: total)
        }
        return estimate.confidence.map(Tier.of(value:))
    }
}

/// What the completion rate reads of one attempt in the estimation log (14.3).
public struct AttemptOutcome: Sendable, Equatable {
    public let path: CapturePath
    public let modelsBundled: Bool
    public let result: AttemptResult
    /// The methods and blends that were worked out and could be chosen.
    public let choosable: [String]

    public init(path: CapturePath, modelsBundled: Bool, result: AttemptResult, choosable: [String]) {
        self.path = path
        self.modelsBundled = modelsBundled
        self.result = result
        self.choosable = choosable
    }

    /// A refusal is not completed, whatever was worked out before it.
    func completed(_ method: String) -> Bool {
        result == .estimate && choosable.contains(method)
    }
}

/// The figures of 14.2 and 14.3 for one capture path and method. Shares are from 0 to 1. The
/// error figures are absent with fewer than two scored meals (14.4).
public struct BenchmarkFigures: Sendable, Equatable {
    public let key: BenchmarkKey
    /// The scored meals.
    public let count: Int
    /// Of `count`, those whose estimate showed this method.
    public let chosenCount: Int
    /// In grams.
    public let meanAbsoluteError: Double?
    /// Half the width of the 95 % interval of `meanAbsoluteError`, in grams.
    public let interval: Double?
    /// Over the meals weighed above 0 g, which `percentageCount` counts (14.5).
    public let meanAbsolutePercentageError: Double?
    public let percentageCount: Int
    public let withinTenGrams: Double?
    /// Of `attempts`, the share in which the method was worked out and could be chosen.
    public let completionRate: Double?
    /// The path's attempts made with every model `bundled`.
    public let attempts: Int
}

/// The figures of one confidence tier on one capture path, over the chosen method's meals (14.10).
public struct TierFigures: Sendable, Equatable {
    public let path: CapturePath
    public let tier: Tier
    public let count: Int
    public let meanAbsoluteError: Double?
    public let withinTenGrams: Double?
}

/// The benchmark, for the phone's screen and for `medata`: one group for each capture path and
/// method that has a scored meal or that an attempt could have chosen, by path, then in the
/// default order of the methods, then by name.
public func benchmark(meals: [ScoredMeal], attempts: [AttemptOutcome]) -> [BenchmarkFigures] {
    let scored = Dictionary(grouping: meals, by: \.key)
    let bundled = Dictionary(grouping: attempts.filter(\.modelsBundled), by: \.path)
    let attempted = bundled.flatMap { path, attempts in attempts.flatMap(\.choosable).map { BenchmarkKey(path: path, method: $0) } }
    return Set(scored.keys).union(attempted).sorted { place($0) < place($1) }.map { key in
        let meals = scored[key] ?? []
        let errors = ErrorFigures(meals)
        let attempts = bundled[key.path] ?? []
        return BenchmarkFigures(
            key: key, count: meals.count, chosenCount: meals.count(where: \.isChosen), meanAbsoluteError: errors.mean, interval: errors.interval,
            meanAbsolutePercentageError: errors.percentage, percentageCount: meals.count { $0.truth > 0 }, withinTenGrams: errors.within,
            completionRate: attempts.isEmpty ? nil : Double(attempts.count { $0.completed(key.method) }) / Double(attempts.count),
            attempts: attempts.count
        )
    }
}

/// The benchmark by confidence tier: by path, then from the highest tier (14.10).
public func tierBenchmark(meals: [ScoredMeal]) -> [TierFigures] {
    let chosen = meals.filter(\.isChosen)
    return CapturePath.allCases.flatMap { path in
        Tier.allCases.compactMap { tier in
            let meals = chosen.filter { $0.key.path == path && $0.tier == tier }
            guard !meals.isEmpty else { return nil }
            let errors = ErrorFigures(meals)
            return TierFigures(path: path, tier: tier, count: meals.count, meanAbsoluteError: errors.mean, withinTenGrams: errors.within)
        }
    }
}

/// Where a key comes in a report.
private func place(_ key: BenchmarkKey) -> (Int, Int, String) {
    let methods = EstimateOrder.defaultMethods.map(\.rawValue)
    return (CapturePath.allCases.firstIndex(of: key.path)!, methods.firstIndex(of: key.method) ?? methods.count, key.method)
}

/// The error figures of a group of meals, as `BenchmarkFigures` describes them, all absent for fewer than two.
public struct ErrorFigures: Sendable, Equatable {
    public private(set) var mean: Double?
    public private(set) var interval: Double?
    public private(set) var percentage: Double?
    public private(set) var within: Double?

    public init(_ meals: [ScoredMeal]) {
        guard meals.count >= 2 else { return }
        let n = Double(meals.count)
        let errors = meals.map { abs($0.difference) }
        let mean = errors.reduce(0, +) / n
        let variance = errors.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)
        self.mean = mean
        interval = 1.96 * variance.squareRoot() / n.squareRoot()
        let shares = meals.filter { $0.truth > 0 }.map { abs($0.difference) / $0.truth }
        percentage = shares.isEmpty ? nil : shares.reduce(0, +) / Double(shares.count)
        within = Double(errors.count { $0 <= 10 }) / n
    }
}
