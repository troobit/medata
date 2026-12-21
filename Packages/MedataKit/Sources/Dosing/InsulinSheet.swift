import Foundation

/// What an in-app open of the insulin sheet carries besides its mode (dosing design, Insulin sheet).
public enum InsulinPrefill: Equatable, Sendable {
    /// Opened by `Adjust` for a scheduled dose's occurrence (11.6).
    case adjust(Occurrence)
    /// Opened from a `no bolus recorded` line: that meal's or intake's identity and time (7.12).
    case unbolused(subject: UUID, time: Date)
}
