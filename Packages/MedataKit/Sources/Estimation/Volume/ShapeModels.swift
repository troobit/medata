import Foundation
import Platform

/// The model that makes the food's shape from the top-down photo alone (4.1, 4.14).
public protocol ReconstructionModel: Sendable {
    var identity: ModelIdentity { get }
    /// Shipped with the model (training 16.6): its own scale is reliable at or above this.
    var scaleThreshold: Double { get }
    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction
    /// The licence record the model carries, which About shows (platform 8.4).
    var licence: LicenceRecord? { get }
}

/// The model that makes the completed surface from the top-down photo and depth together (4.20).
public protocol DepthCompletionModel: Sendable {
    var identity: ModelIdentity { get }
    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage
    /// The licence record the model carries, which About shows (platform 8.4).
    var licence: LicenceRecord? { get }
}

/// A stub or a host's model carries none.
extension ReconstructionModel {
    public var licence: LicenceRecord? { nil }
}

extension DepthCompletionModel {
    public var licence: LicenceRecord? { nil }
}

/// Distance along +z in millimetres at every pixel, with its own lens parameters.
public struct DepthImage: Sendable, Codable, Equatable {
    public var size: PixelSize
    public var lens: LensParameters
    /// Row-major little-endian `Float32`; `NaN` where the model gives none.
    public var millimetres: Data

    public init(size: PixelSize, lens: LensParameters, millimetres: [Float]) {
        precondition(millimetres.count == size.count, "a depth image holds one distance per pixel")
        self.size = size
        self.lens = lens
        self.millimetres = Data(floats: millimetres)
    }

    public var distances: [Float] { millimetres.floats }
}

/// A depth image at the model's own scale, and how far that scale can be trusted, 0 to 1.
public struct Reconstruction: Sendable, Codable, Equatable {
    public var depth: DepthImage
    public var reliability: Double

    public init(depth: DepthImage, reliability: Double) {
        self.depth = depth
        self.reliability = reliability
    }
}
