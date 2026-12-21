import Foundation

/// How much of a bolus is still to act (5.1): LoopKit's exponential insulin model with no delay
/// (decision Q2). The peak and the duration are the only constants.
public enum InsulinCurve {
    /// Minutes.
    public static let peak = 75.0, duration = 360.0

    private static let tau = peak * (1 - peak / duration) / (1 - 2 * peak / duration)
    private static let a = 2 * tau / duration
    private static let s = 1 / (1 - a + (1 + a) * exp(-duration / tau))

    /// The fraction of a bolus remaining `t` minutes after its time: 1 at and before 0, 0 at and
    /// after the duration.
    public static func fractionRemaining(minutes t: Double) -> Double {
        guard t > 0 else { return 1 }
        guard t < duration else { return 0 }
        return 1 - s * (1 - a) * ((t * t / (tau * duration * (1 - a)) - t / tau - 1) * exp(-t / tau) + 1)
    }
}
