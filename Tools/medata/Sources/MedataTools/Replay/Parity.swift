import Accelerate
import ArgumentParser
import CoreML
import Estimation
import Foundation
import PhoneRun
import Training

/// `medata parity`: how far the build's models are on this Mac from what they gave on the phone (8.11).
struct ParityCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "parity", abstract: "Compares the bundled models' output on this Mac with what the phone recorded."
    )

    @Argument(help: "The attempts to run; all of the corpus without any.")
    var attempts: [UUID] = []

    @OptionGroup var shared: SharedOptions

    func run() async throws {
        let corpus = try Corpus(shared.corpus)
        let report = try await URL.withTemporaryFolder { folder in
            try await Parity(resources: Datasets.resources, compiledIn: folder).report(attempts, in: corpus)
        }
        try shared.publish(report)
    }
}

struct Parity {
    enum Skip: String, CaseIterable {
        case notInTheCorpus = "not in the corpus"
        case missingBundle = "missing bundle"
        case notReplayable = "not replayable"
        /// Counted for each output: a stub's or a host's, or that of a version the build no longer has.
        case otherModel = "output of a model that is not the build's"
        case noOutput = "no output on the Mac to compare"
    }

    var models: GivenModels
    /// What every model is run on, in place of the units the app runs each on.
    var units: MLComputeUnits?

    init(models: GivenModels, units: MLComputeUnits? = nil) {
        self.models = models
        self.units = units
    }

    /// The model files of a build, whichever it has.
    init(resources: URL, compiledIn folder: URL, units: MLComputeUnits? = nil) async throws {
        self.init(
            models: try await GivenModels(
                segmenter: ModelRole.segmenter.file(in: resources), reconstruction: ModelRole.reconstruction.file(in: resources),
                depthCompletion: ModelRole.depthCompletion.file(in: resources), compiledIn: folder, units: units
            ),
            units: units
        )
    }

    /// Each output of a model the build still has, made again and compared, and the total the
    /// estimator gives with them. An output of any other model stays as it was recorded.
    func report(_ named: [UUID], in corpus: Corpus) async throws -> Report {
        let replay = Replay(models: .success(models)) { $0 == $1 }
        let (attempts, missing) = try corpus.captures(named)
        var skipped = SkipTally<Skip>()
        for _ in 0..<missing { skipped.add(.notInTheCorpus) }
        var (outputs, totals): ([[Cell]], [[Cell]]) = ([], [])
        var overall: [ModelRole: (captures: Int, difference: Difference)] = [:]
        var grams = Difference()
        for attempt in attempts {
            let name = Cell.text(attempt.uuidString)
            do {
                guard let bundle = try corpus.openBundle(attempt) else {
                    skipped.add(.missingBundle)
                    continue
                }
                let recorded = Self.roles.filter { bundle.identity(of: $0) != nil }
                let same = recorded.filter { bundle.identity(of: $0) == models.identity(of: $0) }
                for _ in same.count..<recorded.count { skipped.add(.otherModel) }
                guard !same.isEmpty || recorded.isEmpty else { continue }

                let record = try await replay.run(bundle)
                for role in same {
                    guard let difference = try Difference(role, of: record.modelOutputs, from: bundle.modelOutputs) else {
                        skipped.add(.noOutput)
                        continue
                    }
                    outputs.append([name, .text(role.rawValue)] + difference.cells)
                    overall[role, default: (0, Difference())].captures += 1
                    overall[role]?.difference.add(difference)
                }
                let (total, phone) = (record.outcome.carbohydrate, bundle.outcome.carbohydrate)
                let difference = total.flatMap { total in phone.map { total - $0 } }
                if let difference { grams.add(abs(difference)) }
                totals.append([name, .optional(total), .optional(phone), .optional(difference)])
            } catch {
                skipped.add(.notReplayable)
            }
        }
        let differences = ["values", "largest_difference", "mean_difference"]
        return Report(
            tables: [
                Table(title: "outputs", columns: ["attempt", "model"] + differences, rows: outputs),
                Table(title: "totals", columns: ["attempt", "carbohydrate", "recorded_carbohydrate", "difference"], rows: totals),
                Table(title: "models", columns: ["model", "version", "compute_units", "captures"] + differences, rows: Self.roles.compactMap { role in
                    guard let (captures, difference) = overall[role] else { return nil }
                    return [
                        .text(role.rawValue), .optional(models.identity(of: role)?.version), .text((units ?? role.units).name), .integer(captures),
                    ] + difference.cells
                }),
                Table(title: "carbohydrate", columns: ["captures", "largest_difference", "mean_difference"], rows: [grams.cells]),
            ],
            skipped: skipped
        )
    }

    private static let roles: [ModelRole] = [.segmenter, .reconstruction, .depthCompletion]
}

/// How far a set of values is from another: the largest and the mean absolute difference.
struct Difference {
    private(set) var values = 0
    private(set) var largest = 0.0
    private var sum = 0.0

    var mean: Double? { values > 0 ? sum / Double(values) : nil }

    var cells: [Cell] { [.integer(values), .optional(values > 0 ? largest : nil), .optional(mean)] }

    init() {}

    mutating func add(_ value: Double) {
        (values, largest, sum) = (values + 1, max(largest, value), sum + value)
    }

    mutating func add(_ other: Difference) {
        (values, largest, sum) = (values + other.values, max(largest, other.largest), sum + other.sum)
    }
}

extension Difference {
    /// Between a model's output now and the recorded one: the segmenter's scores for every photo,
    /// or a shape model's distances in millimetres. Nothing where either is missing.
    init?(_ role: ModelRole, of now: ModelOutputs?, from recorded: ModelOutputs?) throws {
        guard let now = try now.flatMap({ try Self.output($0, role) }), let recorded = try recorded.flatMap({ try Self.output($0, role) }) else { return nil }
        self.init(of: now, from: recorded)
    }

    /// Between two outputs of one model. Nothing where they are of different kinds or sizes.
    init?(of now: RunOutput, from other: RunOutput) {
        switch (now, other) {
        case (.scores(let now), .scores(let other)): self.init(of: Self.floats(now.values), from: Self.floats(other.values))
        case (.depth(let now), .depth(let other)): self.init(of: now.distances, from: other.distances)
        default: return nil
        }
    }

    private init?(of now: [Float], from recorded: [Float]) {
        guard now.count == recorded.count else { return nil }
        self.init()
        for start in stride(from: 0, to: now.count, by: 1 << 16) {
            let range = start..<min(start + 1 << 16, now.count)
            // A pixel for which either has no distance has no difference.
            let part = vDSP.absolute(vDSP.subtract(now[range], recorded[range]))
            let total = vDSP.sum(part)
            if total.isFinite {
                (values, largest, sum) = (values + part.count, max(largest, Double(vDSP.maximum(part))), sum + Double(total))
            } else {
                for value in part where value.isFinite { add(Double(value)) }
            }
        }
    }

    private static func output(_ outputs: ModelOutputs, _ role: ModelRole) throws -> [Float]? {
        switch role {
        case .segmenter: floats(outputs.top.values) + (outputs.oblique.map { floats($0.values) } ?? [])
        case .reconstruction: try outputs.volume.flatMap(RecordedReconstruction.init)?.reconstruction.depth.distances
        case .depthCompletion: try outputs.volume.flatMap(RecordedCompletion.init)?.depth.distances
        }
    }

    /// 16-bit floats as 32-bit ones.
    private static func floats(_ halves: Data) -> [Float] {
        let count = halves.count / MemoryLayout<Float16>.size
        return halves.withUnsafeBytes { halves in
            [Float](unsafeUninitializedCapacity: count) { floats, written in
                var source = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: halves.baseAddress), height: 1, width: UInt(count), rowBytes: halves.count
                )
                var place = vImage_Buffer(data: floats.baseAddress, height: 1, width: UInt(count), rowBytes: count * MemoryLayout<Float>.size)
                written = vImageConvert_Planar16FtoPlanarF(&source, &place, 0) == kvImageNoError ? count : 0
            }
        }
    }
}

extension MLComputeUnits {
    fileprivate var name: String {
        switch self {
        case .cpuOnly: "cpu"
        case .cpuAndGPU: "cpu, gpu"
        case .cpuAndNeuralEngine: "cpu, neural engine"
        case .all: "all"
        @unknown default: "\(rawValue)"
        }
    }
}
