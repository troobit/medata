/// What a comparison of two mean errors says (training 1.3, 6.2). It gates nothing.
public enum Verdict: String, Sendable, Codable {
    case worse
    case notWorse = "not worse"
    case notMeasured = "not measured"

    /// The one place a verdict is made. `n` is the number of samples both errors were worked out
    /// from; below two, or without both errors, nothing was measured.
    public static func of(candidate: Double?, incumbent: Double?, n: Int) -> Verdict {
        guard n >= 2, let candidate, let incumbent else { return .notMeasured }
        return candidate > incumbent ? .worse : .notWorse
    }
}
