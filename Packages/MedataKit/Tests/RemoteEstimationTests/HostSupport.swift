import CoreGraphics
import Estimation
import Foundation
import ImageIO
import simd
@testable import RemoteEstimation

/// The build's models in these tests: the stubs' outputs, recorded as `bundled`.
struct BundledModels: ModelProvider {
    static let identity = ModelIdentity(source: .bundled, version: "bundled-1")

    let segmenter: any SegmenterModel = Segmenter()
    let depthCompletion: any DepthCompletionModel = Completion()
    let reconstruction: (any ReconstructionModel)?

    init(withReconstruction: Bool = true) {
        reconstruction = withReconstruction ? Shape() : nil
    }

    struct Segmenter: SegmenterModel {
        let identity = BundledModels.identity
        let foodListVersion = FoodList.version
        let inputSide = 64

        func scores(for input: LetterboxedImage) async throws -> ClassScores {
            try await StubSegmenter().scores(for: input)
        }
    }

    struct Shape: ReconstructionModel {
        let identity = BundledModels.identity
        let scaleThreshold = 0.0

        func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
            try await StubReconstruction().reconstruct(photo: photo, lens: lens)
        }
    }

    struct Completion: DepthCompletionModel {
        let identity = BundledModels.identity

        func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
            try await StubDepthCompletion().complete(photo: photo, lens: lens, depth: depth)
        }
    }
}

/// Other models giving exactly what `models` give, recorded as `bundled`: the same outputs from
/// another source.
struct Relabelled: ModelProvider {
    let segmenter: any SegmenterModel
    let depthCompletion: any DepthCompletionModel
    let reconstruction: (any ReconstructionModel)?

    init(_ models: any ModelProvider) {
        segmenter = Segmenter(inner: models.segmenter)
        depthCompletion = Completion(inner: models.depthCompletion)
        reconstruction = models.reconstruction.map { Shape(inner: $0) }
    }

    struct Segmenter: SegmenterModel {
        let inner: any SegmenterModel
        let identity = BundledModels.identity
        var foodListVersion: String { inner.foodListVersion }
        var inputSide: Int { inner.inputSide }

        func scores(for input: LetterboxedImage) async throws -> ClassScores {
            try await inner.scores(for: input)
        }
    }

    struct Shape: ReconstructionModel {
        let inner: any ReconstructionModel
        let identity = BundledModels.identity
        var scaleThreshold: Double { inner.scaleThreshold }

        func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
            try await inner.reconstruct(photo: photo, lens: lens)
        }
    }

    struct Completion: DepthCompletionModel {
        let inner: any DepthCompletionModel
        let identity = BundledModels.identity

        func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
            try await inner.complete(photo: photo, lens: lens, depth: depth)
        }
    }
}

/// A capture of the stub plate from 350 mm straight above, as `MedataKitTests` makes it.
enum HostCapture {
    static let size = PixelSize(width: 64, height: 48)
    static let lens = LensParameters(fx: 64, fy: 64, cx: 32, cy: 24, size: size)

    /// The estimation tests' food database, a copy of what the app bundles.
    static let foodDatabase: Data = {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../EstimationTests/Fixtures/FoodDatabase.json")
        // The fixture is part of the package; a failure to read it is a broken checkout.
        return try! Data(contentsOf: file.standardized)
    }()

    /// A 1-view or 2-view capture; the top-down frame has the stub's depth where `depth` is set, with
    /// one pixel the sensor gave no reading for.
    static func input(_ path: CapturePath = .oneView, depth: Bool = true) async throws -> CaptureInput {
        var depthMap: DepthMap?
        if depth {
            var millimetres = Array(try await StubReconstruction().reconstruct(photo: Data(), lens: lens).depth.millimetres)
            var confidence = [UInt8](repeating: DepthMap.highestConfidence, count: size.count)
            (millimetres[0], confidence[0]) = (.nan, 0)
            depthMap = DepthMap(size: size, lens: lens, millimetres: millimetres, confidence: confidence)
        }
        let downward = simd_double3x3(columns: ([1, 0, 0], [0, 0, 1], [0, -1, 0]))
        let frame = { (role: PhotoRole, depth: DepthMap?) in
            CapturedFrame(
                role: role, takenAt: Date(timeIntervalSince1970: 1_800_000_000), photo: photo(), size: size, lens: lens,
                pose: CameraPose(worldFromCamera: RigidTransform(rotation: downward, translation: [0, 350, 0])), depth: depth,
                sessionGeneration: 1, displayOrientation: .right
            )
        }
        return CaptureInput(
            attempt: UUID(), path: path, top: frame(.topDown, depthMap), oblique: path == .twoView ? frame(.oblique, nil) : nil,
            card: nil, settings: CaptureSettings(path: path, hasDepthSensor: true, obliqueTiltUnlocked: false, userOrder: nil)
        )
    }

    /// A plain grey PNG, which the photo decoder reads as it does a HEIC.
    static func photo() -> Data {
        let grey = [UInt8](repeating: 120, count: size.count)
        let image = CGImage(
            width: size.width, height: size.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size.width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: CGDataProvider(data: Data(grey) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        precondition(CGImageDestinationFinalize(destination), "The test photo could not be encoded")
        return data as Data
    }
}

/// The model host's answers.
enum Served {
    static let boundary = "served-answer"
    static let headers = ["Content-Type": "multipart/form-data; boundary=\(boundary)"]

    /// A `models` part naming `models`, then each tensor file in a part of its own.
    static func answer(_ models: [[String: Any]], _ files: [String: Data]) -> Data {
        var parts = [Multipart.Part(name: "models", type: "application/json", body: (try? JSONSerialization.data(withJSONObject: models)) ?? Data())]
        for (name, file) in files.sorted(by: { $0.key < $1.key }) {
            parts.append(Multipart.Part(name: name, type: "application/octet-stream", body: file))
        }
        return Multipart(boundary: boundary, parts: parts).encoded
    }

    static var reconstruction: [String: Any] { [
        "role": "reconstruction", "name": "shape-net", "version": "3", "reliability": 0.7, "scaleThreshold": 0.4,
    ] }
    static var completion: [String: Any] { ["role": "completion", "name": "fill-net", "version": "a1b2c3d4e5f6"] }
    static var segmenter: [String: Any] { ["role": "segmentation", "name": "seg-net", "version": "7"] }

    /// The stub's outputs for the capture, as the host gives them: depth in metres, scores at 16 bits.
    static func outputs() async throws -> [String: Data] {
        let depth = try await StubReconstruction().reconstruct(photo: Data(), lens: HostCapture.lens).depth
        let letterboxed = LetterboxedImage(side: 64, content: HostCapture.size, scale: 1, values: [])
        let scores = try await StubSegmenter().scores(for: letterboxed)
        return ["reconstruction": metres(depth), "completion": metres(depth), "segmentation": file(scores)]
    }

    static func metres(_ depth: DepthImage) -> Data {
        let metres = depth.millimetres.map { $0 / 1000 }
        return TensorFile.write([Tensor.float32("depth", shape: [depth.size.height, depth.size.width], metres)])
    }

    static func file(_ scores: ClassScores) -> Data {
        var bytes = Data()
        for value in scores.values {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
        }
        let shape = [scores.classCount, scores.size.height, scores.size.width]
        return TensorFile.write([Tensor(name: "scores", shape: shape, scalar: .float16, bytes: bytes)])
    }
}
