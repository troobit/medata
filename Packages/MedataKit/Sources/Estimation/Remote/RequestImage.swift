import CoreGraphics
import CoreText
import Foundation
import ImageIO

public enum RequestImageError: Error, Equatable {
    case unencodable
}

/// The photo a remote model sees (12.2): the top-down photo, decoded through `PhotoDecoder`, with each
/// numbered food's areas outlined and badged by the same `Outlines` paths the review draws, encoded as
/// a JPEG with no metadata segment. It stays in sensor orientation, as masks and outlines do, so an outline a
/// model gives in the photo's unit square is in the mask's frame.
public enum RequestImage {
    public static func render(_ photo: Data, mask: FoodMask?, foods: [(number: Int, classIndex: Int)]) throws -> Data {
        let decoded = try PhotoDecoder.decode(photo)
        let (width, height) = (decoded.size.width, decoded.size.height)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ), let base = context.data else { throw RequestImageError.unencodable }
        let pixels = base.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for pixel in 0..<decoded.size.count {
            pixels[pixel * 4] = decoded.rgb[pixel * 3]
            pixels[pixel * 4 + 1] = decoded.rgb[pixel * 3 + 1]
            pixels[pixel * 4 + 2] = decoded.rgb[pixel * 3 + 2]
        }
        if let mask {
            let line = max(2, Double(width) / 320)
            let areas = foods.map { food in (number: food.number, areas: Outlines.areas(of: food.classIndex, in: mask)) }
            for (_, foodAreas) in areas {
                for area in foodAreas {
                    stroke(area.path, scale: mask.scale, height: height, line: line, in: context)
                }
            }
            for (number, foodAreas) in areas {
                for area in foodAreas {
                    badge(number, at: area.badge, scale: mask.scale, height: height, radius: max(10, Double(width) / 60), in: context)
                }
            }
        }
        guard let image = context.makeImage() else { throw RequestImageError.unencodable }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
            throw RequestImageError.unencodable
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RequestImageError.unencodable }
        return withoutMetadata(data as Data)
    }

    /// The JPEG without its APP1 to APP15 and comment segments, which ImageIO fills with Exif and
    /// Photoshop blocks of its own; the JFIF header, the tables and the scan stay.
    static func withoutMetadata(_ jpeg: Data) -> Data {
        let bytes = [UInt8](jpeg)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return jpeg }
        var kept: [UInt8] = [0xFF, 0xD8]
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF {
            let marker = bytes[index + 1]
            if marker == 0xDA { break }
            let end = index + 2 + (Int(bytes[index + 2]) << 8 | Int(bytes[index + 3]))
            guard end <= bytes.count else { return jpeg }
            if !(0xE1...0xEF).contains(marker), marker != 0xFE {
                kept += bytes[index..<end]
            }
            index = end
        }
        return Data(kept + bytes[index...])
    }

    /// A point in mask pixels as a point in the context, whose origin is the bottom-left corner.
    private static func point(_ point: PixelPoint, scale: Double, height: Int) -> CGPoint {
        CGPoint(x: point.x * scale, y: Double(height) - point.y * scale)
    }

    /// A white outline over a dark one, so that it shows on light and dark food alike.
    private static func stroke(_ path: [PixelPoint], scale: Double, height: Int, line: Double, in context: CGContext) {
        guard let first = path.first else { return }
        context.beginPath()
        context.move(to: point(first, scale: scale, height: height))
        for next in path.dropFirst() {
            context.addLine(to: point(next, scale: scale, height: height))
        }
        context.closePath()
        guard let outline = context.path else { return }
        context.setLineJoin(.round)
        context.setStrokeColor(gray: 0, alpha: 0.6)
        context.setLineWidth(line * 2)
        context.strokePath()
        context.addPath(outline)
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setLineWidth(line)
        context.strokePath()
    }

    /// A dark disc with a white ring and the food's number, centred where the review puts its badge.
    private static func badge(_ number: Int, at centre: PixelPoint, scale: Double, height: Int, radius: Double, in context: CGContext) {
        let middle = point(centre, scale: scale, height: height)
        let disc = CGRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2)
        context.setFillColor(gray: 0, alpha: 0.75)
        context.fillEllipse(in: disc)
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setLineWidth(max(1, radius / 8))
        context.strokeEllipse(in: disc)
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, radius * 1.2, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, radius * 1.2, nil)
        let text = NSAttributedString(
            string: "\(number)", attributes: [kCTFontAttributeName as NSAttributedString.Key: font, kCTForegroundColorFromContextAttributeName as NSAttributedString.Key: true]
        )
        let typeset = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(typeset, .useGlyphPathBounds)
        context.setFillColor(gray: 1, alpha: 1)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: middle.x - bounds.midX, y: middle.y - bounds.midY)
        CTLineDraw(typeset, context)
    }
}
