#if DEBUG
import Estimation
import Foundation

/// Outcomes a UI test gives the capture page in place of the estimator's, so each refusal and
/// failure, and meals the stub models cannot make, can be shown on the stub build (estimation
/// tasks, 17.1, 18.1).
///
/// `MEDATA_ESTIMATE` is a comma-separated list: `wait=<seconds>` holds every estimate that long
/// before it finishes; a `RefusalReason` (`noFood`), `error` or `error=<kind>` is the outcome of
/// one estimate, in order; `meal=<shape>` runs the estimator and reshapes its estimate as
/// `ScriptedMeal` says; `partial=<reason>` runs the estimator and refuses with its estimate as what
/// was worked out, so a remote request can follow (12.8). Once the outcomes are used up the
/// estimator runs.
final class ScriptedEstimates {
    /// What one estimate gives.
    enum Next {
        case outcome(EstimateOutcome)
        case reshaped(ScriptedMeal)
        case refusedWithPartial(RefusalReason)
    }

    private let wait: Double
    private var outcomes: [Next]

    init(_ text: String) {
        var wait = 0.0
        var outcomes: [Next] = []
        for item in text.split(separator: ",") {
            let parts = item.split(separator: "=", maxSplits: 1).map(String.init)
            let value = parts.count == 2 ? parts[1] : nil
            switch parts[0] {
            case "wait": wait = value.flatMap(Double.init) ?? 0
            case "error": outcomes.append(.outcome(.failed(kind: value)))
            case "meal": if let meal = value.flatMap(ScriptedMeal.init) { outcomes.append(.reshaped(meal)) }
            case "partial": if let reason = value.flatMap(RefusalReason.init) { outcomes.append(.refusedWithPartial(reason)) }
            default:
                if let reason = RefusalReason(rawValue: parts[0]) { outcomes.append(.outcome(.refused(reason, partial: nil))) }
            }
        }
        self.wait = wait
        self.outcomes = outcomes
    }

    static func fromEnvironment() -> ScriptedEstimates? {
        ProcessInfo.processInfo.environment["MEDATA_ESTIMATE"].map(ScriptedEstimates.init)
    }

    /// The next outcome after the wait, or nil where the estimator is to run. An estimate abandoned
    /// during the wait uses none.
    func next() async -> Next? {
        try? await Task.sleep(for: .seconds(wait))
        guard !Task.isCancelled, !outcomes.isEmpty else { return nil }
        return outcomes.removeFirst()
    }
}

/// A meal made from the stub estimate of white rice over a disc.
nonisolated enum ScriptedMeal: String {
    /// The disc in four quarters: white rice, boiled potato, milk measured as a liquid and `Unknown
    /// food`, with unsupported liquid seen and models that are not stubs. Every signal that can hold
    /// at once holds: the calibration, both liquid signals and the unknown region.
    case four
    /// The disc as one `Unknown food`, so the meal has no total.
    case unknown

    func reshape(_ outcome: EstimateOutcome, database: FoodDatabase) -> EstimateOutcome {
        guard case .estimate(var estimate) = outcome, let mask = estimate.topMask, let rice = estimate.foods.first else { return outcome }
        let classes: [Int] = switch self {
        case .four: [0, 5, 28, FoodList.unknownFood]
        case .unknown: [FoodList.unknownFood]
        }
        estimate.topMask = Self.split(mask, into: classes)
        estimate.foods = classes.enumerated().map { offset, classIndex in
            Self.food(number: offset + 1, classIndex: classIndex, share: 1 / Double(classes.count), of: rice, database: database)
        }
        if self == .four {
            estimate.unsupportedLiquid = true
            estimate.models = estimate.models.map { ModelRun(role: $0.role, identity: ModelIdentity(source: .bundled, version: $0.identity.version)) }
        }
        estimate.totals = MealState(estimate: estimate, database: database).totals
        return .estimate(estimate)
    }

    /// The mask's food pixels divided among `classes` by quarter about their centre: top left, top
    /// right, bottom left, bottom right.
    private static func split(_ mask: FoodMask, into classes: [Int]) -> FoodMask {
        let food = mask.classes.indices.filter { mask.classes[$0] != UInt8(FoodList.background) }
        let width = mask.size.width
        let centre = (
            x: Double(food.reduce(0) { $0 + $1 % width }) / Double(max(food.count, 1)),
            y: Double(food.reduce(0) { $0 + $1 / width }) / Double(max(food.count, 1))
        )
        var split = mask.classes
        for pixel in food {
            let quarter = (Double(pixel % width) < centre.x ? 0 : 1) + (Double(pixel / width) < centre.y ? 0 : 2)
            split[pixel] = UInt8(classes[min(quarter, classes.count - 1)])
        }
        return FoodMask(size: mask.size, scale: mask.scale, classes: split)
    }

    /// A share of the rice's volume as another food, worked out as the `nutrients` stage does.
    private static func food(number: Int, classIndex: Int, share: Double, of rice: EstimatedFood, database: FoodDatabase) -> EstimatedFood {
        let food = database.food(classIndex: classIndex)
        let volume = rice.volume.map { $0 * share }
        let mass = food.flatMap { food in volume.map { $0 * food.density.value } }
        let composition = food.map(Composition.init)
        let nutrient = { (value: KeyPath<Composition, Sourced<Double>>) -> Double? in
            guard let mass, let composition else { return nil }
            return mass * Composition.perGram(composition[keyPath: value])
        }
        let kind: VolumeFood.Kind = switch food?.kind {
        case .solid: .solid
        case .liquid: .liquid
        case nil: .unknown
        }
        return EstimatedFood(
            number: number, origin: .device, food: food?.id, name: food?.name ?? EstimatedFood.unknownName, kind: kind, volume: volume,
            mass: mass, carbohydrate: nutrient(\.carbohydrate), protein: nutrient(\.protein), fat: nutrient(\.fat),
            fibre: nutrient(\.fibre), energy: nutrient(\.energy), composition: composition, note: kind == .liquid ? .liquidMeasured : nil,
            methods: rice.methods.map { FoodMethod(method: $0.method, volume: $0.volume.map { $0 * share }, factor: 1, calibration: nil) },
            others: []
        )
    }
}
#endif
