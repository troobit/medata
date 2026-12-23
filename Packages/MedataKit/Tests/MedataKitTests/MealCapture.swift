import CoreGraphics
import Estimation
import Foundation
import ImageIO
import Platform
import simd
import Synchronization

/// A 1-view capture of the stub plate, estimated by the stub models, as the review holds it: with a
/// correction and a remote record. The depth has a pixel with no reading and one of middle confidence.
enum MealCapture {
    static let at = Date(timeIntervalSince1970: 1_800_000_000)
    static let size = PixelSize(width: 64, height: 48)

    /// The estimation tests' food database, a copy of what the app bundles.
    static let foodDatabaseBytes: Data = {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../EstimationTests/Fixtures/FoodDatabase.json")
        // The fixture is part of the package; a failure to read it is a broken checkout.
        return try! Data(contentsOf: file.standardized)
    }()

    static let foodDatabase = try! FoodDatabase.load(foodDatabaseBytes)

    /// One draft for every test that only reads it, estimated once.
    static let shared = Task { try await draft() }

    struct NotAnEstimate: Error {}

    /// Runs the stub models on the capture and gives the draft the review would record.
    static func draft() async throws -> MealDraft {
        let lens = LensParameters(fx: 64, fy: 64, cx: 32, cy: 24, size: size)
        var millimetres = Array(try await StubReconstruction().reconstruct(photo: Data(), lens: lens).depth.millimetres)
        var confidence = [UInt8](repeating: DepthMap.highestConfidence, count: size.count)
        (millimetres[0], confidence[0], confidence[1]) = (.nan, 0, 1)
        let downward = simd_double3x3(columns: ([1, 0, 0], [0, 0, 1], [0, -1, 0]))
        let top = CapturedFrame(
            role: .topDown, takenAt: at, photo: photo(), size: size, lens: lens,
            pose: CameraPose(worldFromCamera: RigidTransform(rotation: downward, translation: [0, 350, 0])),
            depth: DepthMap(size: size, lens: lens, millimetres: millimetres, confidence: confidence), sessionGeneration: 1,
            displayOrientation: .right
        )
        let input = CaptureInput(
            attempt: UUID(), path: .oneView, top: top, oblique: nil, card: nil,
            settings: CaptureSettings(path: .oneView, hasDepthSensor: true, obliqueTiltUnlocked: false, userOrder: nil)
        )
        let estimator = try Estimator(models: StubModels(), foodDatabase: foodDatabaseBytes, order: .default, buildStamp: "test")
        guard case .estimate(let estimate) = await estimator.run(input).outcome else { throw NotAnEstimate() }
        let remote = RemoteRecord(
            provider: "anthropic", modelIdentifier: "claude-sonnet-5-5", tag: "sonnet5.5", wordingVersion: "1", sentAt: at + 1,
            duration: 3200, inputTokens: 1400, outputTokens: 120, answer: "{}", outcome: .invalid, applied: nil, way: nil, reason: nil
        )
        return MealDraft(
            input: input, estimate: estimate,
            corrections: [Correction(id: UUID(), at: at + 20, author: .user, change: .amount(row: 1, grams: 150))], remote: remote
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

    /// The estimate as `MealStore` reads it back: without its masks, which are files, or the scale kept
    /// for the remote request.
    static func stored(_ estimate: Estimate) -> Estimate {
        var estimate = estimate
        estimate.topMask = nil
        estimate.obliqueMask = nil
        estimate.scaleAtSurface = nil
        return estimate
    }
}

/// The lines written through `log`, in order, as well as to the system log.
final class LogLines: Sendable {
    private let recorded = Mutex<[String]>([])

    var log: Log {
        Log(category: "Capture") { _, line in
            self.recorded.withLock { $0.append(line) }
        }
    }

    var all: [String] {
        recorded.withLock { $0 }
    }
}
