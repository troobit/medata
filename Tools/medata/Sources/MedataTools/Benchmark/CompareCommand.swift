import ArgumentParser
import CoreML
import Estimation
import Foundation
import Training

/// `medata compare`: the same weighed captures with a candidate and with what it would replace
/// (section 6, 16.8). It says what was measured and decides nothing.
struct CompareCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "compare", abstract: "Scores the weighed captures with a candidate and with the incumbent.",
        discussion: "What the incumbent is not given is the build's, from Medata/Resources. What the candidate is not given is the incumbent's."
    )

    @OptionGroup var sides: CompareOptions
    @OptionGroup var shared: SharedOptions

    func run() async throws {
        try await run(resources: Datasets.resources, units: CoreMLSegmenter.configuration.computeUnits)
    }

    /// `resources` is where the build's files are.
    func run(resources: URL, units: MLComputeUnits) async throws {
        let corpus = try Corpus(shared.corpus)
        let report = try await sides.withComparison(resources: resources, units: units) { try await $0.report(in: corpus) }
        try shared.publish(report)
    }
}

struct CompareOptions: ParsableArguments {
    @Option(help: "The segmenter to compare, as an .mlpackage.")
    var candidateSegmenter: URL?

    @Option(help: "The reconstruction model to compare.")
    var candidateReconstruction: URL?

    @Option(help: "The depth-completion model to compare.")
    var candidateDepthCompletion: URL?

    @Option(help: "The food database to compare, with its own factors.")
    var candidateFoodDatabase: URL?

    @Option(help: "The calibration to compare, whose factors take the place of the food database's.")
    var candidateCalibration: URL?

    @Option(help: "The segmenter to compare it with.")
    var incumbentSegmenter: URL?

    @Option(help: "The reconstruction model to compare it with.")
    var incumbentReconstruction: URL?

    @Option(help: "The depth-completion model to compare it with.")
    var incumbentDepthCompletion: URL?

    @Option(help: "The food database to compare it with.")
    var incumbentFoodDatabase: URL?

    @Option(help: "The calibration to compare it with.")
    var incumbentCalibration: URL?

    /// The model files are compiled into a folder that goes when `body` returns.
    func withComparison<Value>(
        resources: URL, units: MLComputeUnits, _ body: (Comparison) async throws -> Value
    ) async throws -> Value {
        try await URL.withTemporaryFolder { folder in
            // On the Mac both sides run their models, so neither has the phone's output (Q73).
            var incumbent = Replay(foodDatabase: try .load(Data(contentsOf: incumbentFoodDatabase ?? resources.appending(path: "FoodDatabase.json"))))
            incumbent.usesRecorded = false
            try await incumbent.take(
                segmenter: incumbentSegmenter ?? ModelRole.segmenter.file(in: resources),
                reconstruction: incumbentReconstruction ?? ModelRole.reconstruction.file(in: resources),
                depthCompletion: incumbentDepthCompletion ?? ModelRole.depthCompletion.file(in: resources),
                calibration: incumbentCalibration, compiledIn: folder.appending(path: "incumbent"), units: units
            )
            var candidate = incumbent
            if let candidateFoodDatabase { candidate.foodDatabase = try .load(Data(contentsOf: candidateFoodDatabase)) }
            try await candidate.take(
                segmenter: candidateSegmenter, reconstruction: candidateReconstruction, depthCompletion: candidateDepthCompletion,
                calibration: candidateCalibration, compiledIn: folder.appending(path: "candidate"), units: units
            )
            return try await body(Comparison(candidate: candidate, incumbent: incumbent))
        }
    }
}

extension Replay {
    /// Takes over what is given and keeps the rest.
    fileprivate mutating func take(
        segmenter: URL?, reconstruction: URL?, depthCompletion: URL?, calibration: URL?, compiledIn folder: URL, units: MLComputeUnits
    ) async throws {
        if let calibration { foodDatabase = try foodDatabase?.calibrated(by: .read(calibration)) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do throws(Refusal) {
            let given = try await GivenModels(
                segmenter: segmenter, reconstruction: reconstruction, depthCompletion: depthCompletion, compiledIn: folder, units: units
            )
            models = models.map { held in
                GivenModels(
                    segmenter: given.segmenter ?? held.segmenter, reconstruction: given.reconstruction ?? held.reconstruction,
                    depthCompletion: given.depthCompletion ?? held.depthCompletion
                )
            }
        } catch {
            models = .failure(error)
        }
    }
}

struct Comparison {
    var candidate: Replay
    var incumbent: Replay

    /// What one side gave for the captures replayed.
    private struct Side {
        var meals: [ScoredMeal] = []
        var attempts: [AttemptOutcome] = []

        /// Adds an attempt, and gives why it has no total to compare; nothing where it has one.
        mutating func add(_ made: AttemptRecord, weighed: WeighedRecord) -> String? {
            attempts.append(AttemptOutcome(EstimationLogEntry(attempt: made, remote: nil, bundle: .written)))
            guard case .estimate(let estimate) = made.outcome else { return made.outcome.failure }
            let rows = ScoredMeal.rows(attempt: made.input.attempt, time: made.input.top.takenAt, estimate: estimate, weighed: weighed)
            guard rows.contains(where: \.isChosen) else { return "no carbohydrate total" }
            meals += rows
            return nil
        }

        var figures: [BenchmarkKey: BenchmarkFigures] {
            Dictionary(uniqueKeysWithValues: benchmark(meals: meals, attempts: attempts).map { ($0.key, $0) })
        }

        /// The mean absolute error of the estimates themselves, over these captures.
        func error(over captures: Set<UUID>) -> Double? {
            ErrorFigures(meals.filter { $0.isChosen && captures.contains($0.attempt) }).mean
        }
    }

    func report(in corpus: Corpus) async throws -> Report {
        var (candidate, incumbent) = (Side(), Side())
        var (captures, skipped): ([[Cell]], SkipTally<AccuracySkip>) = ([], SkipTally())
        var shared: Set<UUID> = []
        for capture in try corpus.weighedCaptures() {
            let attempt = capture.row.attempt
            var (standing, reason) = (capture.standing, String?.none)
            if standing == nil, let record = capture.record {
                do {
                    if let bundle = try corpus.openBundle(attempt) {
                        // A capture only one side can be run on is in neither's figures.
                        let made = (try await self.candidate.run(bundle), try await self.incumbent.run(bundle))
                        let failures = [("candidate", candidate.add(made.0, weighed: record)), ("incumbent", incumbent.add(made.1, weighed: record))]
                            .compactMap { side, failure in failure.map { "\(side): \($0)" } }
                        if failures.isEmpty { shared.insert(attempt) }
                        (standing, reason) = failures.isEmpty ? (.scored, nil) : (.noEstimate, failures.joined(separator: ", "))
                    } else {
                        standing = .skipped(.missingBundle)
                    }
                } catch {
                    (standing, reason) = (.skipped(.notReplayable), "\(error)")
                }
            }
            guard let standing else { continue }
            if case .skipped(let reason) = standing { skipped.add(reason) }
            captures.append([.text(attempt.uuidString), .text(standing.name), .optional(reason)])
        }

        let errors = (candidate: candidate.error(over: shared), incumbent: incumbent.error(over: shared))
        let verdict = Verdict.of(candidate: errors.candidate, incumbent: errors.incumbent, n: shared.count)
        let sides = ["candidate", "incumbent", "difference"]
        return Report(
            tables: [
                Table(title: "captures", columns: ["attempt", "status", "reason"], rows: captures),
                Table(title: "tiers", columns: ["path", "tier", "figure"] + sides, rows: Self.tiers(candidate, incumbent)),
                Table(title: "figures", columns: ["path", "method", "figure"] + sides, rows: Self.figures(candidate, incumbent)),
                Table(
                    title: "verdict", columns: ["verdict", "captures", "candidate_error", "incumbent_error", "difference"],
                    rows: [[.text(verdict.rawValue), .integer(shared.count)] + Self.sides(.optional(errors.candidate), .optional(errors.incumbent))]
                ),
            ],
            skipped: skipped, statement: Report.weighedByChoice
        )
    }

    /// A row for each figure of 14.2 and 14.3, for every path and method either side has.
    private static func figures(_ candidate: Side, _ incumbent: Side) -> [[Cell]] {
        let figures = (candidate.figures, incumbent.figures)
        return benchmark(meals: candidate.meals + incumbent.meals, attempts: candidate.attempts + incumbent.attempts).flatMap { both in
            rows([.text(both.key.path.rawValue), .text(both.key.method)], BenchmarkFigures.columns, figures.0[both.key]?.cells, figures.1[both.key]?.cells)
        }
    }

    /// The same for the figures of 14.10, by path and tier.
    private static func tiers(_ candidate: Side, _ incumbent: Side) -> [[Cell]] {
        tierBenchmark(meals: candidate.meals + incumbent.meals).flatMap { both in
            func cells(_ side: Side) -> [Cell]? {
                tierBenchmark(meals: side.meals).first { $0.path == both.path && $0.tier == both.tier }?.cells
            }
            return rows([.text(both.path.rawValue), .text(both.tier.rawValue)], TierFigures.columns, cells(candidate), cells(incumbent))
        }
    }

    private static func rows(_ key: [Cell], _ names: [String], _ candidate: [Cell]?, _ incumbent: [Cell]?) -> [[Cell]] {
        names.enumerated().map { index, name in key + [.text(name)] + sides(candidate?[index] ?? .absent, incumbent?[index] ?? .absent) }
    }

    /// Both sides' value of a figure and the difference, which is none where either side has no value.
    private static func sides(_ candidate: Cell, _ incumbent: Cell) -> [Cell] {
        let difference: Cell = switch (candidate, incumbent) {
        case (.integer(let candidate), .integer(let incumbent)): .integer(candidate - incumbent)
        case (.number(let candidate), .number(let incumbent)): .number(candidate - incumbent)
        default: .absent
        }
        return [candidate, incumbent, difference]
    }
}
