import CoreGraphics
import Foundation
import ImageIO

extension CardCorners {
    /// The four corners in turn round the quadrilateral.
    public var points: [PixelPoint] {
        [topLeft, topRight, bottomRight, bottomLeft]
    }

    /// The corners moved away from their centroid by `share` of their distance from it.
    public func grown(by share: Double) -> [PixelPoint] {
        let centre = PixelPoint(x: points.map(\.x).reduce(0, +) / 4, y: points.map(\.y).reduce(0, +) / 4)
        return points.map { PixelPoint(x: centre.x + ($0.x - centre.x) * (1 + share), y: centre.y + ($0.y - centre.y) * (1 + share)) }
    }
}

/// A quadrilateral the system's rectangle detector found in a frame, in its pixels, with the
/// detector's confidence.
public struct FoundQuadrilateral: Sendable, Equatable {
    public var corners: CardCorners
    public var confidence: Float

    public init(corners: CardCorners, confidence: Float) {
        self.corners = corners
        self.confidence = confidence
    }
}

/// Which of the detector's quadrilaterals is taken for the card (estimation design, The card): the
/// one of highest confidence whose longer side is 4 % to 40 % of the frame's width. Whether it is a
/// whole ID-1 card lying flat is `CardPose`'s check, in `measure`.
public enum CardFilter {
    public static let smallest = 0.04
    public static let largest = 0.40

    /// Ties go to the earlier quadrilateral.
    public static func card(among found: [FoundQuadrilateral], frameWidth: Int) -> CardCorners? {
        var best: FoundQuadrilateral?
        for quadrilateral in found {
            let share = longestSide(quadrilateral.corners) / Double(frameWidth)
            guard share >= smallest, share <= largest else { continue }
            if quadrilateral.confidence > best?.confidence ?? -.infinity { best = quadrilateral }
        }
        return best?.corners
    }

    /// The longest of a quadrilateral's four sides, in pixels.
    static func longestSide(_ corners: CardCorners) -> Double {
        let points = corners.points
        var longest = 0.0
        for index in points.indices {
            let (a, b) = (points[index], points[(index + 1) % points.count])
            let (dx, dy) = (b.x - a.x, b.y - a.y)
            longest = max(longest, (dx * dx + dy * dy).squareRoot())
        }
        return longest
    }
}

/// Blanks a card's area in a photo before its one encoding, so that the stored photo, the bundle and
/// the remote request hold nothing printed on a card (4.16; estimation design, The card). Pure: the
/// same image and areas always give the same pixels.
public enum CardBlanking {
    /// The one flat grey a blanked area takes.
    public static let grey: UInt8 = 128
    /// A quadrilateral found in the photo itself is grown by this share about its centre.
    public static let foundGrowth = 0.05
    /// The top-down card placed on its plane and projected into the oblique photo is grown by this.
    public static let projectedGrowth = 0.15

    /// The areas to blank in a photo, in its pixels: the card the detector found in it, grown by 5 %;
    /// and, for the oblique photo, the held top-down photo's card corners placed on the card's plane
    /// and projected through both tracked camera positions, grown by 15 %.
    public static func areas(found: CardCorners?, lens: LensParameters, pose: CameraPose, top: HeldTop?) -> [[PixelPoint]] {
        var areas = found.map { [$0.grown(by: foundGrowth)] } ?? []
        if let top, let card = top.card, let placed = CardPose.place(card, lens: top.frame.lens) {
            let transform = RigidTransform.between(top.frame.pose, pose)
            let corners = placed.corners.map { corner -> PixelPoint in
                let seen = transform.apply(corner)
                return PixelPoint(x: lens.cx + lens.fx * seen.x / seen.z, y: lens.cy + lens.fy * seen.y / seen.z)
            }
            if corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) {
                let projected = CardCorners(topLeft: corners[0], topRight: corners[1], bottomRight: corners[2], bottomLeft: corners[3])
                areas.append(projected.grown(by: projectedGrowth))
            }
        }
        return areas
    }

    /// The image as 8-bit RGB in its own colour space, every pixel whose centre lies in an area set
    /// to the flat grey; the image itself where there are no areas.
    public static func blanked(_ image: CGImage, areas: [[PixelPoint]]) -> CGImage? {
        guard !areas.isEmpty else { return image }
        let (width, height) = (image.width, image.height)
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ), let base = context.data else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = base.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for area in areas {
            let xs = area.map(\.x), ys = area.map(\.y)
            let (left, right) = (max(0, Int(xs.min()!.rounded(.down))), min(width - 1, Int(xs.max()!.rounded(.up))))
            let (top, bottom) = (max(0, Int(ys.min()!.rounded(.down))), min(height - 1, Int(ys.max()!.rounded(.up))))
            guard left <= right, top <= bottom else { continue }
            for y in top...bottom {
                for x in left...right where RestingSurface.isInside(PixelPoint(x: Double(x) + 0.5, y: Double(y) + 0.5), area) {
                    let index = (y * width + x) * 4
                    (pixels[index], pixels[index + 1], pixels[index + 2]) = (grey, grey, grey)
                }
            }
        }
        return context.makeImage()
    }

    /// The photo encoded once, after blanking, with no location or device metadata: HEIC, or the
    /// type given.
    public static func encode(_ image: CGImage, areas: [[PixelPoint]], type: String = "public.heic") -> Data? {
        guard let blanked = blanked(image, areas: areas) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, blanked, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
