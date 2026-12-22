import Foundation

// Confidence (section 6; estimation design, Confidence). The value is worked out once, in the
// `confidence` stage, from the on-device measurement; no correction and no remote answer changes it
// (6.4). Every constant here is provisional until measured against weighed captures (Q15, Q32, Q47).

/// Works out the named factors of 6.2 for one capture.
public protocol ConfidenceScoring: Sendable {
    /// `scores` and `mask` are the top-down photo's; `tilt` is each photo's deviation from its target.
    func factors(path: CapturePath, scores: ClassScores, mask: FoodMask, volume: VolumeResult, tilt: TiltDeviations) -> ConfidenceFactors
}

/// Each photo's tilt deviation from its target, in degrees (8.2).
public struct TiltDeviations: Sendable, Codable, Equatable {
    public var top: Double
    public var oblique: Double?

    public init(top: Double, oblique: Double?) {
        self.top = top
        self.oblique = oblique
    }

    /// From the photos' poses: how far each is from 0° or 25°.
    public init(top: CameraPose, oblique: CameraPose?) {
        let deviation = { (pose: CameraPose, role: PhotoRole) in abs(Tilt.degrees(pose) - Tilt.target(for: role)) }
        self.init(top: deviation(top, .topDown), oblique: oblique.map { deviation($0, .oblique) })
    }

    /// The larger of the two.
    public var largest: Double {
        max(top, oblique ?? 0)
    }
}

/// The factors of 6.2. Every one is kept with the meal.
public struct ConfidenceFactors: Sendable, Codable, Equatable {
    public var segmentation: Double
    public var view: Double
    public var scale: Double
    public var surface: Double
    public var occlusion: Double
    public var tilt: Double

    public init(segmentation: Double, view: Double, scale: Double, surface: Double, occlusion: Double, tilt: Double) {
        self.segmentation = segmentation
        self.view = view
        self.scale = scale
        self.surface = surface
        self.occlusion = occlusion
        self.tilt = tilt
    }

    /// View × scale × surface × occlusion × tilt.
    public var geometry: Double {
        view * scale * surface * occlusion * tilt
    }

    /// Every factor by name, segmentation and geometry first, as the meal's factor rows hold them.
    public var named: [(name: String, value: Double)] {
        [
            ("segmentation", segmentation), ("geometry", geometry), ("view", view), ("scale", scale), ("surface", surface),
            ("occlusion", occlusion), ("tilt", tilt),
        ]
    }
}

/// A meal's confidence value and the factors it came from (6.1). A meal made without measurements
/// has none.
public struct Confidence: Sendable, Codable, Equatable {
    /// How far an estimate can be trusted, as dosing shows it (6.3, 6.5).
    public enum Tier: String, Sendable, Codable, CaseIterable {
        case high, moderate, low, veryLow
    }

    public var value: Double
    public var factors: ConfidenceFactors

    public init(value: Double, factors: ConfidenceFactors) {
        self.value = value
        self.factors = factors
    }

    /// Each factor is taken as at least this (6.1).
    static let floor = 0.01

    /// The geometric mean of the two factors, each taken as at least 0.01, and the tier that value
    /// gives (6.1, 6.3).
    public static func combine(segmentation: Double, geometry: Double) -> (value: Double, tier: Tier) {
        let value = (max(segmentation, floor) * max(geometry, floor)).squareRoot()
        return (value, tier(value: value))
    }

    /// The tier of an on-device figure from its confidence value (6.3).
    public static func tier(value: Double) -> Tier {
        switch value {
        case 0.75...: .high
        case 0.50...: .moderate
        case 0.20...: .low
        default: .veryLow
        }
    }

    /// The tier from a measured bound multiplied by the carbohydrate total, in grams (6.3).
    public static func tier(bound: Double, carbohydrate: Double) -> Tier {
        switch bound * carbohydrate {
        case ...10: .high
        case ...20: .moderate
        case ...40: .low
        default: .veryLow
        }
    }

    /// The tier of the figures shown: from the bound the path's order holds for the chosen entry,
    /// where it holds one, and otherwise from the value. The bound used is returned to be kept. A
    /// bound with no carbohydrate total gives no tier.
    public static func tier(chosen: MethodName, order: PathOrder, carbohydrate: Double?, value: Double) -> (tier: Tier?, bound: Double?) {
        guard let bound = order.bounds[chosen.rawValue] else { return (tier(value: value), nil) }
        return (carbohydrate.map { tier(bound: bound, carbohydrate: $0) }, bound)
    }
}
