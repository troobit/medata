import CoreGraphics
import Foundation
import ImageIO

/// A photo's pixels: 8-bit red, green and blue, row-major, in sensor orientation.
public struct DecodedPhoto: Sendable, Equatable {
    public var size: PixelSize
    public var rgb: [UInt8]

    public init(size: PixelSize, rgb: [UInt8]) {
        precondition(rgb.count == size.count * 3, "Three bytes a pixel")
        self.size = size
        self.rgb = rgb
    }
}

public enum PhotoDecoderError: Error, Equatable {
    case unreadable
}

/// The one way a photo's `Data` becomes pixels (estimation design, Determinism). The photo is encoded
/// once, at capture; every stage, the stored artefact, the bundle and the remote request decode
/// that one `Data` here. Orientation metadata is not applied: pixels stay in sensor orientation.
public enum PhotoDecoder {
    public static func decode(_ data: Data) throws -> DecodedPhoto {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw PhotoDecoderError.unreadable }
        let size = PixelSize(width: image.width, height: image.height)
        // Drawn in the photo's own colour space where it is RGB, so its values are not converted.
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        var rgbx = [UInt8](repeating: 0, count: size.count * 4)
        let drawn = rgbx.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: size.width, height: size.height, bitsPerComponent: 8,
                bytesPerRow: size.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
            return true
        }
        guard drawn else { throw PhotoDecoderError.unreadable }
        var rgb = [UInt8](repeating: 0, count: size.count * 3)
        for pixel in 0..<size.count {
            rgb[pixel * 3] = rgbx[pixel * 4]
            rgb[pixel * 3 + 1] = rgbx[pixel * 4 + 1]
            rgb[pixel * 3 + 2] = rgbx[pixel * 4 + 2]
        }
        return DecodedPhoto(size: size, rgb: rgb)
    }
}
