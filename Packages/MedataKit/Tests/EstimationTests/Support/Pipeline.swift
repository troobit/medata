import Foundation
import Synchronization
@testable import Estimation

/// The volume step as a test double: `prepare` gives `models`, or throws `error`, and `measure`
/// gives `result`.
struct FixedVolumes: VolumeMeasuring {
    var result: VolumeResult
    var models: [ModelRun] = []
    var error: ShapeModelError?

    func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput {
        if let error { throw error }
        return VolumeModelOutput(models: models, blobs: [:])
    }

    func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult {
        result
    }

    /// One food measured by each method at the volumes given, the first chosen.
    static func measuring(_ volumes: [(MethodName, Double)], order: PathOrder = .default) -> FixedVolumes {
        FixedVolumes(result: VolumeResult(
            methods: volumes.map { MethodVolumes(method: $0.0, volumes: [1: $0.1], mayBeChosen: true) }, chosen: volumes.first?.0,
            order: order, refusal: nil, surface: SurfaceFacts(kind: .resting, source: "depth", residual: 1.5), depthCoverage: 0.92,
            depthScaleFactor: 1.04, ownScale: 0.48, ownScaleReliability: 0.7, scaleAtSurface: 0.5, stereoPoints: nil, foodNotes: [:],
            heightSteps: 0
        ))
    }
}

/// A segmenter that gives the same scores for every photo, or throws.
struct FixedSegmenter: SegmenterModel {
    var scores: ClassScores
    var fails = false
    let identity = ModelIdentity(source: .bundled, version: "fixed-1")
    let foodListVersion = FoodList.version
    var inputSide = 64

    struct Failure: Error {}

    func scores(for input: LetterboxedImage) async throws -> ClassScores {
        if fails { throw Failure() }
        return scores
    }
}

/// Captures for the estimator's tests: a plain grey photo, looking straight down from 350 mm.
enum Captures {
    static let at = Date(timeIntervalSince1970: 1_800_000_000)

    static func photo(_ size: PixelSize) -> Data {
        Photos.encoded(width: size.width, height: size.height) { _, _ in (120, 120, 120) }
    }

    static func lens(_ size: PixelSize) -> LensParameters {
        LensParameters(fx: Double(size.width), fy: Double(size.width), cx: Double(size.width) / 2, cy: Double(size.height) / 2, size: size)
    }

    /// A capture on `path`, with an oblique photo in 2-view, and `depth` on the top-down frame.
    static func input(
        _ path: CapturePath = .oneView, size: PixelSize = PixelSize(width: 64, height: 48), depth: DepthMap? = nil,
        hasDepthSensor: Bool = true
    ) -> CaptureInput {
        let frame = { (role: PhotoRole, depth: DepthMap?) in
            CapturedFrame(
                role: role, takenAt: at, photo: photo(size), size: size, lens: lens(size),
                pose: role == .topDown ? Poses.down() : Poses.tilted(25), depth: depth, sessionGeneration: 1, displayOrientation: .right
            )
        }
        return CaptureInput(
            attempt: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00CF4FC964FF")!, path: path, top: frame(.topDown, depth),
            oblique: path == .twoView ? frame(.oblique, nil) : nil, card: nil,
            settings: CaptureSettings(path: path, hasDepthSensor: hasDepthSensor, obliqueTiltUnlocked: false, userOrder: nil)
        )
    }

    /// The stub reconstruction of a photo as the sensor's depth, every pixel a reading.
    static func stubDepth(_ size: PixelSize) async throws -> DepthMap {
        let image = try await StubReconstruction().reconstruct(photo: Data(), lens: lens(size)).depth
        return DepthMap(
            size: image.size, lens: image.lens, millimetres: Array(image.millimetres),
            confidence: [UInt8](repeating: DepthMap.highestConfidence, count: image.size.count)
        )
    }
}

/// The stages an estimator reported starting, in order.
final class StartedStages: Sendable {
    private let recorded = Mutex<[Stage]>([])

    var callback: Estimator.StageStarted {
        { stage in self.recorded.withLock { $0.append(stage) } }
    }

    var all: [Stage] {
        recorded.withLock { $0 }
    }
}
