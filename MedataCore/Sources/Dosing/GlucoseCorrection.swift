import Foundation

/// Personal correction settings and a measured reading, all in mmol/L.
/// No sensitivity or target is inferred from the carbohydrate ratio.
public struct GlucoseCorrection: Sendable, Equatable {
    public let mmolL: Double
    public let readingInstant: Date
    public let targetMmolL: Double
    public let sensitivityMmolLPerUnit: Double

    public init?(
        mmolL: Double, readingInstant: Date,
        targetMmolL: Double, sensitivityMmolLPerUnit: Double
    ) {
        guard mmolL.isFinite, (1...35).contains(mmolL),
            targetMmolL.isFinite, (1...35).contains(targetMmolL),
            sensitivityMmolLPerUnit.isFinite, sensitivityMmolLPerUnit > 0
        else { return nil }
        self.mmolL = mmolL
        self.readingInstant = readingInstant
        self.targetMmolL = targetMmolL
        self.sensitivityMmolLPerUnit = sensitivityMmolLPerUnit
    }

    /// A stale reading cannot describe the subject's starting glucose. The
    /// carb estimate remains available when this optional term is unavailable.
    /// The future tolerance accommodates the existing five-minute CGM grid.
    public func units(at instant: Date, maximumAge: TimeInterval = 30 * 60) -> Double? {
        let age = instant.timeIntervalSince(readingInstant)
        guard age >= -150, age <= maximumAge else { return nil }
        let units = (mmolL - targetMmolL) / sensitivityMmolLPerUnit
        return units.isFinite ? units : nil
    }
}
