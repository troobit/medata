import Foundation

/// What the insulin sheet is opened for, where it is not opened empty-handed (dosing 8.2).
public enum InsulinPrefill: Equatable, Sendable {
    /// `Adjust` on an outstanding scheduled dose (11.6).
    case adjust(Occurrence)
    /// A `no bolus recorded` line: the meal or intake it names, and its time (7.12).
    case unbolused(subject: UUID, time: Date)
}
