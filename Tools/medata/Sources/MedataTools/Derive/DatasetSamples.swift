import ArgumentParser
import Estimation
import Foundation
import Training

/// `medata dataset-samples`: calibration samples from a dataset whose dishes have a depth image and
/// weights, each measured by the phone's own estimator (7.2).
struct DatasetSamplesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "dataset-samples", abstract: "Makes calibration samples from a dataset with the phone's estimator."
    )

    @Argument(help: "The dataset, by its identifier: nutrition5k or metafood3d.")
    var dataset: String

    @OptionGroup var corpus: CorpusOption

    @Option(help: "The folder to write.")
    var out: URL

    func run() async throws {
        let resources = Datasets.tools.appending(path: "../Medata/Resources").standardized
        let report = try await URL.withTemporaryFolder { folder in
            let samples = try DatasetSamples(
                models: await Parity(resources: resources, compiledIn: folder).models,
                foodDatabase: FoodDatabase.load(Data(contentsOf: resources.appending(path: "FoodDatabase.json")))
            )
            return try await samples.run(dataset, dishes: DishReader(dataset: dataset), out: out)
        }
        print(report.text)
    }
}

struct DatasetSamples {
    enum Skip: String, CaseIterable {
        // As the readers say them.
        case testSplit = "published test split"
        case noListFood = "no food of the food list"
        case noWeight = "no weight"
        case outOfBand = "depth out of band"
        case unitCheck = "unit check"
        case noEstimate = "no estimate"
    }

    private let estimator: Estimator

    init(models: GivenModels, foodDatabase: FoodDatabase, wait: ModelWait = ModelWait()) throws(Refusal) {
        guard models.segmenter != nil else { throw Refusal("the build has no segmenter to find the food with") }
        let models = BuildModels(given: models)
        let volume = MacVolume(standard: StandardVolume(models: models, order: .default, wait: wait))
        estimator = Estimator(models: models, foodDatabase: foodDatabase, order: .default, volume: volume, wait: wait)
    }

    func run(_ dataset: String, dishes: DishReader, out: URL) async throws -> Report {
        var skipped = SkipTally<Skip>()
        var (measured, samples) = (0, [CalibrationSample]())
        while let next = try dishes.next() {
            switch next {
            case .skipped(let reason):
                guard let reason = Skip(rawValue: reason) else { throw Refusal("the reader of \(dataset) skips a dish for `\(reason)`") }
                skipped.add(reason)
            case .dish(let dish):
                let entry = EstimationLogEntry(attempt: await estimator.run(dish.input), remote: nil, bundle: .off)
                guard entry.result == .estimate else {
                    skipped.add(.noEstimate)
                    continue
                }
                measured += 1
                samples += dish.samples(dataset, entry)
            }
        }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try CalibrationSample.write(samples, in: out)
        return Report(
            tables: [
                Table(title: "samples", columns: ["dataset", "dishes", "samples", "with_a_volume"], rows: [[
                    .text(dataset), .integer(measured), .integer(samples.count), .integer(samples.count { !$0.volumes.isEmpty }),
                ]]),
            ],
            skipped: skipped
        )
    }
}

/// The models of a build: those it has, and no stub in place of another.
struct BuildModels: ModelProvider {
    var given: GivenModels

    func segmenter() throws -> any SegmenterModel {
        guard let segmenter = given.segmenter else { throw Refusal("no segmenter") }
        return segmenter
    }

    func reconstruction() -> (any ReconstructionModel)? { given.reconstruction }
    func depthCompletion() -> (any DepthCompletionModel)? { given.depthCompletion }
}

/// A dish or a rendered object of a dataset.
struct Dish {
    var name: String
    /// By food of the food list, and `unknown_food` for what is of none.
    var grams: [String: Double]
    var photo: Data
    /// Of the photo's view and size. Every distance has the highest confidence.
    var depth: DepthMap

    /// The dish as the phone would capture it: one photo, taken straight down.
    var input: CaptureInput {
        let top = CapturedFrame(
            role: .topDown, takenAt: Date(timeIntervalSince1970: 0), photo: photo, size: depth.size, lens: depth.lens,
            pose: CameraPose(worldFromCamera: .rotation(about: Vector3(1, 0, 0), degrees: 90)), depth: depth, sessionGeneration: 0,
            displayOrientation: .up
        )
        return CaptureInput(
            attempt: UUID(), path: .oneView, top: top, oblique: nil, card: nil,
            settings: CaptureSettings(path: .oneView, hasDepthSensor: true, obliqueTiltUnlocked: false, estimateOrder: nil)
        )
    }

    /// One for each of its foods. All that is found on a dish of one food is that food, whatever the
    /// segmenter calls it. On any other, a food's regions are those the segmenter gives its name (Q76).
    func samples(_ dataset: String, _ entry: EstimationLogEntry) -> [CalibrationSample] {
        FoodList.foods.map(\.key).compactMap { food in
            grams[food].map { grams in
                let regions = entry.foods.filter { self.grams.count == 1 || $0.food == food }
                return CalibrationSample(
                    capture: name, use: nil, split: .fit, source: dataset, path: entry.path, food: food, grams: grams,
                    volumes: entry.volumes(of: Set(regions.map(\.number)))
                )
            }
        }
    }
}

/// The dishes of a dataset, as `Tools/datasets/samples.py` reads them and writes them to its
/// standard output: for each a line of JSON, then the photo's bytes, then its distances in
/// millimetres as little-endian 32-bit floats, 0 for none.
final class DishReader {
    enum Item {
        case dish(Dish)
        /// Left out by the reader, with its reason.
        case skipped(String)
    }

    private struct Line: Decodable {
        var name: String
        var skipped: String?
        var grams: [String: Double]?
        var size: [Int]?
        var lens: [Double]?
        var photoBytes: Int?
    }

    private let process = Process()
    private let output = Pipe()
    private let wait: () -> Void
    private var held = Data()

    convenience init(dataset: String) throws {
        try self.init(["uv", "run", "--project", Datasets.tools.path(percentEncoded: false), "python", "-m", "datasets.samples", dataset])
    }

    /// Starts a command, found as the shell finds it. What it says of a failure goes to the terminal.
    init(_ command: [String]) throws {
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = command
        process.standardOutput = output
        wait = try process.start()
    }

    deinit {
        if process.isRunning { process.terminate() }
    }

    /// Nothing after the last dish. A reader that failed is refused.
    func next() throws -> Item? {
        guard let text = try line() else {
            wait()
            guard process.terminationStatus == 0 else { throw Refusal("the dataset's reader ended with status \(process.terminationStatus)") }
            return nil
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let line = try decoder.decode(Line.self, from: text)
        if let reason = line.skipped { return .skipped(reason) }
        guard let grams = line.grams, let size = line.size, size.count == 2, let lens = line.lens, lens.count == 4, let photoBytes = line.photoBytes else {
            throw Refusal("the dataset's reader gives \(line.name) in another form")
        }
        let view = PixelSize(width: size[0], height: size[1])
        let photo = try bytes(photoBytes)
        let distances = try bytes(view.count * MemoryLayout<Float>.size).withUnsafeBytes { $0.bindMemory(to: Float.self).map { $0 > 0 ? $0 : .nan } }
        return .dish(Dish(name: line.name, grams: grams, photo: photo, depth: DepthMap(
            size: view, lens: LensParameters(fx: lens[0], fy: lens[1], cx: lens[2], cy: lens[3], size: view), millimetres: distances,
            confidence: distances.map { $0.isNaN ? 0 : DepthMap.highestConfidence }
        )))
    }

    private func line() throws -> Data? {
        while true {
            if let end = held.firstIndex(of: UInt8(ascii: "\n")) {
                defer { held = Data(held[(end + 1)...]) }
                return Data(held[..<end])
            }
            guard try more() else { return nil }
        }
    }

    private func bytes(_ count: Int) throws -> Data {
        while held.count < count {
            guard try more() else { throw Refusal("the dataset's reader ended in the middle of a dish") }
        }
        defer { held = Data(held.dropFirst(count)) }
        return Data(held.prefix(count))
    }

    private func more() throws -> Bool {
        guard let part = try output.fileHandleForReading.read(upToCount: 1 << 20), !part.isEmpty else { return false }
        held.append(part)
        return true
    }
}
