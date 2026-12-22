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
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                let i = (y * width + x) * 4
                (rgba[i], rgba[i + 1], rgba[i + 2]) = (r, g, b)
            }
        }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        precondition(CGImageDestinationFinalize(destination), "The test photo could not be encoded as \(type)")
        return data as Data
    }

    /// A photo of one colour, as the decoder gives it.
    static func uniform(width: Int, height: Int, _ colour: (UInt8, UInt8, UInt8)) -> DecodedPhoto {
        DecodedPhoto(size: PixelSize(width: width, height: height), rgb: Array((0..<width * height).map { _ in [colour.0, colour.1, colour.2] }.joined()))
    }
}
