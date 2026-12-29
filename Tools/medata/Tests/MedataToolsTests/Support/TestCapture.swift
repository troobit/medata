import CoreGraphics
import CoreML
import Foundation
import ImageIO
import Platform
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// A capture as the phone makes one, small: photos, the depth of a dome on a flat surface, and what
/// the estimator gave for them. The food is a white disc on black, 20 % of the photo's width in radius.
enum TestCapture {
    static let size = TestModelFile.size
    static let depthSize = PixelSize(width: 80, height: 60)

    /// Every food of the list, with whole numbers; `carbohydrate` is for each of them, and the factor for `depth`.
    static func database(carbohydrate: Double = 30, factor: Double = 1.5) -> FoodDatabase {
        var foods = FoodList.foods.map { TestFoods.food($0.key, $0.key, $0.kind, density: 0.8, carbohydrate: carbohydrate) }
        for index in foods.indices { foods[index].calibration["depth"]?.factor = factor }
        return FoodDatabase(edition: "edition-7", foodListVersion: FoodList.version, sources: [], calibration: nil, licence: [], foods: foods)
    }

    static func photo(_ size: PixelSize = size) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let radius = Double(size.width) * 0.2
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fillEllipse(in: CGRect(
            x: Double(size.width) / 2 - radius, y: Double(size.height) / 2 - radius, width: radius * 2, height: radius * 2
        ))
        return try PhotoEncoder.heic(#require(context.makeImage()))
    }

    static func input(
        _ attempt: UUID = UUID(), path: CapturePath = .oneView, hasDepth: Bool = true, userOrder: [MethodName]? = nil
    ) async throws -> CaptureInput {
        let lens = LensParameters(fx: 116, fy: 116, cx: 80, cy: 60, size: size)
        let photo = try photo()
        let dome = try await StubReconstruction().reconstruct(photo: photo, lens: lens.scaled(to: depthSize)).depth
        let depth = DepthMap(
            size: depthSize, lens: dome.lens, millimetres: dome.distances, confidence: [UInt8](repeating: DepthMap.highestConfidence, count: depthSize.count)
        )
        /// 350 mm from the food's centre, looking at it, so many degrees from straight down.
        func frame(_ role: PhotoRole, tilt: Double) -> CapturedFrame {
            let turn = RigidTransform.rotation(about: Vector3(1, 0, 0), degrees: 90 + tilt)
            let pose = CameraPose(worldFromCamera: .rotation(about: Vector3(1, 0, 0), degrees: 90 + tilt, translation: turn.zAxis * -350))
            return CapturedFrame(
                role: role, takenAt: TestAttempt.takenAt, photo: photo, size: size, lens: lens, pose: pose,
                depth: role == .topDown && hasDepth ? depth : nil, sessionGeneration: 1, displayOrientation: .right
            )
        }
        return CaptureInput(
            attempt: attempt, path: path, top: frame(.topDown, tilt: 0), oblique: path == .twoView ? frame(.oblique, tilt: 30) : nil, card: nil,
            settings: CaptureSettings(path: path, hasDepthSensor: hasDepth, obliqueTiltUnlocked: false, estimateOrder: userOrder)
        )
    }

    /// What the phone records of the capture, with these models in its build.
    static func record(_ input: CaptureInput, models: TestModels = TestModels(), order: EstimateOrder = .default) async -> AttemptRecord {
        await Estimator(models: models, foodDatabase: database(), order: order).run(input)
    }
}

/// Models that give what a test asks for, under the version and source it asks for.
struct TestModels: ModelProvider {
    var segmenterModel: (any SegmenterModel)? = TestSegmenter()
    var reconstructionModel: (any ReconstructionModel)? = TestReconstruction()
    var depthCompletionModel: (any DepthCompletionModel)? = TestCompletion()

    func segmenter() throws -> any SegmenterModel { try #require(segmenterModel) }
    func reconstruction() -> (any ReconstructionModel)? { reconstructionModel }
    func depthCompletion() -> (any DepthCompletionModel)? { depthCompletionModel }

    var given: GivenModels {
        GivenModels(segmenter: segmenterModel, reconstruction: reconstructionModel, depthCompletion: depthCompletionModel)
    }
}

struct TestSegmenter: SegmenterModel {
    var identity = ModelIdentity(source: .bundled, version: "seg-1")
    let foodListVersion = FoodList.version
    var inputSide = TestCapture.size.width
    /// The class of the disc.
    var food = 0
    /// Added to the first score.
    var shift: Float16 = 0
    var fails = false

    func scores(for input: LetterboxedImage) async throws -> ClassScores {
        if fails { throw Refusal("a model that was not to run") }
        let size = input.content
        let disc = StubDisc(in: size)
        var scores = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for y in 0..<size.height {
            for x in 0..<size.width { scores[(disc.reach(x: x, y: y) <= 1 ? food : FoodList.background) * size.count + y * size.width + x] = 10 }
        }
        scores[0] += shift
        return ClassScores(classes: FoodList.classCount, size: size, photo: input.photo, scores: scores)
    }
}

struct TestReconstruction: ReconstructionModel {
    var identity = ModelIdentity(source: .bundled, version: "rec-1")
    var scaleThreshold = 0.5
    /// Of its distances, to the true ones.
    var scale: Float = 0.8
    /// Added to the first distance.
    var shift: Float = 0
    var reliability = 0.4

    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        var made = try await StubReconstruction().reconstruct(photo: photo, lens: lens)
        var distances = made.depth.distances.map { $0 * scale }
        distances[0] += shift
        made.depth = DepthImage(size: made.depth.size, lens: lens, millimetres: distances)
        made.reliability = reliability
        return made
    }
}

struct TestCompletion: DepthCompletionModel {
    var identity = ModelIdentity(source: .bundled, version: "pda-1")
    /// Added to the first distance.
    var shift: Float = 0

    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        let made = try await StubDepthCompletion().complete(photo: photo, lens: lens, depth: depth)
        var distances = made.distances
        distances[0] += shift
        return DepthImage(size: made.size, lens: lens, millimetres: distances)
    }
}

/// Shape models that do what a test asks before they answer: throw, or wait.
struct HeldReconstruction: ReconstructionModel {
    var identity = ModelIdentity(source: .bundled, version: "2")
    let scaleThreshold = 0.5
    var hold: @Sendable () async throws -> Void

    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        try await hold()
        return try await TestReconstruction().reconstruct(photo: photo, lens: lens)
    }
}

struct HeldCompletion: DepthCompletionModel {
    var identity = ModelIdentity(source: .bundled, version: "2")
    var hold: @Sendable () async throws -> Void

    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        try await hold()
        return try await TestCompletion().complete(photo: photo, lens: lens, depth: depth)
    }
}

/// The limits of an estimate's model runs, in the order they start: short for one of them alone, or for none.
func limits(short place: Int?) -> @Sendable () -> Duration {
    let asked = Recorder<Void>()
    return {
        asked.add(())
        return asked.all.count == place ? .milliseconds(20) : .seconds(600)
    }
}

extension TestCorpus {
    /// Adds a capture with the bundle of what the phone recorded of it; with none, `write` may put another file in its place.
    func add(_ record: AttemptRecord, write: ((URL) throws -> Void)? = nil) throws {
        let id = record.input.attempt
        let bundle = corpus[Corpus.bundle(id)]
        if let write { try write(bundle) } else { try CaptureBundle.write(record, to: bundle) }
        var row = CaptureRow(attempt: id, pull: UUID(), databaseId: nil)
        (row.time, row.hasBundle) = (record.input.top.takenAt, true)
        try corpus.index.write { try row.insert($0) }
    }
}
