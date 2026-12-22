import CoreGraphics
import Foundation
import ImageIO

/// One of a meal's files (8.3; estimation design, Artefacts): its name in the meal's folder and its
/// bytes, made when it is written, so a file that cannot be made fails alone (8.4).
public struct MealArtefact: Sendable {
    public let name: String
    private let make: @Sendable () throws -> Data

    init(name: String, make: @escaping @Sendable () throws -> Data) {
        self.name = name
        self.make = make
    }

    public func data() throws -> Data {
        try make()
    }
}

public enum MealArtefactError: Error {
    case unencodable
    case unreadable
}

extension MealDraft {
    /// The files `Record` writes: each photo as captured, its depth where the phone gave any, its
    /// mask, and the card's corners where a card was found.
    public var artefacts: [MealArtefact] {
        var files = Self.files(of: input.top, mask: estimate.topMask, as: "top")
        if let oblique = input.oblique {
            files += Self.files(of: oblique, mask: estimate.obliqueMask, as: "oblique")
        }
        if let card = input.card {
            files.append(MealArtefact(name: "card.json") {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                return try encoder.encode(card)
            })
        }
        return files
    }

    private static func files(of frame: CapturedFrame, mask: FoodMask?, as photo: String) -> [MealArtefact] {
        var files = [MealArtefact(name: "\(photo).heic") { frame.photo }]
        if let depth = frame.depth {
            files.append(MealArtefact(name: "\(photo).depth") { depth.file })
        }
        if let mask {
            files.append(MealArtefact(name: "\(photo).mask.png") { try mask.png() })
        }
        return files
    }
}

extension DepthMap {
    /// A 16-byte header of the width, the height and two reserved words, each a little-endian
    /// `UInt32`; then the millimetres, row-major little-endian `Float32`, NaN where there is no
    /// reading; then one confidence byte a pixel.
    var file: Data {
        var data = Data(capacity: 16 + size.count * 5)
        for word in [UInt32(size.width), UInt32(size.height), 0, 0] {
            withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
        }
        for value in millimetres {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: confidence)
        return data
    }
}

extension FoodMask {
    /// An 8-bit greyscale PNG whose every pixel is its class's food-list index.
    func png() throws -> Data {
        guard let provider = CGDataProvider(data: Data(classes) as CFData),
              let image = CGImage(
                  width: size.width, height: size.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size.width,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { throw MealArtefactError.unencodable }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw MealArtefactError.unencodable
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw MealArtefactError.unencodable }
        return data as Data
    }

    /// A mask read back from the file `png()` makes, its pixels' bytes taken as they are stored. One
    /// of its pixels covers `photoWidth ÷` its width photo pixels.
    public init(png: Data, photoWidth: Int) throws {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.bitsPerPixel == 8, image.width > 0,
              let bytes = image.dataProvider?.data as Data?
        else { throw MealArtefactError.unreadable }
        let (width, height, stride) = (image.width, image.height, image.bytesPerRow)
        guard bytes.count >= stride * (height - 1) + width else { throw MealArtefactError.unreadable }
        var classes: [UInt8] = []
        classes.reserveCapacity(width * height)
        for row in 0..<height {
            classes += bytes[bytes.startIndex + row * stride ..< bytes.startIndex + row * stride + width]
        }
        self.init(size: PixelSize(width: width, height: height), scale: Double(photoWidth) / Double(width), classes: classes)
    }
}
