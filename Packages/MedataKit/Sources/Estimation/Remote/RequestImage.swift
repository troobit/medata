import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// The image a remote model is sent: the top-down photo shown upright, with each measured food
/// outlined and numbered as the review shows it (12.2).
enum RequestImage {
    struct Outlined {
        var number: Int
        /// In photo pixels, from `Outlines`.
        var areas: [FoodArea]
    }

    struct Rendered {
        var jpeg: Data
        /// Image pixels per photo pixel.
        var scale: Double
    }

    /// The longest side sent. Both providers scale a larger image down.
    static let longestSide = 1568.0
    static let quality = 0.85

    static func render(_ photo: Data, orientation: Orientation, outlined: [Outlined]) throws -> Rendered {
        let photo = try PhotoDecoder.decode(photo)
        let size = photo.size
        let upright = orientation.uprightSize(of: size)
        let scale = min(1, longestSide / Double(max(upright.width, upright.height)))
        let (width, height) = (Int((Double(upright.width) * scale).rounded()), Int((Double(upright.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { throw PhotoEncoder.Failure() }
        // From here on, y runs down from the top, as it does in the photo.
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: 1, y: -1)

        func place(_ point: PixelPoint) -> CGPoint {
            let point = orientation.upright(point, in: size)
            return CGPoint(x: point.x * scale, y: point.y * scale)
        }

        context.saveGState()
        let (origin, right, down) = (
            place(PixelPoint(x: 0, y: 0)), place(PixelPoint(x: Double(size.width), y: 0)), place(PixelPoint(x: 0, y: Double(size.height)))
        )
        // The unit square of the photo, laid where it is shown. An image is drawn from its bottom row up.
        context.concatenate(CGAffineTransform(
            a: right.x - origin.x, b: right.y - origin.y, c: down.x - origin.x, d: down.y - origin.y, tx: origin.x, ty: origin.y
        ))
        context.translateBy(x: 0, y: 1)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(try photo.image(), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        context.restoreGState()

        // The review's outline and badge, at the size they have on a photo as wide as the phone.
        let unit = Double(width) / 400
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setLineWidth(2 * unit)
        for food in outlined {
            for area in food.areas {
                context.addLines(between: area.path.map(place))
                context.closePath()
                context.strokePath()
            }
        }
        for food in outlined {
            for area in food.areas {
                draw(food.number, at: place(area.badge), radius: 8 * unit, in: context)
            }
        }
        guard let image = context.makeImage() else { throw PhotoEncoder.Failure() }
        return Rendered(jpeg: try jpeg(image), scale: scale)
    }

    /// A white disc with the food's number in black.
    private static func draw(_ number: Int, at centre: CGPoint, radius: Double, in context: CGContext) {
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, radius * 1.4, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number)", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.saveGState()
        context.setFillColor(gray: 0, alpha: 1)
        context.translateBy(x: centre.x, y: centre.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// Only the pixels are written.
    private static func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { throw PhotoEncoder.Failure() }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PhotoEncoder.Failure() }
        return data as Data
    }
}
