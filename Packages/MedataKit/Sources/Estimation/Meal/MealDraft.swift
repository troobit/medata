import Foundation

/// A meal as the review holds it before `Record`: in memory only, so nothing about it is on disk
/// until it is recorded (8.5, 9.6). `MedataKit.recordMeal` writes it.
public struct MealDraft: Sendable, Equatable {
    public var input: CaptureInput
    /// With the masks its volumes were measured from (3.9).
    public var estimate: Estimate
    /// The corrections made in the review, in order (10.1).
    public var corrections: [Correction]
    /// The remote request's record, where one was sent (12.9).
    public var remote: RemoteRecord?

    public init(input: CaptureInput, estimate: Estimate, corrections: [Correction], remote: RemoteRecord?) {
        self.input = input
        self.estimate = estimate
        self.corrections = corrections
        self.remote = remote
    }

    /// The meal's identifier, which is the attempt's (training 11.3).
    public var id: UUID {
        input.attempt
    }
}
