import ArgumentParser
import CoreML
import Estimation
import Foundation
import Training

/// `medata replay`: runs captures of the corpus through the estimator again and reports what it
/// gives beside what the phone recorded (8.1 to 8.3).
struct ReplayCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "replay", abstract: "Runs captures through the phone's estimator again.")

    @Argument(help: "The attempts to replay; all of the corpus without any.")
    var attempts: [UUID] = []

    @OptionGroup var given: ReplayOptions
    @OptionGroup var shared: SharedOptions

    func run() async throws {
        let corpus = try Corpus(shared.corpus)
        let report = try await given.withReplay { try await $0.report(attempts, in: corpus, asRecorded: given.isEmpty) }
        try shared.publish(report)
    }
}

/// The compute units models run on, as `--units` names them.
enum UnitsOption: String, CaseIterable, ExpressibleByArgument {
    case app, cpu
    case neuralEngine = "neural-engine"
    case gpu, all

    /// Nothing for `app`: each model then has the units the app runs it on.
    var coreML: MLComputeUnits? {
        switch self {
        case .app: nil
        case .cpu: .cpuOnly
        case .neuralEngine: .cpuAndNeuralEngine
        case .gpu: .cpuAndGPU
        case .all: .all
        }
    }
}

/// What a command that replays may be given in place of what each bundle names (8.1).
struct ReplayOptions: ParsableArguments {
    @Option(help: "The segmenter to run, as an .mlpackage.")
    var segmenter: URL?

    @Option(help: "The reconstruction model to run.")
    var reconstruction: URL?

    @Option(help: "The depth-completion model to run.")
    var depthCompletion: URL?

    @Flag(help: "Gives each model the app bundles that is not named.")
    var bundled = false

    @Option(help: "The compute units for every model given; neural-engine and gpu include the CPU.")
    var units = UnitsOption.app

    @Option(help: "The seconds each run of a model is waited for.")
    var wait = Int(ModelWait.standard.components.seconds)

    @Option(help: "The food database to use.")
    var foodDatabase: URL?

    @Option(help: "The calibration whose factors take the place of the food database's.")
    var calibration: URL?

    @Option(help: "The estimate order to use, whatever order the user had set.")
    var order: URL?

    /// Whether nothing takes the place of what a bundle names. The units and the wait replace nothing.
    var isEmpty: Bool {
        !bundled && [segmenter, reconstruction, depthCompletion, foodDatabase, calibration, order].allSatisfy { $0 == nil }
    }

    /// The model named or, with `--bundled`, the one in `resources`.
    func file(of role: ModelRole, in resources: URL) -> URL? {
        let named = switch role {
        case .segmenter: segmenter
        case .reconstruction: reconstruction
        case .depthCompletion: depthCompletion
        }
        return named ?? (bundled ? role.file(in: resources) : nil)
    }

    /// The model files are compiled into a folder that goes when `body` returns.
    func withReplay<Value>(_ body: (Replay) async throws -> Value) async throws -> Value {
        var replay = Replay(
            foodDatabase: try foodDatabase.map { try FoodDatabase.load(Data(contentsOf: $0)) }, calibration: try calibration.map(CalibrationFile.read),
            order: try order.map { try JSONDecoder().decode(EstimateOrder.self, from: Data(contentsOf: $0)) }
        )
        replay.limit = { [wait] in .seconds(wait) }
        let resources = Datasets.resources
        return try await URL.withTemporaryFolder { folder in
            do throws(Refusal) {
                replay.models = .success(try await GivenModels(
                    segmenter: file(of: .segmenter, in: resources), reconstruction: file(of: .reconstruction, in: resources),
                    depthCompletion: file(of: .depthCompletion, in: resources), compiledIn: folder, units: units.coreML
                ))
            } catch {
                replay.models = .failure(error)
            }
            return try await body(replay)
        }
    }
}

extension URL {
    /// Gives a new empty folder, removed afterwards.
    static func withTemporaryFolder<Value>(_ body: (URL) async throws -> Value) async throws -> Value {
        let folder = URL.temporaryDirectory.appending(path: "medata-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await body(folder)
    }
}

extension Corpus {
    enum Skip: String, CaseIterable {
        case notInTheCorpus = "not in the corpus"
        case missingBundle = "missing bundle"
        case notReplayable = "not replayable"
    }

    /// The captures named, or all of them, by time, and how many of those named the index does not have.
    func captures(_ named: [UUID]) throws -> (attempts: [UUID], missing: Int) {
        let all = try index.read { try UUID.fetchAll($0, sql: "SELECT attempt FROM captures ORDER BY time, attempt") }
        guard !named.isEmpty else { return (all, 0) }
        return (all.filter(named.contains), Set(named).subtracting(all).count)
    }

    /// A capture's bundle; nothing where the corpus has none.
    func openBundle(_ attempt: UUID) throws -> CaptureBundle? {
        let file = self[Self.bundle(attempt)]
        guard file.isThere else { return nil }
        do {
            return try CaptureBundle(contentsOf: file)
        } catch {
            throw Refusal("its bundle is damaged or of a newer format")
        }
    }
}

/// What came of one capture's replay (8.3).
enum ReplayStatus: String {
    case replayed
    case noEstimate = "no estimate"
    case missingBundle = "missing bundle"
    case notReplayable = "not replayable"
}

extension Replay {
    /// The largest difference between two totals in grams that is no mismatch (8.2).
    static let tolerance = 0.01

    /// Replays each capture, whatever becomes of the others. `asRecorded` is whether nothing is
    /// given in place of what the bundles name: only then is a difference a mismatch.
    func report(_ named: [UUID], in corpus: Corpus, asRecorded: Bool) async throws -> Report {
        let (attempts, missing) = try corpus.captures(named)
        var skipped = SkipTally<Corpus.Skip>()
        for _ in 0..<missing { skipped.add(.notInTheCorpus) }
        var (captures, mismatches, entries): ([[Cell]], [[Cell]], [[Cell]]) = ([], [], [])
        var grams = Difference()
        for attempt in attempts {
            let name = Cell.text(attempt.uuidString)
            func leaveOut(_ status: ReplayStatus, _ reason: String? = nil) {
                captures.append([name, .text(status.rawValue), .optional(reason), .absent, .absent, .absent, .absent])
            }
            do {
                guard let bundle = try corpus.openBundle(attempt) else {
                    skipped.add(.missingBundle)
                    leaveOut(.missingBundle)
                    continue
                }
                // The replay sends no remote request, so the entry has none of the phone's.
                let entry = EstimationLogEntry(attempt: try await run(bundle), remote: nil, bundle: .written)
                let (total, recorded) = (entry.carbohydrate, bundle.outcome.carbohydrate)
                let difference = total.flatMap { total in recorded.map { total - $0 } }
                if let difference { grams.add(abs(difference)) }
                let status: ReplayStatus = entry.result == .estimate ? .replayed : .noEstimate
                captures.append([
                    name, .text(status.rawValue), .optional(entry.refusal?.rawValue ?? entry.error), .optional(entry.chosenMethod), .optional(total),
                    .optional(recorded), .optional(difference),
                ])
                entries.append([name, .json(entry)])
                let isMismatch = entry.result != bundle.manifest.result || (total == nil) != (recorded == nil) || abs(difference ?? 0) > Self.tolerance
                if isMismatch {
                    mismatches.append([name, .text(entry.result.rawValue), .text(bundle.manifest.result.rawValue), .optional(difference)])
                }
            } catch {
                skipped.add(.notReplayable)
                leaveOut(.notReplayable, "\(error)")
            }
        }
        // The entries are long, so what is read first is printed last.
        var tables = [
            Table(title: "log_entries", columns: ["attempt", "entry"], rows: entries),
            Table(
                title: "captures", columns: ["attempt", "status", "reason", "chosen_method", "carbohydrate", "recorded_carbohydrate", "difference"],
                rows: captures
            ),
        ]
        if asRecorded { tables.append(Table(title: "mismatches", columns: ["attempt", "result", "recorded_result", "difference"], rows: mismatches)) }
        tables.append(Table(title: "carbohydrate", columns: ["captures", "largest_difference", "mean_difference"], rows: [grams.cells]))
        return Report(tables: tables, skipped: skipped)
    }
}

extension EstimateOutcome {
    /// The total in grams; nothing after a refusal or an error.
    var carbohydrate: Double? {
        if case .estimate(let estimate) = self { estimate.totals.carbohydrate } else { nil }
    }
}
