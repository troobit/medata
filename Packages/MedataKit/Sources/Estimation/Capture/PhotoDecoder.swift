import CoreGraphics
import Foundation
import ImageIO

/// A photo's pixels: three bytes a pixel, red, green and blue, row-major, in sensor orientation.
public struct DecodedPhoto: Sendable, Equatable {
    public var size: PixelSize
    public var rgb: [UInt8]

    public init(size: PixelSize, rgb: [UInt8]) {
        precondition(rgb.count == size.count * 3, "a decoded photo holds three bytes a pixel")
        self.size = size
        self.rgb = rgb
    }
}

extension DecodedPhoto {
    /// The pixels as an image, as the encoder takes them.
    public func image() throws -> CGImage {
        var rgbx = [UInt8](repeating: 255, count: size.count * 4)
        for index in 0..<size.count {
            rgbx[index * 4] = rgb[index * 3]
            rgbx[index * 4 + 1] = rgb[index * 3 + 1]
            rgbx[index * 4 + 2] = rgb[index * 3 + 2]
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(rgbx) as CFData),
              let image = CGImage(
                  width: size.width, height: size.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size.width * 4, space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                  shouldInterpolate: false, intent: .defaultIntent
              )
        else { throw PhotoEncoder.Failure() }
        return image
    }
}

/// The one decoder of a photo's `Data`. Every stage, the stored artefact, the bundle and the
/// remote request read a photo through it, so all of them see the same pixels.
public enum PhotoDecoder {
    public struct Failure: Error, Equatable {}

    public static func decode(_ data: Data) throws -> DecodedPhoto {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw Failure() }
        return try decode(image)
    }

    /// The pixels of an image already in memory, as the live view's frames are.
    public static func decode(_ image: CGImage) throws -> DecodedPhoto {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure() }
        let (width, height) = (image.width, image.height)
        var rgbx = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgbx.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            // The photo is drawn at its own size, so no pixel is interpolated.
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw Failure() }
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for index in 0..<(width * height) {
            rgb[index * 3] = rgbx[index * 4]
            rgb[index * 3 + 1] = rgbx[index * 4 + 1]
            rgb[index * 3 + 2] = rgbx[index * 4 + 2]
        }
        return DecodedPhoto(size: PixelSize(width: width, height: height), rgb: rgb)
    }
}

/// The one encoder of a photo: HEIC, made once, at capture. Only the pixels are written, so the
/// file holds no location and no device metadata.
public enum PhotoEncoder {
    public struct Failure: Error, Equatable {}

    public static let quality = 0.9

    /// `orientation` is how the pixels are turned to be shown upright. It is kept in the file, so
    /// a stored photo shows as the capture did; the pixels stay in sensor orientation.
    public static func heic(_ image: CGImage, orientation: Orientation = .up) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil) else { throw Failure() }
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        // A photo shown as it is holds no orientation, and so no metadata block at all.
        if orientation != .up { properties[kCGImagePropertyOrientation] = orientation.exif }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure() }
        return data as Data
    }
}

extension Orientation {
    /// The image-property value of the turn.
    var exif: Int {
        switch self {
        case .up: 1
        case .down: 3
        case .right: 6
        case .left: 8
        }
    }

    /// The turn a photo's file records; `up` where it records none.
    public init(ofPhoto data: Data) {
        let properties = CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        self = Self.allCases.first { $0.exif == properties?[kCGImagePropertyOrientation] as? Int } ?? .up
    }
}

extension PhotoEncoder.Failure: EstimateError {
    public var kind: String { "photo.failed" }
}
