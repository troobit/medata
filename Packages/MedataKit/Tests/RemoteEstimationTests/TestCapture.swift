import CoreGraphics
import Estimation
import Foundation

/// A capture of a flat grey photo, for the tests of what is sent of one.
enum TestCapture {
    static let size = PixelSize(width: 64, height: 48)
    static let depthSize = PixelSize(width: 32, height: 24)

    /// A flat surface 35 cm away with a dome 3 cm high at its middle.
    static let depthMetres: [Float] = (0..<depthSize.count).map { index in
        let (dx, dy) = (Double(index % depthSize.width) - 15.5, Double(index / depthSize.width) - 11.5)
        let reach = (dx * dx + dy * dy) / 41
        return Float(reach < 1 ? 0.35 - 0.03 * (1 - reach).squareRoot() : 0.35)
    }

    /// The bundled food database, as the app reads it.
    static func database() throws -> FoodDatabase {
        try FoodDatabase.load(Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../Medata/Resources/FoodDatabase.json")))
    }

    static func input(path: CapturePath = .oneView, depth: Bool = true) throws -> CaptureInput {
        let photo = try PhotoEncoder.heic(DecodedPhoto(size: size, rgb: [UInt8](repeating: 90, count: size.count * 3)).image())
        let intrinsics: [[Float]] = [[50, 0, 0], [0, 50, 0], [32, 24, 1]]
        // Straight down from 35 cm.
        let transform: [[Float]] = [[1, 0, 0, 0], [0, 0, -1, 0], [0, 1, 0, 0], [0, 0.35, 0, 1]]
        func frame(_ role: PhotoRole) -> CapturedFrame {
            let map = SensorDepth(size: depthSize, metres: depthMetres, confidence: [UInt8](repeating: 2, count: depthSize.count))
            return CapturedFrame(
                role: role, takenAt: Date(timeIntervalSince1970: 1_800_000_000), photo: photo, size: size, arkitIntrinsics: intrinsics,
                arkitWorldFromCamera: transform, arkitDepth: depth ? map : nil, sessionGeneration: 1, displayOrientation: .up
            )
        }
        return CaptureInput(
            attempt: UUID(), path: path, top: frame(.topDown), oblique: path == .twoView ? frame(.oblique) : nil, card: nil,
            settings: CaptureSettings(path: path, hasDepthSensor: depth, obliqueTiltUnlocked: false)
        )
    }

    /// An estimate of the capture by the stub models, for a runner to follow.
    static func attempt() async throws -> AttemptRecord {
        try await Estimator(models: StubModels(), foodDatabase: database(), order: .default).run(input())
    }
}
