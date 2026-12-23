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
    /// A valid answer the estimate order did not apply, held for `Use <model tag>` (12.4).
    public var held: HeldAnswer?

    public init(input: CaptureInput, estimate: Estimate, corrections: [Correction], remote: RemoteRecord?, held: HeldAnswer? = nil) {
        self.input = input
        self.estimate = estimate
        self.corrections = corrections
        self.remote = remote
        self.held = held
    }

    /// The meal's identifier, which is the attempt's (training 11.3).
    public var id: UUID {
        input.attempt
    }
}

/// A valid remote answer held unapplied, and the way `Use <model tag>` applies it (12.4).
public struct HeldAnswer: Sendable, Equatable {
    public var answer: RemoteAnswer
    public var way: RemoteWay

    public init(answer: RemoteAnswer, way: RemoteWay) {
        self.answer = answer
        self.way = way
    }
}
