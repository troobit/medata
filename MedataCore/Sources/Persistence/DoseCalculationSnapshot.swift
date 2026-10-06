import Foundation

/// Inputs/terms displayed when a meal suggestion seeds an actual bolus.
/// A data record only: Persistence neither computes nor fits insulin doses.
public struct DoseCalculationSnapshot: Codable, Sendable, Equatable {
    public var version = 1
    public var calculatorVersion = "contextual_v1"
    public var computedAtMs: Int64
    public var subjectTimestampMs: Int64
    public var calculationTimestampMs: Int64?
    public var sourceEventID: UUID?
    public var carbsG: Double
    public var gramsPerUnit: Double
    public var band: String
    public var ratioIsSeed = false
    public var baseUnits: Double
    public var exactUnits: Double
    public var suggestedUnits: Double
    public var unoffsetIOBUnits: Double = 0
    public var appliedIOBReductionUnits: Double = 0
    public var glucoseMmolL: Double?
    public var glucoseReadingMs: Int64?
    public var glucoseProvenance: String?
    public var targetMmolL: Double?
    public var sensitivityMmolLPerUnit: Double?
    public var correctionUnits: Double = 0
    public var glucoseCorrectionApplied = false
    public var activityEventIDs: [UUID] = []
    public var activityReductionFraction: Double = 0
    public var activityLookbackHours: Double = 36
    public var activityReductionUnits: Double = 0
    public var floorAdjustmentUnits: Double = 0
    public var assumedMeals: [AssumedMealSnapshot] = []
    public var unavailableInputs: [String] = []

    public init(
        computedAtMs: Int64, subjectTimestampMs: Int64, sourceEventID: UUID?,
        carbsG: Double, gramsPerUnit: Double, band: String, baseUnits: Double,
        exactUnits: Double, suggestedUnits: Double
    ) {
        self.computedAtMs = computedAtMs
        self.subjectTimestampMs = subjectTimestampMs
        self.sourceEventID = sourceEventID
        self.carbsG = carbsG
        self.gramsPerUnit = gramsPerUnit
        self.band = band
        self.baseUnits = baseUnits
        self.exactUnits = exactUnits
        self.suggestedUnits = suggestedUnits
    }
}

public struct AssumedMealSnapshot: Codable, Sendable, Equatable {
    public let label: String
    public let timestampMs: Int64
    public let carbsG: Double

    public init(label: String, timestampMs: Int64, carbsG: Double) {
        self.label = label
        self.timestampMs = timestampMs
        self.carbsG = carbsG
    }
}
