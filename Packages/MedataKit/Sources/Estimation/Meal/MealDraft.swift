import Foundation

/// What the review holds, in memory only, until `Record` writes it (8.5, 9.6): the estimate with
/// its masks, the capture input, the corrections made in the review and the remote record.
public struct MealDraft: Sendable, Equatable {
    public var estimate: Estimate
    public var input: CaptureInput
    public var corrections: [Correction]
    public var remote: RemoteRecord?
    /// A valid remote answer that is not applied, which `Use <model tag>` applies (12.4).
    public var heldAnswer: RemoteAnswer?

    public init(
        estimate: Estimate, input: CaptureInput, corrections: [Correction] = [], remote: RemoteRecord? = nil, heldAnswer: RemoteAnswer? = nil
    ) {
        self.estimate = estimate
        self.input = input
        self.corrections = corrections
        self.remote = remote
        self.heldAnswer = heldAnswer
    }

    /// The meal's files (8.3), each by its name with what makes its bytes. One that throws is
    /// one the meal is recorded without (8.4).
    public var artefacts: [(name: String, data: @Sendable () throws -> Data)] {
        var files: [(name: String, data: @Sendable () throws -> Data)] = []
        func add(_ frame: CapturedFrame, _ mask: FoodMask?, photo: String, depth: String, maskName: String) {
            files.append((photo, { frame.photo }))
            if let map = frame.depth {
                files.append((depth, { MealArtefacts.depthFile(map) }))
            }
            if let mask {
                files.append((maskName, { try MealArtefacts.png(of: mask) }))
            }
        }
        add(input.top, estimate.top, photo: MealArtefacts.topPhoto, depth: MealArtefacts.topDepth, maskName: MealArtefacts.topMask)
        if let oblique = input.oblique {
            add(
                oblique, estimate.oblique, photo: MealArtefacts.obliquePhoto, depth: MealArtefacts.obliqueDepth,
                maskName: MealArtefacts.obliqueMask
            )
        }
        if let card = input.card {
            files.append((MealArtefacts.card, { try MealArtefacts.json(of: card) }))
        }
        return files
    }
}

/// A recorded meal: the estimate, which never changes (8.6), the corrections beside it in the
/// order they were made, and the remote request's record.
public struct RecordedMeal: Sendable, Equatable, Identifiable {
    /// The meal event's identity, which is the attempt's.
    public var id: UUID
    public var estimate: Estimate
    public var corrections: [Correction]
    public var remote: RemoteRecord?
}
