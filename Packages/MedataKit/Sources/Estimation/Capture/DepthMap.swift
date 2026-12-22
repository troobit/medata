import Foundation

/// The sensor's depth for one frame: distance along the camera's +z in millimetres, row-major, with
/// the sensor's confidence (0, 1 or 2) for each pixel beside it, and the lens parameters of the
/// map's own size. A pixel the sensor gives no distance for is NaN, never 0.
public struct DepthMap: Sendable, Codable, Equatable {
    public var size: PixelSize
    public var lens: LensParameters
    @Packed public var millimetres: [Float]
    @Packed public var confidence: [UInt8]

    /// The confidence ARKit gives a reading it stands behind.
    public static let highestConfidence: UInt8 = 2

    public init(size: PixelSize, lens: LensParameters, millimetres: [Float], confidence: [UInt8]) {
        precondition(millimetres.count == size.count && confidence.count == size.count, "One distance and one confidence a pixel")
        self.size = size
        self.lens = lens
        self.millimetres = millimetres
        self.confidence = confidence
    }

    public static func == (lhs: DepthMap, rhs: DepthMap) -> Bool {
        lhs.size == rhs.size && lhs.lens == rhs.lens && lhs.confidence == rhs.confidence
            && lhs.millimetres.elementsEqual(rhs.millimetres) { $0 == $1 || ($0.isNaN && $1.isNaN) }
    }
}
