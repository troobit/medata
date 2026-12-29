import Foundation

/// A meal as estimated: the fields of 8.2 and the two masks. Nothing here changes once the
/// meal is recorded (8.6); corrections are kept beside it.
public struct Estimate: Sendable, Codable, Equatable {
    public var path: CapturePath
    /// One row per detected food, in numbered order.
    public var foods: [EstimatedFood]
    /// The method or blend whose figures the estimate shows (4.17); nothing after a refusal
    /// and on a meal made without measurements.
    public var chosenMethod: MethodName?
    /// The path's estimate order as the volume step read it, with any blend's weights and
    /// whether the user set it.
    public var order: PathOrder
    /// The totals as estimated.
    public var totals: Totals
    public var confidence: Double?
    public var tier: Tier?
    /// The measured bound the tier was set from, where it was set from one (6.3).
    public var tierBound: Double?
    public var segmentationFactor: Double?
    public var geometryFactor: Double?
    /// Every named factor of 6.2.
    public var factors: [ConfidenceFactor]
    /// In degrees, from each photo's target.
    public var tiltDeviationTop: Double
    public var tiltDeviationOblique: Double?
    public var surface: SurfaceFacts?
    public var depthCoverage: Double?
    public var depthScaleFactor: Double?
    public var ownScale: Double?
    public var ownScaleReliability: Double?
    public var stereoPoints: Int?
    public var degraded: DegradedMark?
    public var unsupportedLiquid: Bool
    /// Any of the models was a stub (7.6).
    public var stub: Bool
    public var models: [RecordedModel]
    public var foodListVersion: String
    public var foodDatabaseEdition: String
    public var buildStamp: String
    public var segmenterInputSide: Int
    public var photoSize: PixelSize
    /// The masks the volumes were measured from and the outlines are drawn from (3.9).
    public var top: FoodMask
    public var oblique: FoodMask?

    /// What `Calibrated` reads, from the volumes the meal records for each method.
    public var calibrated: Calibrated {
        var methods: [MethodVolumes] = []
        for food in foods {
            for row in food.methods {
                let index = methods.firstIndex { $0.method == row.method } ?? {
                    methods.append(MethodVolumes(method: row.method, volumes: [:], mayBeChosen: false))
                    return methods.count - 1
                }()
                methods[index].volumes[food.number] = row.volume
            }
        }
        return Calibrated(methods: methods, order: order)
    }

    /// The carbohydrate total the volumes of one worked-out method, or of a blend of the order,
    /// would give, from the recorded factors, densities and compositions; with no correction
    /// and no remote answer. Nothing where no food has a value by it.
    public func total(by method: MethodName) -> Double? {
        let calibrated = calibrated
        var total: Double?
        for food in foods {
            guard let composition = food.composition,
                  let volume = calibrated.volume(number: food.number, method: method, factor: { name in
                      food.methods.first { $0.method == name }?.factor ?? 1
                  })
            else { continue }
            total = (total ?? 0) + volume * composition.density.value * composition.carbohydrate.value / 100
        }
        return total
    }
}

/// One food's row as estimated.
public struct EstimatedFood: Sendable, Codable, Equatable {
    public var number: Int
    public var origin: FoodOrigin
    /// The food-list key; nothing for `Unknown food`.
    public var food: String?
    public var name: String
    public var kind: VolumeFood.Kind
    /// Measured cm³ by the chosen method, before any calibration factor; for a blend, the
    /// weighted mean of its methods' measured volumes.
    public var volume: Double?
    /// In grams, unrounded; each nutrient in grams, energy in kJ.
    public var mass: Double?
    public var carbohydrate: Double?
    public var protein: Double?
    public var fat: Double?
    public var fibre: Double?
    public var energy: Double?
    /// The density and per-100 g values used, each with its source.
    public var composition: Composition?
    public var note: FoodNote?
    /// One row per method worked out.
    public var methods: [FoodMethod]
    /// The other foods of 3.8, in rank order.
    public var others: [OtherFood]

    public var density: Double? { composition?.density.value }
}

public enum FoodOrigin: String, Sendable, Codable {
    case device, remote
}

/// What an estimate made without volumes lacked (7.4).
public enum DegradedMark: String, Sendable, Codable {
    case measurements
}

/// One food's volume by one method worked out, with the calibration factor used for it (8.2).
public struct FoodMethod: Sendable, Codable, Equatable {
    public var method: MethodName
    /// Measured cm³; nothing where the method gives the food none.
    public var volume: Double?
    public var factor: Double
    /// Nothing where the food has no factor for the method.
    public var status: CalibrationStatus?
    public var deviceVerified: Bool?
}

/// The density and per-100 g values a food's figures were worked out from, each with its source.
public struct Composition: Sendable, Codable, Equatable {
    public var density: Sourced<Double>
    public var energy: Sourced<Double>
    public var carbohydrate: Sourced<Double>
    public var protein: Sourced<Double>
    public var fat: Sourced<Double>
    public var fibre: Sourced<Double>?

    public init(_ food: Food) {
        density = food.density
        energy = food.energy
        carbohydrate = food.carbohydrate
        protein = food.protein
        fat = food.fat
        fibre = food.fibre
    }
}

/// A meal's totals in grams. Each is absent when no row has the value (5.7, 5.8).
public struct Totals: Sendable, Codable, Equatable {
    public var carbohydrate: Double?
    public var plateMass: Double?
    public var fat: Double?

    public init(carbohydrate: Double? = nil, plateMass: Double? = nil, fat: Double? = nil) {
        self.carbohydrate = carbohydrate
        self.plateMass = plateMass
        self.fat = fat
    }
}

/// What an attempt came to.
public enum EstimateOutcome: Sendable, Codable, Equatable {
    case estimate(Estimate)
    /// `partial` holds what was worked out before the refusal.
    case refused(RefusalReason, partial: Estimate?)
    /// A thrown error, shown with the `error` pair (7.2). `partial` holds what is known of the
    /// capture; nothing where a photo cannot be read or no estimate ran.
    case failed(kind: String?, partial: Estimate?)

    /// Whether a remote request may follow: after an estimate, after a refusal that section 7's
    /// table marks `yes`, and after a failure with a `partial` for its answer to complete (12.1).
    public var allowsRemote: Bool {
        switch self {
        case .estimate: true
        case .refused(let reason, _): reason.allowsRemoteWithoutVolumes
        case .failed(_, let partial): partial != nil
        }
    }
}

/// What the refusal overlay shows: a case of section 7's table, or a failure outside it.
public enum Refusal: Sendable, Codable, Equatable {
    case reason(RefusalReason)
    case error(kind: String?)
}
