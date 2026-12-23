import ArgumentParser
import CoreML
import Estimation
import Foundation
import Training

/// `medata scale-threshold`: the reliability from which a reconstruction model's own scale can be
/// taken, found on the captures whose depth gives the true one (16.6).
struct ScaleThresholdCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scale-threshold", abstract: "Finds the reliability from which a reconstruction model's own scale can be taken."
    )

    @Option(help: "The model: an exported run's folder, the id of exported published weights, or the name a model host gave its model.")
    var model: String

    @OptionGroup var shared: SharedOptions

    func run() async throws {
        let corpus = try Corpus(shared.corpus)
        let report = try await URL.withTemporaryFolder { folder in
            try await ScaleThreshold(of: model, in: corpus, compiledIn: folder).report(on: corpus)
        }
        try shared.publish(report)
    }
}

struct ScaleThreshold {
    enum Skip: String, CaseIterable {
        case usedForTraining = "used for training"
        case stubModel = "stub model"
        case notMadeWithTheModel = "not made with the model"
        case missingBundle = "missing bundle"
        case noUsableDepth = "no usable depth"
        case notReplayable = "not replayable"
        /// No food, or no volume of it at one of the two scales.
        case noVolume = "no volume to compare"
    }

    /// One capture: how reliable the model says its scale is, and its food's volume at that scale ÷ at depth's.
    struct Sample: Equatable {
        var reliability: Double
        var ratio: Double

        /// More than 20 % from depth's.
        var isOut: Bool { !(0.8...1.2).contains(ratio) }
    }

    /// The threshold where no value qualifies: no reliability reaches it.
    static let unreached = 2.0

    var replay: Replay
    var model: ModelIdentity

    /// The export of a run or of published weights is run on every capture. A model host's is not
    /// run: its output is in the bundle of each capture made with it (Q74).
    init(
        of name: String, in corpus: Corpus, data: URL = Datasets().data, compiledIn folder: URL,
        units: MLComputeUnits = CoreMLReconstruction.configuration.computeUnits
    ) async throws {
        let runs = [URL(filePath: name), data.appending(path: name)]
        if let file = runs.lazy.compactMap({ ModelRole.reconstruction.file(in: $0.appending(path: "export")) }).first {
            let given = try await GivenModels(segmenter: nil, reconstruction: file, depthCompletion: nil, compiledIn: folder, units: units)
            self.init(replay: Replay(models: .success(given)), model: given.identity(of: .reconstruction)!)
        } else {
            // The host's name and version, as the phone records them, or its name alone, for the newest version.
            let served = try await corpus.index.read { try CaptureRow.fetchAll($0, sql: "SELECT * FROM captures ORDER BY time DESC") }
                .filter { $0.reconstructionSource == .host }.compactMap(\.reconstructionVersion)
            guard let version = served.first(where: { $0 == name || $0.hasPrefix("\(name) ") }) else {
                throw Refusal("\(name): no exported reconstruction model in \(runs.map { $0.path(percentEncoded: false) }.joined(separator: " or ")), and no capture made with a model host's of that name")
            }
            self.init(replay: Replay(), model: ModelIdentity(source: .host, version: version))
        }
    }

    private init(replay: Replay, model: ModelIdentity) {
        (self.replay, self.model) = (replay, model)
    }

    func report(on corpus: Corpus) async throws -> Report {
        var (samples, skipped): ([(attempt: UUID, sample: Sample)], SkipTally<Skip>) = ([], SkipTally())
        for row in try await corpus.index.read({ try CaptureRow.fetchAll($0, sql: "SELECT * FROM captures ORDER BY time, attempt") }) {
            do throws(Left) {
                samples.append((row.attempt, try await sample(row, in: corpus)))
            } catch {
                skipped.add(error.reason)
            }
        }
        let threshold = Self.threshold(samples.map(\.sample))
        let reached = samples.count { $0.sample.reliability >= threshold }
        return Report(
            tables: [
                Table(title: "captures", columns: ["attempt", "reliability", "volume_ratio"], rows: samples.map {
                    [.text($0.attempt.uuidString), .number($0.sample.reliability), .number($0.sample.ratio)]
                }),
                Table(title: "model", columns: ["version"], rows: [[.text(model.version)]]),
                Table(title: "scale_threshold", columns: ["threshold", "captures", "share"], rows: [
                    [.number(threshold), .integer(reached), .optional(samples.isEmpty ? nil : Double(reached) / Double(samples.count))],
                ]),
            ],
            skipped: skipped
        )
    }

    /// A capture that is no sample, and why.
    private struct Left: Error {
        var reason: Skip
    }

    private func sample(_ row: CaptureRow, in corpus: Corpus) async throws(Left) -> Sample {
        if row.use == .training { throw Left(reason: .usedForTraining) }
        if row.isStub { throw Left(reason: .stubModel) }
        if model.source == .host, row.reconstructionSource != .host || row.reconstructionVersion != model.version {
            throw Left(reason: .notMadeWithTheModel)
        }
        let made: AttemptRecord
        do {
            guard let bundle = try corpus.openBundle(row.attempt) else { throw Left(reason: .missingBundle) }
            let (top, settings) = (bundle.input.top, bundle.input.settings)
            if let found = bundle.modelOutputs?.foods, !DepthUse.isUsable(hasDepthSensor: settings.hasDepthSensor, mask: found.top, depth: top.depth) {
                throw Left(reason: .noUsableDepth)
            }
            made = try await replay.run(bundle)
        } catch let left as Left {
            throw left
        } catch {
            throw Left(reason: .notReplayable)
        }
        let entry = EstimationLogEntry(attempt: made, remote: nil, bundle: .written)
        /// The measured volume over the foods; nothing where the method was not worked out.
        func volume(_ method: MethodName) -> Double? {
            let volumes = entry.foods.compactMap { $0.methods[method.rawValue] }
            return volumes.isEmpty ? nil : volumes.compactMap(\.measured).reduce(0, +)
        }
        guard let reliability = entry.ownScaleReliability, let own = volume(.own), let scaled = volume(.scaled), scaled > 0 else {
            throw Left(reason: .noVolume)
        }
        return Sample(reliability: reliability, ratio: own / scaled)
    }

    /// The lowest reliability present at which the captures at or above it are good enough.
    static func threshold(_ samples: [Sample]) -> Double {
        Set(samples.map(\.reliability)).sorted().first { value in
            let reached = samples.filter { $0.reliability >= value }
            return isGoodEnough(out: reached.count(where: \.isOut), of: reached.count)
        } ?? unreached
    }

    /// Whether the exact one-sided 90 % upper bound on the share out (Clopper-Pearson) is 0.10 or less.
    ///
    /// The bound is the share at which `out` or fewer of `count` would be seen one time in ten. The
    /// greater the share the less often that is seen, so the bound is 0.10 or less just where, at a
    /// share of 0.10, it is seen one time in ten or less.
    static func isGoodEnough(out: Int, of count: Int) -> Bool {
        // The binomial probability of each number out, from none.
        var (probability, sum) = (pow(0.9, Double(count)), 0.0)
        for number in 0...out {
            sum += probability
            probability *= Double(count - number) / Double(number + 1) / 9
        }
        return sum <= 0.1
    }
}
