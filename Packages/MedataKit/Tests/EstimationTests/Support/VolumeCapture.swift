import Foundation
import Platform
import Synchronization
@testable import Estimation

/// A rendered 1-view capture with the shape models' outputs, for `StandardVolume`'s tests.
struct VolumeCapture {
    /// The shape models' output size.
    static let modelLens = SceneCamera.standardLens.scaled(to: PixelSize(width: 320, height: 240))

    var request: VolumeRequest
    var reconstruction: Reconstruction
    var completion: DepthImage

    /// `scene` gives the mask; `surfaces`, where given, every depth image instead, and
    /// `reconstructionScene` the reconstruction's. The reconstruction is the scene at `ownScale` of
    /// its true size; the completion is the true depth moved by `completionOffset`.
    init(
        _ scene: Scene, surfaces: Scene? = nil, reconstructionScene: Scene? = nil, camera: SceneCamera = .down(),
        sensor: DepthOptions = DepthOptions(), hasDepthSensor: Bool = true, ownScale: Double = 0.8, reliability: Double = 1,
        completionOffset: Double = 0, userOrder: [MethodName]? = nil
    ) {
        let masked = SceneRenderer(scene: scene, camera: camera)
        let seen = SceneRenderer(scene: surfaces ?? scene, camera: camera)
        let reconstructed = SceneRenderer(scene: reconstructionScene ?? surfaces ?? scene, camera: camera)
        let top = ViewInput(
            photo: Data(), size: camera.lens.size, lens: camera.lens, pose: camera.pose,
            depth: seen.depthMap(size: SceneRenderer.depthSize, sensor), mask: masked.mask(size: SceneRenderer.maskSize)
        )
        request = VolumeRequest(
            path: .oneView, top: top, oblique: nil, foods: masked.foods, card: nil, hasDepthSensor: hasDepthSensor, userOrder: userOrder
        )
        reconstruction = Reconstruction(depth: reconstructed.depthImage(DepthOptions(scale: ownScale), lens: Self.modelLens), reliability: reliability)
        completion = seen.depthImage(DepthOptions(offset: completionOffset), lens: Self.modelLens)
    }

    func volume(
        withReconstruction: Bool = true, threshold: Double = 0.5, order: EstimateOrder = .default, rows: [MethodRow] = MethodRow.table,
        reconstructionAct: FakeAct = .returns, completionAct: FakeAct = .returns, calls: ModelCalls? = nil,
        log: Log = Log(category: "Test"), clock: any Clock<Duration> = ContinuousClock()
    ) -> StandardVolume {
        let reconstruction = FakeReconstruction(scaleThreshold: threshold, output: reconstruction, act: reconstructionAct, calls: calls)
        return StandardVolume(
            reconstruction: withReconstruction ? reconstruction : nil,
            depthCompletion: FakeCompletion(output: completion, act: completionAct, calls: calls),
            order: order, rows: rows, log: log, clock: clock
        )
    }

    /// `prepare` then `measure`.
    func result(withReconstruction: Bool = true, threshold: Double = 0.5, order: EstimateOrder = .default, rows: [MethodRow] = MethodRow.table) async throws -> VolumeResult {
        let volume = volume(withReconstruction: withReconstruction, threshold: threshold, order: order, rows: rows)
        return volume.measure(request, try await volume.prepare(request))
    }
}

extension VolumeResult {
    /// A method's volume for a food, in cm³.
    func volume(_ method: MethodName, _ number: Int = 1) -> Double? {
        methods.first { $0.method == method }?.volumes[number]
    }
}

/// What a fake shape model does when it is run.
enum FakeAct: Sendable {
    case returns, fails, hangs
    /// Goes on after it is cancelled, as a Core ML prediction may.
    case carriesOn

    func perform() async throws {
        switch self {
        case .returns: return
        case .fails: throw FakeModelError()
        case .hangs: try await Task.sleep(for: .seconds(3600))
        case .carriesOn: await Uncancellable.wait(.seconds(120))
        }
    }
}

struct FakeModelError: Error {}

/// A wait that a cancellation does not end.
enum Uncancellable {
    static func wait(_ duration: Duration) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().asyncAfter(deadline: .now() + duration / .seconds(1)) { continuation.resume() }
        }
    }
}

/// The fake shape models' calls, in order.
final class ModelCalls: Sendable {
    private let calls = Mutex<[String]>([])

    func record(_ call: String) {
        calls.withLock { $0.append(call) }
    }

    var all: [String] {
        calls.withLock { $0 }
    }
}

struct FakeReconstruction: ReconstructionModel {
    let identity = ModelIdentity(source: .bundled, version: "reconstruction-test")
    var scaleThreshold: Double
    var output: Reconstruction
    var act: FakeAct
    var calls: ModelCalls?

    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        calls?.record("reconstruction.start")
        defer { calls?.record("reconstruction.end") }
        try await act.perform()
        return output
    }
}

struct FakeCompletion: DepthCompletionModel {
    let identity = ModelIdentity(source: .bundled, version: "completion-test")
    var output: DepthImage
    var act: FakeAct
    var calls: ModelCalls?

    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        calls?.record("completion.start")
        defer { calls?.record("completion.end") }
        try await act.perform()
        return output
    }
}

/// A clock whose every sleep ends at once, so a limit passes as soon as it is set.
struct ImmediateClock: Clock {
    var now: ContinuousClock.Instant { ContinuousClock.now }
    var minimumResolution: Duration { .zero }

    func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
        try Task.checkCancellation()
    }
}

/// A rendered 2-view capture for `StandardVolume`'s tests: `VolumeCapture`'s top-down photo, the
/// oblique photo's mask from 25°, the top-down card's corners where the scene has a card, and the
/// points placed. `measure` reads no photo pixels, so the points are given rather than found.
struct TwoViewCapture {
    var capture: VolumeCapture
    var stereo: [PlacedPoint]?

    init(
        _ scene: Scene, obliqueMask: FoodMask? = nil, hasDepthSensor: Bool = false, ownScale: Double = 0.8, reliability: Double = 1,
        stereo: [PlacedPoint]? = nil
    ) {
        capture = VolumeCapture(scene, hasDepthSensor: hasDepthSensor, ownScale: ownScale, reliability: reliability)
        var oblique = SceneRenderer(scene: scene, camera: .oblique()).view(depth: nil)
        if let obliqueMask { oblique.mask = obliqueMask }
        capture.request.path = .twoView
        capture.request.oblique = oblique
        capture.request.card = SceneRenderer(scene: scene, camera: .down()).cardCorners
        self.stereo = stereo
    }

    /// The shape models' outputs as `prepare` records them, with the points placed, then `measure`.
    func result(withReconstruction: Bool = true, threshold: Double = 0.5) async throws -> VolumeResult {
        let volume = capture.volume(withReconstruction: withReconstruction, threshold: threshold)
        var models = capture.request
        models.path = .oneView
        var output = try await volume.prepare(models)
        if let stereo { output.blobs["stereo"] = try Blob.encode(StereoBlob(points: stereo)) }
        return volume.measure(capture.request, output)
    }

    /// `count` points of the scene at their true depths, seen from straight down at 350 mm: every
    /// other one on the food at the photo's centre, the rest on the table around it.
    static func points(_ count: Int, of scene: Scene) -> [PlacedPoint] {
        let renderer = SceneRenderer(scene: scene, camera: .down())
        return (0..<count).map { k in
            let angle = 2 * Double.pi * Double(k) / Double(count)
            let radius = k.isMultiple(of: 2) ? 40.0 : 140
            let pixel = PixelPoint(x: 480 + radius * cos(angle), y: 360 + radius * sin(angle))
            return PlacedPoint(pixel: pixel, depth: renderer.trace(ray: renderer.ray(photo: pixel))!.distance)
        }
    }
}

extension FoodMask {
    /// The same mask with each pixel `change` names given the class it returns.
    func with(_ change: (_ x: Int, _ y: Int, _ classIndex: Int) -> Int) -> FoodMask {
        var mask = self
        for y in 0..<size.height {
            for x in 0..<size.width {
                mask.classes[y * size.width + x] = UInt8(change(x, y, Int(classes[y * size.width + x])))
            }
        }
        return mask
    }
}
