/// An error an estimate can fail with, which names its kind in at most three words for the
/// refusal overlay and the log (7.2).
public protocol EstimateError: Error {
    var kind: String { get }
}
