import Foundation

/// How far a meal's total can be trusted, by name (6.3). The raw values are the names shown.
public enum Tier: String, Sendable, Codable, CaseIterable {
    case high = "High", moderate = "Moderate", low = "Low", veryLow = "Very low"

    /// From the confidence value: High at 0.75 and above, Moderate from 0.50, Low from 0.20.
    public static func of(value: Double) -> Tier {
        if value >= 0.75 { .high } else if value >= 0.50 { .moderate } else if value >= 0.20 { .low } else { .veryLow }
    }

    /// From a measured bound multiplied by the carbohydrate total in grams: High at 10 g or
    /// less, Moderate to 20 g, Low to 40 g.
    public static func of(bound: Double, total: Double) -> Tier {
        let grams = bound * total
        return if grams <= 10 { .high } else if grams <= 20 { .moderate } else if grams <= 40 { .low } else { .veryLow }
    }
}

/// A meal's confidence value and the tier it gives (6.1, 6.3). Worked out once, in the
/// `confidence` stage; no correction and no remote answer works it out again (6.4).
public struct Confidence: Sendable, Codable, Equatable {
    public var value: Double
    public var tier: Tier

    /// The least a factor counts as.
    public static let floor = 0.01

    /// The geometric mean of the two factors, each taken as at least 0.01.
    public static func combine(segmentation: Double, geometry: Double) -> Confidence {
        let value = (max(floor, segmentation) * max(floor, geometry)).squareRoot()
        return Confidence(value: value, tier: .of(value: value))
    }
}

/// One named factor of the table of 6.2. The record keeps every one.
public struct ConfidenceFactor: Sendable, Codable, Equatable {
    public var name: String
    public var value: Double

    public init(name: String, value: Double) {
        self.name = name
        self.value = value
    }

    public static let segmentation = "segmentation"
}

/// What the factors read of the capture besides the scores, the masks and the volume step's result.
public struct CaptureFacts: Sendable, Codable, Equatable {
    public var path: CapturePath
    /// In degrees: how far the top-down photo's tilt is from 0°, and the oblique's from 25°.
    public var tiltDeviationTop: Double
    public var tiltDeviationOblique: Double?

    public init(path: CapturePath, tiltDeviationTop: Double, tiltDeviationOblique: Double?) {
        self.path = path
        self.tiltDeviationTop = tiltDeviationTop
        self.tiltDeviationOblique = tiltDeviationOblique
    }

    /// The oblique photo's target tilt in degrees.
    public static let obliqueTarget = 25.0

    public init(_ input: CaptureInput) {
        self.init(
            path: input.path, tiltDeviationTop: abs(Tilt.degrees(input.top.pose)),
            tiltDeviationOblique: input.oblique.map { abs(Tilt.degrees($0.pose) - Self.obliqueTarget) }
        )
    }
}

/// Gives the named factors of 6.2 for one capture. The segmentation factor is the one named
/// `segmentation`; the geometry factor is the product of the rest.
public protocol ConfidenceScoring: Sendable {
    func factors(scores: ClassScores, top: FoodMask, oblique: FoodMask?, volume: VolumeResult, capture: CaptureFacts) -> [ConfidenceFactor]
}
