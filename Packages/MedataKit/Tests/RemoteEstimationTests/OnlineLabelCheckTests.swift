import Estimation
import FoodLookup
import Foundation
import LabelCheck
import Synchronization
import Testing
@testable import RemoteEstimation

/// The label check with the online sources (lookup 5.1), run by hand: it sends the foods of `label_check.json` to
/// each service, and to a model at the cost of its key's owner. docs/agent-notes/lookup.md says how.
struct OnlineLabelCheckTests {
    private static let environment = ProcessInfo.processInfo.environment

    /// Open Food Facts always, and each other source whose key is given.
    private static func sources() throws -> [Timed] {
        var sources = [Timed("Open Food Facts", OpenFoodFactsSource(version: "1.0"))]
        if let key = environment["MEDATA_FDC_KEY"] {
            sources.append(Timed("FoodData Central", FoodDataCentralSource(key: { key })))
        }
        if let provider = environment["MEDATA_LOOKUP_PROVIDER"], let name = environment["MEDATA_LOOKUP_MODEL"], let key = environment["MEDATA_LOOKUP_KEY"] {
            let model = RemoteModel(
                id: name, provider: try #require(RemoteProvider(rawValue: provider)), modelIdentifier: name, displayName: name, tag: name
            )
            sources.append(Timed(name, ModelFoodSource(selected: { (model, key) })))
        }
        return sources
    }

    @Test(.enabled(if: environment["MEDATA_LOOKUP_ONLINE"] != nil))
    func theLookupOnlineAgainstTheLabels() async throws {
        let check = try LabelCheck.read()
        let sources = try Self.sources()
        let runner = try LabelCheck.Runner(online: sources)
        var results: [LabelCheck.Result] = []
        for food in check.foods {
            results.append(await runner.result(for: food))
            let calls = sources.map { $0.take() }
            print("\(food.said):", zip(sources, calls).map { "\($0.name) \($1.isEmpty ? "not asked" : $1.joined(separator: ", "))" }.joined(separator: "; "))
            // Open Food Facts takes 10 searches a minute.
            try await Task.sleep(for: .seconds(6 * calls[0].count))
        }
        print(LabelCheck.report(results))
        let phone = try await LabelCheck.Runner().results(for: check.foods)
        print("within 10 g from the phone alone: \(phone.count { $0.miss == nil }) of \(phone.count)")
        guard check.complete else { return }
        #expect(results.count { $0.miss == nil } >= 16)
    }
}

/// A source that keeps how long each call to it took.
private final class Timed: OnlineFoodSource {
    let name: String
    private let source: any OnlineFoodSource
    private let calls = Mutex<[UUID: String]>([:])

    init(_ name: String, _ source: any OnlineFoodSource) {
        self.name = name
        self.source = source
    }

    func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        let id = UUID()
        calls.withLock { $0[id] = "stopped" }
        let start = ContinuousClock.now
        let foods = await source.foods(named: words, place: place)
        let seconds = (ContinuousClock.now - start) / .seconds(1)
        if !Task.isCancelled {
            calls.withLock { calls in
                // A call whose row is over is not one of the next.
                if calls[id] != nil { calls[id] = String(format: "%.1f s with %d", seconds, foods.count) }
            }
        }
        return foods
    }

    /// The calls since the last time.
    func take() -> [String] {
        calls.withLock { calls in
            defer { calls = [:] }
            return calls.values.sorted()
        }
    }
}
