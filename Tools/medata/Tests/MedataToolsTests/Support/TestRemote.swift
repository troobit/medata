import Foundation
import Synchronization
@testable import Estimation
@testable import MedataTools
@testable import Training

/// A remote model that answers on this Mac: what it was sent is kept, and nothing leaves the process.
final class TestRemote: RemoteEstimating {
    static let model = RemoteModel(
        id: "claude-sonnet-5-6", provider: .anthropic, modelIdentifier: "claude-sonnet-5-6", displayName: "Claude Sonnet 5.6", tag: "sonnet5.6"
    )

    private let kept = Mutex<[RemoteRequest]>([])
    private let answer: @Sendable (RemoteRequest) -> String

    /// `answer` gives the model's text for a request.
    init(_ answer: @escaping @Sendable (RemoteRequest) -> String = { TestRemote.chips(for: $0) }) {
        self.answer = answer
    }

    var sent: [RemoteRequest] { kept.withLock { $0 } }

    func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
        kept.withLock { $0.append(request) }
        return RemoteReply(outcome: .answered, body: answer(request), reportedModel: model.modelIdentifier, inputTokens: 1800, outputTokens: 240)
    }

    /// Gives each of its texts once, in order.
    final class Answers: Sendable {
        private let left: Mutex<[String]>

        init(_ texts: [String]) {
            left = Mutex(texts)
        }

        func next() -> String { left.withLock { $0.isEmpty ? "" : $0.removeFirst() } }
    }

    /// Every numbered food is 200 g of chips with 50 g of carbohydrate.
    static func chips(for request: RemoteRequest) -> String {
        let foods = request.foods.map { #"{"number":\#($0.number),"name":"Chips","closest":"chips","grams":200,"carbohydrate":50}"# }
        return #"{"foods":[\#(foods.joined(separator: ","))],"added":[]}"#
    }
}

extension TestCapture {
    /// The database of `database()`, but chips have twice the carbohydrate of every other food.
    static func databaseWithRicherChips() -> FoodDatabase {
        var database = database()
        let chips = database.foods.firstIndex { $0.id == "chips" }!
        database.foods[chips].carbohydrate.value = 60
        return database
    }

    /// A capture whose reconstruction model's own scale may be chosen, whose volumes are well below those of `depth`.
    static func richRecord(_ attempt: UUID, path: CapturePath = .oneView) async throws -> AttemptRecord {
        let models = TestModels(reconstructionModel: TestReconstruction(scaleThreshold: 0.3))
        return await Estimator(models: models, foodDatabase: databaseWithRicherChips(), order: .default).run(try await input(attempt, path: path))
    }
}

extension EstimateOrder {
    /// `own` before `depth` on both paths.
    static let ownFirst = EstimateOrder(
        version: "own-first", paths: Dictionary(uniqueKeysWithValues: CapturePath.allCases.map { ($0, PathOrder(entries: [.method(.own), .method(.depth)])) })
    )
}
