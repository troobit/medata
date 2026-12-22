import CoreGraphics
import Foundation
import ImageIO

/// The names and file forms of a meal's artefacts (8.3; estimation design, Artefacts).
public enum MealArtefacts {
    public static let topPhoto = "top.heic"
    public static let obliquePhoto = "oblique.heic"
    public static let topDepth = "top.depth"
    public static let obliqueDepth = "oblique.depth"
    public static let topMask = "top.mask.png"
    public static let obliqueMask = "oblique.mask.png"
    public static let card = "card.json"

    public struct Failure: Error, Equatable {}

    /// A 16-byte header of width, height and two reserved `UInt32`, then row-major little-endian
    /// `Float32` millimetres, then one confidence byte per pixel.
    public static func depthFile(_ depth: DepthMap) -> Data {
        var file = Data()
        for value in [UInt32(depth.size.width), UInt32(depth.size.height), 0, 0] {
            withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) }
        }
        return file + depth.millimetres + depth.confidence
    }

    /// The card's four corner positions in top-down photo pixels.
    public static func json(of card: CardCorners) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(card.points)
    }

    /// An 8-bit greyscale PNG; each pixel is the class's food-list index.
    public static func png(of mask: FoodMask) throws -> Data {
        let data = NSMutableData()
        guard mask.size.count > 0,
              let provider = CGDataProvider(data: mask.classes as CFData),
              let image = CGImage(
                  width: mask.size.width, height: mask.size.height, bitsPerComponent: 8, bitsPerPixel: 8,
                  bytesPerRow: mask.size.width, space: CGColorSpaceCreateDeviceGray(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                  shouldInterpolate: false, intent: .defaultIntent
              ),
              let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { throw Failure() }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure() }
        return data as Data
    }

    /// The mask a stored PNG holds, for a photo of the size given. The bytes are read as stored,
    /// through no colour conversion.
    public static func mask(png: Data, photo: PixelSize) throws -> FoodMask {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.bitsPerPixel == 8, let stored = image.dataProvider?.data as Data?,
              stored.count >= image.bytesPerRow * (image.height - 1) + image.width
        else { throw Failure() }
        var classes: [UInt8] = []
        classes.reserveCapacity(image.width * image.height)
        for row in 0..<image.height {
            let start = stored.startIndex + row * image.bytesPerRow
            classes.append(contentsOf: stored[start..<(start + image.width)])
        }
        return FoodMask(size: PixelSize(width: image.width, height: image.height), photo: photo, classes: classes)
    }
}
