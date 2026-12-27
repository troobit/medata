import Foundation

/// The fraction of a bolus still to act: LoopKit's exponential insulin model with no delay
/// (dosing 5.1; docs/references.md, D1). The peak and the duration are its only constants.
public enum InsulinCurve {
    /// Minutes.
    public static let peak = 75.0, duration = 360.0

    private static let tau = peak * (1 - peak / duration) / (1 - 2 * peak / duration)
    private static let a = 2 * tau / duration
    private static let s = 1 / (1 - a + (1 + a) * exp(-duration / tau))

    public static func fractionRemaining(minutes t: Double) -> Double {
        guard t > 0 else { return 1 }
        guard t < duration else { return 0 }
        return 1 - s * (1 - a) * ((t * t / (tau * duration * (1 - a)) - t / tau - 1) * exp(-t / tau) + 1)
    }
}

/// The fraction of a basal dose still to act: it falls evenly over 24 hours (records Q23). For the
/// Graph's shading alone; no basal dose enters the calculation (dosing 5.3).
public enum BasalFall {
    /// Minutes.
    public static let duration = 1440.0

    public static func fractionRemaining(minutes t: Double) -> Double {
        min(max(1 - t / duration, 0), 1)
    }
}
