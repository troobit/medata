import CoreGraphics
import Foundation
import ImageIO
@testable import Estimation

/// Encoded photos for tests, made from 8-bit RGB pixels.
enum Photos {
    /// `pixel(x, y)` gives each pixel's red, green and blue.
    static func encoded(
        width: Int, height: Int, type: String = "public.png", _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)
    ) -> Data {
        let data = encode(image(width: width, height: height, pixel), type: type)
        precondition(data != nil, "The test photo could not be encoded as \(type)")
        return data!
    }

    /// An sRGB image whose pixels `pixel(x, y)` gives.
    static func image(width: Int, height: Int, _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                let i = (y * width + x) * 4
                (rgba[i], rgba[i + 1], rgba[i + 2]) = (r, g, b)
            }
        }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
    }

    static func png(_ image: CGImage) -> Data? {
        encode(image, type: "public.png")
    }

    private static func encode(_ image: CGImage, type: String) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A photo of one colour, as the decoder gives it.
    static func uniform(width: Int, height: Int, _ colour: (UInt8, UInt8, UInt8)) -> DecodedPhoto {
        DecodedPhoto(size: PixelSize(width: width, height: height), rgb: Array((0..<width * height).map { _ in [colour.0, colour.1, colour.2] }.joined()))
    }
}
