import Foundation

/// The segmenter: one score per class per pixel (3.1; estimation design, Segmenter).
public protocol SegmenterModel: Sendable {
    /// Source (bundled, stub or host) and version (15.1).
    var identity: ModelIdentity { get }
    var foodListVersion: String { get }
    /// The side of the square input, read from the model, never assumed.
    var inputSide: Int { get }
    func scores(for input: LetterboxedImage) async throws -> ClassScores
}

/// The segmenter's output as it gave it, cropped to the photo's part of the square: 16-bit floats,
/// one per class per pixel. It is the segmenter's entry in the recorded model outputs.
public struct ClassScores: Sendable, Codable {
    public var size: PixelSize
    public var classCount: Int
    /// Photo pixels per score pixel.
    public var scale: Double
    /// Class-major, then row-major.
    @Packed public var values: [Float16]

    public init(size: PixelSize, classCount: Int, scale: Double, values: [Float16]) {
        precondition(values.count == classCount * size.count, "One score per class per pixel")
        self.size = size
        self.classCount = classCount
        self.scale = scale
        self.values = values
    }

    public func score(_ classIndex: Int, x: Int, y: Int) -> Float16 {
        values[(classIndex * size.height + y) * size.width + x]
    }
}
