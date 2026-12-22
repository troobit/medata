/// A failure the capture surface shows with the `error` pair, named in at most three words (7.2).
public protocol EstimateError: Error {
    var kind: String { get }
}

/// A shape model threw, or ran past its 30 seconds (14.6).
public struct ShapeModelError: EstimateError, Equatable {
    public enum Failure: String, Sendable {
        case failed
        case timedOut = "timed out"
    }

    public var role: ModelRole
    public var failure: Failure

    public init(role: ModelRole, failure: Failure) {
        self.role = role
        self.failure = failure
    }

    public var kind: String {
        "\(role.rawValue) \(failure.rawValue)"
    }
}
