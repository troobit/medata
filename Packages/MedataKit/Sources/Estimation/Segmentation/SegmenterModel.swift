import Foundation
import Platform

/// The segmenter as the pipeline sees it (estimation design, Segmenter).
public protocol SegmenterModel: Sendable {
    /// Source (`bundled`, `stub` or `host`) and version (15.1).
    var identity: ModelIdentity { get }
    var foodListVersion: String { get }
    /// The side of the square input, read from the model, never assumed.
    var inputSide: Int { get }
    func scores(for input: LetterboxedImage) async throws -> ClassScores
    /// The licence record the model carries, which About shows (platform 8.4).
    var licence: LicenceRecord? { get }
}

extension SegmenterModel {
    /// A stub or a host's model carries none.
    public var licence: LicenceRecord? { nil }
}

/// A photo prepared for the segmenter: scaled to fit a square with its aspect kept, placed at the
/// top-left, normalised, the rest filled with normalised black.
public struct LetterboxedImage: Sendable, Equatable {
    public var side: Int
    /// The photo's part of the square.
    public var content: PixelSize
    /// The photo's own size.
    public var photo: PixelSize
    /// Three planes of `side` × `side`, red then green then blue, row-major.
    public var values: [Float]

    public func value(channel: Int, x: Int, y: Int) -> Float {
        values[(channel * side + y) * side + x]
    }
}

/// The segmenter's output: one score per class per pixel, as 16-bit floats exactly as the model
/// gave them, cropped to the photo's part of the square. It is the segmenter's entry in the
/// recorded model outputs.
public struct ClassScores: Sendable, Codable, Equatable {
    public var classes: Int
    /// The scores' resolution: the photo's part of the model's square.
    public var size: PixelSize
    /// The photo's own size.
    public var photo: PixelSize
    /// The bits of each 16-bit float, little-endian: class by class, each row-major.
    public var values: Data

    public init(classes: Int, size: PixelSize, photo: PixelSize, scores: [Float16]) {
        precondition(scores.count == classes * size.count, "one score per class per pixel")
        self.classes = classes
        self.size = size
        self.photo = photo
        values = scores.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Nothing unless `values` holds one 16-bit float per class per pixel.
    init?(classes: Int, size: PixelSize, photo: PixelSize, values: Data) {
        guard values.count == classes * size.count * MemoryLayout<Float16>.size else { return nil }
        self.classes = classes
        self.size = size
        self.photo = photo
        self.values = values
    }

    public var scores: [Float16] {
        withScores { Array($0) }
    }

    /// The scores where they lie, class by class, each row-major. They are tens of megabytes, so
    /// a reader takes them here and copies none.
    func withScores<Result>(_ body: (UnsafeBufferPointer<Float16>) throws -> Result) rethrows -> Result {
        try values.withUnsafeBytes { try body($0.bindMemory(to: Float16.self)) }
    }

    public func score(class index: Int, x: Int, y: Int) -> Float16 {
        let offset = (index * size.count + y * size.width + x) * MemoryLayout<Float16>.size
        return values.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Float16.self) }
    }

    /// The highest-scoring class at a pixel; ties go to the lower index.
    public func highestClass(x: Int, y: Int) -> Int {
        var best = 0
        var bestScore = score(class: 0, x: x, y: y)
        for index in 1..<classes {
            let candidate = score(class: index, x: x, y: y)
            if candidate > bestScore {
                best = index
                bestScore = candidate
            }
        }
        return best
    }
}
