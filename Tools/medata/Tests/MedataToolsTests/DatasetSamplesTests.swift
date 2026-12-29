import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata dataset-samples` (7.2) over dishes in the form `Tools/datasets/samples.py` writes them.
struct DatasetSamplesTests {
    private static let rice = 0, chips = 7, peas = 17
    /// A pixel is 1.5 mm at the surface, less than a cell of the estimator's grid.
    private static let lens = LensParameters(fx: 232, fy: 232, cx: 160, cy: 120, size: PixelSize(width: 320, height: 240))

    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
    }

    private struct Line: Encodable {
        var name: String
        var grams: [String: Double]
        var size = [320, 240]
        var lens = [232.0, 232, 160, 120]
        var photo_bytes: Int
    }

    /// A photo of a disc and the depth of a dome 30 mm high on a surface 350 mm away. The first pixel has no reading.
    private func dish(_ name: String, _ grams: [String: Double]) async throws -> Data {
        let photo = try TestCapture.photo(Self.lens.size)
        var depth = try await StubReconstruction().reconstruct(photo: photo, lens: Self.lens).depth.distances
        depth[0] = 0
        let line = Line(name: name, grams: grams, photo_bytes: photo.count)
        return try JSONEncoder().encode(line) + Data("\n".utf8) + photo + depth.withUnsafeBytes { Data($0) }
    }

    private func skipped(_ reason: String) -> Data { Data(#"{"name": "x", "skipped": "\#(reason)"}"#.utf8) + Data("\n".utf8) }

    private func reader(_ dishes: [Data]) throws -> DishReader {
        let file = folder.url.appending(path: "dishes")
        try dishes.reduce(Data(), +).write(to: file)
        return try DishReader(["cat", file.path()])
    }

    private var out: URL { folder.url.appending(path: "out") }

    /// What the command reports, with a segmenter that finds these foods side by side.
    private func run(_ dishes: [Data], finding foods: [Int] = [rice]) async throws -> Report {
        let models = GivenModels(segmenter: SplitSegmenter(inputSide: Self.lens.size.width, foods: foods), reconstruction: TestReconstruction(), depthCompletion: nil)
        return try await DatasetSamples(models: models, foodDatabase: TestCapture.database()).run("nutrition5k", dishes: reader(dishes), out: out)
    }

    private struct Sample: Decodable {
        var capture: String
        var use: String?
        var split: String
        var source: String
        var path: String
        var food: String
        var grams: Double
        var volumes: [String: Double]
    }

    private func samples() throws -> [Sample] {
        try String(contentsOf: out.appending(path: "calibration-samples.jsonl"), encoding: .utf8).split(separator: "\n").map {
            try JSONDecoder().decode(Sample.self, from: Data($0.utf8))
        }
    }

    @Test func aDishGivesOneLineForEachFoodItIsMappedTo() async throws {
        let report = try await run([dish("dish_1", ["white_rice": 80.5, "peas": 20, "egg": 9, "unknown_food": 4])], finding: [Self.peas, Self.chips, Self.rice])
        let samples = try samples()
        #expect(samples.map(\.food) == ["white_rice", "egg", "peas"] && samples.map(\.grams) == [80.5, 9, 20])
        for sample in samples {
            #expect(sample.capture == "dish_1" && sample.source == "nutrition5k" && sample.split == "fit" && sample.use == nil && sample.path == "oneView")
        }
        // The disc is in three bands. What lies in the middle one is no food of the dish, and no egg was found.
        #expect(Set(samples[0].volumes.keys) == ["depth", "scaled", "own"])
        #expect(try abs(#require(samples[0].volumes["depth"]) - #require(samples[2].volumes["depth"])) < 10)
        #expect(samples[1].volumes.isEmpty)
        #expect(report.tables[0].rows[0].map(\.text) == ["nutrition5k", "1", "3", "2"])
    }

    /// The dome is 64 pixels in radius, 96.6 mm at the surface. A point of height h lies (350 − h) ÷ 350 as
    /// far out as its pixel does at the surface, so ∫ h dA is 549 cm³, where half an ellipsoid has 586.
    @Test(arguments: [[rice], [peas], [peas, FoodList.unknownFood, chips]]) func aDishOfOneFoodIsThatFoodWhateverIsFound(_ found: [Int]) async throws {
        _ = try await run([dish("dish_1", ["white_rice": 300])], finding: found)
        let samples = try samples()
        #expect(samples.map(\.food) == ["white_rice"])
        let volume = try #require(samples[0].volumes["depth"])
        #expect(abs(volume - 549) < 10)
    }

    /// An ingredient of no food in the list is somewhere on the plate too.
    @Test func whatIsOfNoFoodOfTheListKeepsAFoodFromBeingAlone() async throws {
        _ = try await run([dish("dish_1", ["white_rice": 300, "unknown_food": 2])], finding: [Self.peas])
        #expect(try samples().map(\.volumes) == [[:]])
    }

    @Test func theInputIsOnePhotoStraightDownWithEveryReadingAtTheHighestConfidence() async throws {
        guard case .dish(let dish) = try await reader([dish("dish_1", ["white_rice": 1])]).next() else { throw Refusal("no dish") }
        let input = dish.input
        #expect(input.path == .oneView && input.oblique == nil && input.settings.hasDepthSensor)
        #expect(CaptureFacts(input).tiltDeviationTop < 0.001)
        #expect(try PhotoDecoder.decode(input.top.photo) == PhotoDecoder.decode(TestCapture.photo(Self.lens.size)))
        #expect(input.top.lens == Self.lens && input.top.depth?.lens == input.top.lens)
        let depth = try #require(input.top.depth)
        #expect(depth.distances[0].isNaN && depth.distances[1] == 350 && abs(depth.distances[120 * 320 + 160] - 320) < 0.1)
        #expect(depth.confidences == [0] + [UInt8](repeating: 2, count: 320 * 240 - 1))
    }

    @Test func whatIsSkippedIsCountedByItsReason() async throws {
        let reasons = ["depth out of band", "unit check", "published test split", "no food of the food list", "no weight"]
        let report = try await run(try await [dish("dish_1", ["white_rice": 1])] + (reasons + ["unit check"]).map(skipped) + [dish("dish_2", ["peas": 1])])
        #expect(Dictionary(uniqueKeysWithValues: report.skipped.map { ($0.reason, $0.count) }) == [
            "depth out of band": 1, "unit check": 2, "published test split": 1, "no food of the food list": 1, "no weight": 1, "no estimate": 0,
        ])
        #expect(try samples().map(\.capture) == ["dish_1", "dish_2"])
    }

    @Test func aDishTheEstimatorRefusesIsCounted() async throws {
        let report = try await run([dish("dish_1", ["white_rice": 1])], finding: [FoodList.background])
        #expect(report.skipped.filter { $0.count > 0 }.map(\.reason) == ["no estimate"])
        #expect(try samples().isEmpty)
    }

    /// The phone would go on by `depth`, as a build without the model does. One estimator is kept for
    /// every dish, so a model that is late is `busy` for the next.
    @Test(.timeLimit(.minutes(1)), arguments: [ModelRun.Result.failed, .timeout])
    func aDishWhoseShapeModelGivesNoAnswerIsNoEstimate(result: ModelRun.Result) async throws {
        let dishes = try await [dish("dish_1", ["white_rice": 1]), dish("dish_2", ["white_rice": 1])]
        let gate = Gate()
        defer { gate.open() }
        let held = HeldReconstruction {
            if result == .failed { throw Refusal("a model that fails") }
            await gate.pass()
        }
        func run(_ reconstruction: (any ReconstructionModel)?, _ wait: ModelWait) async throws -> Report {
            let models = GivenModels(
                segmenter: SplitSegmenter(inputSide: Self.lens.size.width, foods: [Self.rice]), reconstruction: reconstruction, depthCompletion: nil
            )
            return try await DatasetSamples(models: models, foodDatabase: TestCapture.database(), wait: wait)
                .run("nutrition5k", dishes: reader(dishes), out: out)
        }
        // The first dish's segmenter is the first run, and its reconstruction the second.
        let report = try await run(held, ModelWait(limit: limits(short: result == .failed ? nil : 2)))
        #expect(report.skipped.filter { $0.count > 0 }.map(\.reason) == ["no estimate"] && report.skipped.map(\.count).reduce(0, +) == 2)
        #expect(try samples().isEmpty)

        _ = try await run(nil, ModelWait())
        #expect(try samples().map { Set($0.volumes.keys) } == [["depth"], ["depth"]])
    }

    @Test func aReaderThatFailsLeavesNoSamples() async throws {
        let whole = try await dish("dish_1", ["white_rice": 1])
        await #expect(throws: Refusal.self) { try await run([whole, whole.dropLast(8)]) }
        await #expect(throws: Refusal.self) { try await run([skipped("another reason")]) }
        let models = GivenModels(segmenter: SplitSegmenter(foods: [Self.rice]), reconstruction: nil, depthCompletion: nil)
        let samples = try DatasetSamples(models: models, foodDatabase: TestCapture.database())
        await #expect(throws: Refusal("the dataset's reader ended with status 1")) { try await samples.run("nutrition5k", dishes: DishReader(["false"]), out: out) }
        #expect(!out.isThere)
    }

    @Test func aBuildWithNoSegmenterIsRefused() {
        #expect(throws: Refusal("the build has no segmenter to find the food with")) {
            try DatasetSamples(models: GivenModels(), foodDatabase: TestCapture.database())
        }
    }
}
