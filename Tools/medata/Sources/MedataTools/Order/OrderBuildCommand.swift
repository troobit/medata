import ArgumentParser
import Estimation
import Foundation
import GRDB
import Training

/// `medata order`: the estimate order a build ships.
struct OrderCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "order", abstract: "Builds the estimate order.", subcommands: [OrderBuildCommand.self]
    )
}

/// `medata order build`: one estimate order for each capture path, from the corpus's weighed
/// captures and the kept remote answers (16.10, 16.11). `--out` is the order file.
struct OrderBuildCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "build", abstract: "Builds one estimate order for each capture path from the weighed captures.")

    @Option(help: "The previous build's estimate order; the default order without one.")
    var previous: URL?

    @OptionGroup var shared: SharedOptions

    func run() async throws {
        let previous = try previous.map { try JSONDecoder().decode(EstimateOrder.self, from: Data(contentsOf: $0)) }
        let (order, report) = try await OrderBuild(previous: previous).build(in: try Corpus(shared.corpus))
        print(report.text)
        try shared.write(try OrderBuild.file(order))
    }
}

struct OrderBuild {
    /// The previous build's order: where each path starts, and what the replays choose by.
    var previous: EstimateOrder?

    /// The file as the estimation design defines it, for `bundle.py order`.
    static func file(_ order: EstimateOrder) throws -> Data {
        try JSONEncoder.file.encode(File(order)) + Data("\n".utf8)
    }

    func build(in corpus: Corpus) async throws -> (order: EstimateOrder, report: Report) {
        let (evidence, skipped) = try await evidence(in: corpus)
        var paths: [CapturePath: PathOrder] = [:]
        var (entries, pairs): ([[Cell]], [[Cell]]) = ([], [])
        for path in CapturePath.allCases {
            let result = OrderFit.path(start: previous?.paths[path], evidence: evidence[path] ?? OrderFit.Evidence())
            paths[path] = result.order
            entries += result.figures.enumerated().map { place, figures in
                [
                    .text(path.rawValue), .integer(place + 1), .text(figures.entry), .integer(figures.count), .optional(figures.meanAbsoluteError),
                    .optional(figures.interval),
                ]
            }
            pairs += result.pairs.map { pair in
                [
                    .text(path.rawValue), .text(pair.lower), .text(pair.higher), .integer(pair.shared), .optional(pair.meanDifference), .optional(pair.p),
                    pair.moved ? "moved" : "unresolved",
                ]
            }
        }
        var order = EstimateOrder(version: "", paths: paths)
        order.version = try File(order).contentVersion
        let report = Report(
            tables: [
                Table(title: "order", columns: ["version"], rows: [[.text(order.version)]]),
                Table(title: "pairs", columns: ["path", "lower", "higher", "shared", "mean_difference", "p", "result"], rows: pairs),
                Table(title: "entries", columns: ["path", "place", "entry", "captures", "mean_absolute_error", "interval"], rows: entries),
            ],
            skipped: skipped, statement: Report.weighedByChoice
        )
        return (order, report)
    }

    /// What every entry estimated for each weighed capture on the scoring side, by capture path (7.6, 16.12).
    private func evidence(in corpus: Corpus) async throws -> ([CapturePath: OrderFit.Evidence], SkipTally<AccuracySkip>) {
        let answers = Dictionary(grouping: try await corpus.index.read { try RemoteScoreRow.fetchAll($0, sql: "SELECT * FROM remote_scores ORDER BY attempt, model") }, by: \.attempt)
        let models = Set(answers.values.joined().map(\.model)).sorted()
        // The order given takes the place of one the user had set, so each capture's chosen method is the previous order's.
        let replay = Replay(order: previous ?? .default)
        var evidence = Dictionary(uniqueKeysWithValues: CapturePath.allCases.map { ($0, OrderFit.Evidence(remoteModels: models)) })
        var skipped = SkipTally<AccuracySkip>()
        for capture in try corpus.weighedCaptures() {
            if let standing = capture.standing {
                if case .skipped(let reason) = standing { skipped.add(reason) }
                continue
            }
            let attempt = capture.row.attempt
            guard let truth = capture.record?.carbohydrate else { continue }
            do {
                guard let bundle = try corpus.openBundle(attempt) else {
                    skipped.add(.missingBundle)
                    continue
                }
                let made = try await replay.run(bundle)
                guard case .estimate(let estimate) = made.outcome else { continue }
                guard estimate.models.source != .stub else {
                    skipped.add(.stubModel)
                    continue
                }
                var scored: [String: Double] = [:]
                for method in estimate.foods.flatMap(\.methods).map(\.method) where scored[method.rawValue] == nil {
                    scored[method.rawValue] = estimate.total(by: method)
                }
                // An answer is of the capture as the previous order gives it, and of no other (8.10).
                let database = try replay.database(for: bundle)
                for row in answers[attempt] ?? [] where !row.rescore && row.method == estimate.chosenMethod?.rawValue {
                    guard let kept = try? RemoteScore.kept(row, in: corpus), let answer = kept.answer else { continue }
                    for way in [RemoteWay.whole, .named] {
                        scored[OrderEntry.remote(row.model, way: way).boundKey] = RemoteScore.total(
                            applying: answer, way, to: estimate, of: made.input, record: kept.record, database: database
                        )
                    }
                }
                evidence[estimate.path]?.truth[attempt] = truth
                for (entry, total) in scored { evidence[estimate.path]?.estimates[entry, default: [:]][attempt] = total }
            } catch {
                skipped.add(.notReplayable)
            }
        }
        return (evidence, skipped)
    }

    /// `estimate-order.json`: a path's bounds only where it has some, and nothing of the user's setting.
    private struct File: Encodable {
        struct Path: Encodable {
            var entries: [OrderEntry]
            var bounds: [String: Double]?
        }

        var version: String
        var paths: [String: Path]

        init(_ order: EstimateOrder) {
            version = order.version
            paths = Dictionary(uniqueKeysWithValues: order.paths.map { path, order in
                (path.rawValue, Path(entries: order.entries, bounds: order.bounds.isEmpty ? nil : order.bounds))
            })
        }

        /// The first twelve digits of the SHA-256 of the paths as they are written, so the same orders have the same version.
        var contentVersion: String {
            get throws { String(try JSONEncoder.file.encode(paths).sha256.prefix(12)) }
        }
    }
}
