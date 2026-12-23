import Foundation

/// The bundled reconstruction model: the food's shape from the top-down photo alone (4.1, 4.14).
public protocol ReconstructionModel: Sendable {
    var identity: ModelIdentity { get }
    /// The reliability at or above which the model's own scale may be chosen, shipped with the
    /// model (training 16.6).
    var scaleThreshold: Double { get }
    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction
}

/// The bundled depth-completion model: the food's upper surface from the photo and depth together (4.20).
public protocol DepthCompletionModel: Sendable {
    var identity: ModelIdentity { get }
    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage
}

/// Distance along the camera's +z in millimetres at every pixel, row-major, with the lens parameters
/// of the image's own size. NaN where the model gives none.
public struct DepthImage: Sendable, Codable {
    public var size: PixelSize
    public var lens: LensParameters
    @Packed public var millimetres: [Float]

    public init(size: PixelSize, lens: LensParameters, millimetres: [Float]) {
        precondition(millimetres.count == size.count, "One distance a pixel")
        self.size = size
        self.lens = lens
        self.millimetres = millimetres
    }

    /// A model's output in metres, for a photo taken with `photoLens`: the one place it becomes
    /// millimetres. A distance not above zero, or not finite, is none.
    public init(metres: [Float], size: PixelSize, photoLens: LensParameters) {
        self.init(size: size, lens: photoLens.scaled(to: size), millimetres: metres.map { $0 > 0 && $0.isFinite ? $0 * 1000 : .nan })
    }
}

/// A reconstruction at the model's own scale, with its reliability from 0 to 1.
public struct Reconstruction: Sendable, Codable {
    public var depth: DepthImage
    public var reliability: Double

    public init(depth: DepthImage, reliability: Double) {
        self.depth = depth
        self.reliability = reliability
    }
}
