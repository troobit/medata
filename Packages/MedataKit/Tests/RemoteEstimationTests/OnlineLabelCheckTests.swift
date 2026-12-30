import Estimation
import FoodLookup
import Foundation
import LabelCheckReport
import Records
import RemoteEstimation
import Synchronization
import Testing

/// The accuracy check against labels with `Online lookup` on (lookup 5.1). It sends the rows' words
/// and places to the real services, so it runs only where `MEDATA_LOOKUP_ONLINE` is set.
///
/// `MEDATA_FDC_KEY` adds FoodData Central. `MEDATA_LOOKUP_PROVIDER` (`anthropic` or `openai`),
/// `MEDATA_LOOKUP_MODEL` (the model's identifier) and `MEDATA_LOOKUP_KEY` together add the model.
struct OnlineLabelCheckTests {
    private static let environment = ProcessInfo.processInfo.environment

    @Test(.enabled(if: environment["MEDATA_LOOKUP_ONLINE"] != nil))
    func theFoodsAgainstTheirLabelsOnline() async throws {
        let check = try LabelCheck.read()
        let timings = Timings()
        var sources: [any OnlineFoodSource] = [Timed("Open Food Facts", OpenFoodFactsSource(version: "1.0"), timings)]
        if let key = Self.environment["MEDATA_FDC_KEY"] {
            sources.append(Timed("FoodData Central", FoodDataCentralSource(key: { key }), timings))
        }
        if let provider = Self.environment["MEDATA_LOOKUP_PROVIDER"].flatMap(RemoteProvider.init),
           let identifier = Self.environment["MEDATA_LOOKUP_MODEL"], let key = Self.environment["MEDATA_LOOKUP_KEY"] {
            let model = RemoteModel(
                id: identifier, provider: provider, modelIdentifier: identifier, displayName: identifier, tag: identifier
            )
            sources.append(Timed("model", ModelFoodSource(selected: { (model, key) }), timings))
        }

        let suite = "OnlineLabelCheckTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let presets = Presets(defaults: defaults)
        // Quick adds would answer with a label's own figure.
        presets.all().forEach { presets.delete($0.id) }
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../Medata/Resources/FoodDatabase.json")
        let index = FoodIndex(try FoodDatabase.load(Data(contentsOf: file)).foods)
        let settings = LookupSettings.Store(defaults: defaults)
        func service(_ online: [any OnlineFoodSource]) -> FoodLookupService {
            FoodLookupService(presets: presets, index: index, settings: settings, online: online, places: nil)
        }

        let phone = await check.report("phone only", by: service([]))
        settings.write(LookupSettings(online: true))
        let within = await check.report("online", by: service(sources)) {
            for line in timings.take() { print("online:   \(line)") }
            // Open Food Facts takes 10 searches a minute from one address, and a row may make two.
            try? await Task.sleep(for: .seconds(12))
        }
        print("label check: \(within) of \(check.foods.count) within 10 g online, \(phone) from the phone alone")

        guard check.complete else { return }
        #expect(within >= 16)
    }
}

/// What each source returned and how long it took, since the last row was printed.
private final class Timings: Sendable {
    private let lines = Mutex<[String]>([])

    func add(_ line: String) { lines.withLock { $0.append(line) } }

    func take() -> [String] {
        lines.withLock { held in
            defer { held = [] }
            return held.sorted()
        }
    }
}

/// A source that notes its own time. One the lookup stopped waiting for is noted as cut off.
private struct Timed: OnlineFoodSource {
    let name: String
    let source: any OnlineFoodSource
    let timings: Timings

    init(_ name: String, _ source: any OnlineFoodSource, _ timings: Timings) {
        (self.name, self.source, self.timings) = (name, source, timings)
    }

    func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        let start = ContinuousClock.now
        let foods = await source.foods(named: words, place: place)
        let seconds = Double((ContinuousClock.now - start) / .milliseconds(1)) / 1000
        let asked = place == nil ? "" : " with the place"
        timings.add("\(name)\(asked): \(foods.count) foods in \(seconds) s\(Task.isCancelled ? ", cut off" : "")")
        return foods
    }
}
