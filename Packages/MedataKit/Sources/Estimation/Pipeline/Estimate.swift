import Foundation

/// A meal as estimated (8.2), with the masks its volumes were measured from (3.9). Nothing in it
/// changes once made (8.6): what a surface shows is `MealState`, a fold of it and the corrections.
public struct Estimate: Sendable, Codable, Equatable {
    public var path: CapturePath
    /// One row per detected food, by number (3.3).
    public var foods: [EstimatedFood]
    /// As estimated, summed by `MealState.totals` (5.7, 5.8).
    public var totals: Totals
    /// Absent on a meal made without measurements (6.4).
    public var confidence: Confidence?
    public var tilt: TiltDeviations
    public var tier: Confidence.Tier?
    /// The measured bound the tier was set from, where it was (6.3).
    public var tierBound: Double?
    /// The method or blend whose figures the estimate shows (4.17).
    public var chosen: MethodName?
    /// The path's order as the volume step read it, with any blend's weights and whether the user
    /// set it.
    public var order: PathOrder?
    /// Points placed from two photos (4.21); nil in 1-view.
    public var stereoPoints: Int?
    /// The factor of 4.12.
    public var depthScaleFactor: Double?
    public var ownScale: Double?
    public var ownScaleReliability: Double?
    public var surface: SurfaceFacts?
    public var depthCoverage: Double?
    public var degraded: Degraded?
    /// Unsupported liquid was seen; it has no row (3.7).
    public var unsupportedLiquid: Bool
    /// Each model run, with its source and version (15.1).
    public var models: [ModelRun]
    public var foodListVersion: String
    public var foodDatabaseEdition: String
    public var buildStamp: String
    public var segmenterInputSide: Int?
    public var photoSize: PixelSize
    public var topMask: FoodMask?
    public var obliqueMask: FoodMask?
    /// Millimetres per top-down pixel at the resting surface by the chosen method, for the remote
    /// request (12.2). It is not part of the meal record (8.2): the store does not keep it.
    public var scaleAtSurface: Double?

    /// An estimate with no foods and nothing measured; the pipeline fills the rest stage by stage.
    public init(
        path: CapturePath, photoSize: PixelSize, tilt: TiltDeviations, models: [ModelRun], foodListVersion: String,
        foodDatabaseEdition: String, buildStamp: String
    ) {
        self.path = path
        self.photoSize = photoSize
        self.tilt = tilt
        self.models = models
        self.foodListVersion = foodListVersion
        self.foodDatabaseEdition = foodDatabaseEdition
        self.buildStamp = buildStamp
        foods = []
        totals = Totals(carbohydrate: nil, mass: nil, fat: nil)
        unsupportedLiquid = false
    }

    /// Estimated by the Debug stubs: any of its models has the source `stub` (7.6).
    public var stub: Bool {
        models.contains { $0.identity.source == .stub }
    }

    /// The carbohydrate total that one worked-out method's volumes give, through the recorded
    /// factors, densities and compositions; nil where no food has a value. Training's benchmark scores
    /// every method with it (training 14.1).
    public func total(by method: MethodName) -> Double? {
        guard let order else { return nil }
        var total: Double?
        for food in foods {
            guard let composition = food.composition, let volume = food.recordedVolume(by: method, order: order) else { continue }
            total = (total ?? 0) + volume * composition.density.value * Composition.perGram(composition.carbohydrate)
        }
        return total
    }
}

/// What an estimate lacked (7.4).
public enum Degraded: String, Sendable, Codable {
    /// Made by a remote model without volumes (12.8).
    case measurements
}

/// A meal's totals; each absent where no food has the value (5.7, 5.8).
public struct Totals: Sendable, Codable, Equatable {
    public var carbohydrate: Double?
    /// The plate mass: the mass of the foods in the carbohydrate total.
    public var mass: Double?
    public var fat: Double?

    public init(carbohydrate: Double?, mass: Double?, fat: Double?) {
        self.carbohydrate = carbohydrate
        self.mass = mass
        self.fat = fat
    }
}

/// One detected food as estimated (8.2). Values are stored unrounded (5.2).
public struct EstimatedFood: Sendable, Codable, Equatable {
    public enum Origin: String, Sendable, Codable {
        case device, remote
    }

    public var number: Int
    public var origin: Origin
    /// The food-list key; nil for `Unknown food`.
    public var food: String?
    public var name: String
    public var kind: VolumeFood.Kind
    /// Measured by the chosen method, before any factor; for a blend, the weighted mean of its
    /// methods' measured volumes. Nil where the chosen method gave the food none.
    public var volume: Double?
    public var mass: Double?
    public var carbohydrate: Double?
    public var protein: Double?
    public var fat: Double?
    public var fibre: Double?
    /// kJ.
    public var energy: Double?
    /// The density and per-100 g values used, with their sources; nil for `Unknown food`.
    public var composition: Composition?
    public var note: FoodNote?
    /// Every method worked out, in the volume step's order.
    public var methods: [FoodMethod]
    /// The other foods of 3.8, highest first.
    public var others: [OtherFood]

    public init(
        number: Int, origin: Origin, food: String?, name: String, kind: VolumeFood.Kind, volume: Double?, mass: Double?,
        carbohydrate: Double?, protein: Double?, fat: Double?, fibre: Double?, energy: Double?, composition: Composition?,
        note: FoodNote?, methods: [FoodMethod], others: [OtherFood]
    ) {
        self.number = number
        self.origin = origin
        self.food = food
        self.name = name
        self.kind = kind
        self.volume = volume
        self.mass = mass
        self.carbohydrate = carbohydrate
        self.protein = protein
        self.fat = fat
        self.fibre = fibre
        self.energy = energy
        self.composition = composition
        self.note = note
        self.methods = methods
        self.others = others
    }

    /// The name of a food with no food-list entry (3.6).
    public static let unknownName = "Unknown food"

    /// The class its pixels hold in the masks: its food's index in the food list, or `Unknown food`'s.
    public var classIndex: Int {
        food.flatMap(FoodList.keys.firstIndex(of:)) ?? FoodList.unknownFood
    }

    /// A detected food as the `nutrients` stage works it out (3.6, 4.8, 5.1): its volume by the chosen
    /// method calibrated as `food`, times the food's density, and each nutrient from that mass.
    /// `Unknown food` (`food` nil) has its volume only.
    public init(number: Int, classIndex: Int, food: Food?, result: VolumeResult, others: [OtherFood]) {
        let chosen = result.chosen
        let mass = chosen.flatMap { Calibrated.volume(of: number, food: food, by: $0, in: result) }
            .flatMap { volume in food.map { volume * $0.density.value } }
        let composition = food.map(Composition.init)
        let nutrient = { (value: KeyPath<Composition, Sourced<Double>>) -> Double? in
            guard let mass, let composition else { return nil }
            return mass * Composition.perGram(composition[keyPath: value])
        }
        self.init(
            number: number, origin: .device, food: food?.id, name: food?.name ?? Self.unknownName,
            kind: VolumeFood(number: number, classIndex: classIndex).kind,
            volume: chosen.flatMap { Calibrated.volume(of: number, food: nil, by: $0, in: result) },
            mass: mass, carbohydrate: nutrient(\.carbohydrate), protein: nutrient(\.protein), fat: nutrient(\.fat),
            fibre: nutrient(\.fibre), energy: nutrient(\.energy), composition: composition, note: result.foodNotes[number],
            methods: result.methods.map { method in
                FoodMethod(
                    method: method.method, volume: method.volumes[number], factor: Calibrated.factor(food: food, method: method.method),
                    calibration: food?.calibration[method.method.rawValue]
                )
            },
            others: others
        )
    }

    /// The food's volume by a method, calibrated as `food` (10.5): what a change of food works its
    /// mass out from. Nil where the food has no measured volume for it.
    public func volume(as food: Food?, by method: MethodName, order: PathOrder) -> Double? {
        Calibrated.volume(
            by: method, order: order, measured: { name in methods.first { $0.method == name }?.volume },
            factor: { Calibrated.factor(food: food, method: $0) }
        )
    }

    /// The food's volume by a method, calibrated by the factors recorded with it.
    func recordedVolume(by method: MethodName, order: PathOrder) -> Double? {
        Calibrated.volume(
            by: method, order: order, measured: { name in methods.first { $0.method == name }?.volume },
            factor: { name in methods.first { $0.method == name }?.factor ?? 1 }
        )
    }
}

/// One method's volume for a food, with the factor used and the food's calibration for the method
/// (8.2).
public struct FoodMethod: Sendable, Codable, Equatable {
    public var method: MethodName
    /// Measured, before the factor; nil where the method gave the food no volume.
    public var volume: Double?
    /// The factor 4.8 used: 1 for a liquid, for `Unknown food` and where the food has no entry.
    public var factor: Double
    /// The food's entry for the method, where it has one.
    public var calibration: CalibrationFactor?

    public init(method: MethodName, volume: Double?, factor: Double, calibration: CalibrationFactor?) {
        self.method = method
        self.volume = volume
        self.factor = factor
        self.calibration = calibration
    }
}

/// The density and per-100 g values an estimate used, each with its source (5.3, 8.2).
public struct Composition: Sendable, Codable, Equatable {
    public var density: Sourced<Double>
    public var energy: Sourced<Double>
    public var carbohydrate: Sourced<Double>
    public var protein: Sourced<Double>
    public var fat: Sourced<Double>
    public var fibre: Sourced<Double>

    public init(_ food: Food) {
        density = food.density
        energy = food.energy
        carbohydrate = food.carbohydrate
        protein = food.protein
        fat = food.fat
        fibre = food.fibre
    }

    /// A value per 100 g as a value per gram. The estimate and a corrected meal both multiply a mass
    /// by it, so an unchanged food gives the same figure in both.
    public static func perGram(_ value: Sourced<Double>) -> Double {
        value.value / 100
    }
}

/// What the estimator gives for an attempt.
public enum EstimateOutcome: Sendable, Codable, Equatable {
    case estimate(Estimate)
    /// `partial` holds what was worked out before the refusal.
    case refused(RefusalReason, partial: Estimate?)
    /// A thrown error, by its kind in at most three words where it has one (7.2).
    case failed(kind: String?)
}

/// What the refusal overlay shows: a refusal of section 7, or a thrown failure (7.2).
public enum Refusal: Sendable, Equatable {
    case reason(RefusalReason)
    case error(kind: String?)
}
