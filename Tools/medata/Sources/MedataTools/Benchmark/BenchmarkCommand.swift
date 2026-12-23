import ArgumentParser
import Estimation
import Foundation
import Training

/// `medata benchmark`: scores the corpus's weighed captures as the phone's Benchmark page does, with
/// the models and data files each bundle names or with those given (8.4, 8.5, 8.12, 16.7).
struct BenchmarkCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "benchmark", abstract: "Scores every weighed capture, by capture path and method."
    )

    @OptionGroup var given: ReplayOptions
    @OptionGroup var shared: SharedOptions

    func run() async throws {
        let corpus = try Corpus(shared.corpus)
        let report = try await given.withReplay { try await $0.accuracyReport(in: corpus) }
        try shared.publish(report)
    }
}

extension Replay {
    /// What one weighed capture gives when it is replayed.
    private struct Scoring {
        var standing: Standing
        var reason: String?
        var source = ModelSource.bundled
        var meals: [ScoredMeal] = []
        var missed: [MissedFood] = []
    }

    func accuracyReport(in corpus: Corpus) async throws -> Report {
        let uses = Dictionary(uniqueKeysWithValues: try await corpus.index.read { try CaptureRow.fetchAll($0) }.map { ($0.attempt, $0.use) })
        let (entries, corrections) = (try corpus.stored(EstimationLogEntry.self, in: "log_entries", "entry"), try corpus.stored([Correction].self, in: "corrections"))
        var skipped = SkipTally<AccuracySkip>()
        for _ in 0..<(entries.unreadable + corrections.unreadable) { skipped.add(.unreadable) }

        var (captures, meals, missed): ([[Cell]], [ModelSource: [ScoredMeal]], FoodsMissed) = ([], [:], FoodsMissed())
        for capture in try corpus.weighedCaptures() {
            let attempt = capture.row.attempt
            var (standing, reason) = (capture.standing, String?.none)
            // A capture that is not scored still tells which of its weighed foods were missed.
            if capture.isEvidence, let record = capture.record {
                let made = await score(attempt, record, corrections: corrections.values[attempt] ?? [], in: corpus)
                missed.add(made.missed, of: attempt, source: made.source)
                if standing == nil {
                    (standing, reason) = (made.standing, made.reason)
                    meals[made.source, default: []] += made.meals
                }
            }
            guard let standing else { continue }
            if case .skipped(let reason) = standing { skipped.add(reason) }
            captures.append([.text(attempt.uuidString), .text(standing.name), .optional(reason)])
        }

        // A Mac's models are reported apart from the build's (17.5).
        let groups: [(source: ModelSource, meals: [ScoredMeal], entries: [EstimationLogEntry])] = [.bundled, .host].map { source in
            (source, meals[source] ?? [], entries.values.values.filter { $0.models.source == source })
        }
        return Report(
            tables: [
                Table(title: "captures", columns: ["attempt", "status", "reason"], rows: captures),
                missed.table,
                Self.depthAgreement(groups.map { ($0.source, $0.entries.filter { uses[$0.attempt] != .training }) }),
                Table(title: "tiers", columns: ["models", "path", "tier"] + TierFigures.columns, rows: groups.flatMap { group in
                    tierBenchmark(meals: group.meals).map { [.text(group.source.rawValue), .text($0.path.rawValue), .text($0.tier.rawValue)] + $0.cells }
                }),
                Table(title: "figures", columns: ["models", "path", "method"] + BenchmarkFigures.columns, rows: groups.flatMap { group in
                    // Each group is counted among its own attempts.
                    benchmark(meals: group.meals, attempts: group.entries.map { entry in
                        AttemptOutcome(path: entry.path, modelsBundled: true, result: entry.result, choosable: entry.choosableMethods)
                    }).map { [.text(group.source.rawValue), .text($0.key.path.rawValue), .text($0.key.method)] + $0.cells }
                }),
            ],
            skipped: skipped, statement: Report.weighedByChoice
        )
    }

    private func score(_ attempt: UUID, _ record: WeighedRecord, corrections: [Correction], in corpus: Corpus) async -> Scoring {
        do {
            guard let bundle = try corpus.openBundle(attempt) else { return Scoring(standing: .skipped(.missingBundle)) }
            let made = try await run(bundle)
            guard case .estimate(var estimate) = made.outcome, let outputs = made.modelOutputs else {
                return Scoring(standing: .noEstimate, reason: made.outcome.failure)
            }
            let source = estimate.models.source
            guard source != .stub else { return Scoring(standing: .skipped(.stubModel)) }
            let missed = try MissedFood.missed(by: estimate, found: outputs.foods, of: record, corrections: corrections, in: bundle)
            // `rows` gives none for a Mac's models, which here have figures of their own.
            for index in estimate.models.indices { estimate.models[index].identity.source = .bundled }
            let meals = ScoredMeal.rows(attempt: attempt, time: made.input.top.takenAt, estimate: estimate, weighed: record)
            let hasTotal = meals.contains(where: \.isChosen)
            return Scoring(
                standing: hasTotal ? .scored : .noEstimate, reason: hasTotal ? nil : "no carbohydrate total", source: source,
                meals: hasTotal ? meals : [], missed: missed
            )
        } catch {
            return Scoring(standing: .skipped(.notReplayable), reason: "\(error)")
        }
    }

    /// How far the reconstruction's own scale was from depth's, as the phone recorded it (16.7).
    private static func depthAgreement(_ groups: [(source: ModelSource, entries: [EstimationLogEntry])]) -> Table {
        Table(title: "depth_agreement", columns: ["models", "captures", "with_factor", "median_factor", "within_10_percent"], rows: groups.map { source, entries in
            let usable = entries.filter { ($0.depthCoverage ?? 0) >= DepthUse.leastCoverage }
            let factors = usable.compactMap(\.depthScaleFactor)
            return [
                .text(source.rawValue), .integer(usable.count), .integer(factors.count), .optional(factors.median),
                .optional(factors.isEmpty ? nil : Double(factors.count { (0.9...1.1).contains($0) }) / Double(factors.count)),
            ]
        })
    }
}

extension BenchmarkFigures {
    /// The names of `cells`. Shares are from 0 to 1, the percentage error's included.
    static let columns = [
        "meals", "chosen_meals", "mean_absolute_error", "interval", "mean_absolute_percentage_error", "percentage_meals", "within_10_g",
        "completion_rate", "attempts",
    ]

    var cells: [Cell] {
        [
            .integer(count), .integer(chosenCount), .optional(meanAbsoluteError), .optional(interval), .optional(meanAbsolutePercentageError),
            .integer(percentageCount), .optional(withinTenGrams), .optional(completionRate), .integer(attempts),
        ]
    }
}

extension TierFigures {
    static let columns = ["meals", "mean_absolute_error", "within_10_g"]

    var cells: [Cell] { [.integer(count), .optional(meanAbsoluteError), .optional(withinTenGrams)] }
}
