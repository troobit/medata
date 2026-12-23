import CoreGraphics
import Foundation

/// The card's area filled with one flat grey before a photo is encoded, so the stored photo, the
/// bundle and the remote request hold nothing printed on a card (4.16; estimation design, The card).
public enum CardBlanking {
    public static let grey: UInt8 = 128
    /// How much larger than the quadrilateral found the filled area is.
    public static let margin = 0.05
    /// The same for the top-down card placed in the oblique photo by the tracked camera positions.
    public static let projectedMargin = 0.15

    /// What is filled in the top-down photo: the card found in it.
    public static func areas(topDown card: CardCorners?) -> [CardCorners] {
        card.map { [$0.grown(by: margin)] } ?? []
    }

    /// What is filled in the oblique photo: the top-down card's corners, placed on the card's
    /// plane by `CardPose` and projected through both poses, and any quadrilateral found in the
    /// oblique frame itself.
    public static func areas(oblique: CapturedFrame, top: CapturedFrame, card: CardCorners?, found: CardCorners?) -> [CardCorners] {
        var areas: [CardCorners] = []
        if let card, let plane = CardPose.solve(card, lens: top.lens, pose: top.pose) {
            let between = RigidTransform.between(top.pose, oblique.pose)
            let projected: [PixelPoint] = card.points.compactMap { corner in
                guard let depth = plane.depth(along: top.lens.ray(x: corner.x, y: corner.y)) else { return nil }
                let point = between.apply(top.lens.ray(x: corner.x, y: corner.y) * depth)
                guard point.z > 0 else { return nil }
                return PixelPoint(x: oblique.lens.fx * point.x / point.z + oblique.lens.cx, y: oblique.lens.fy * point.y / point.z + oblique.lens.cy)
            }
            if projected.count == card.points.count { areas.append(CardCorners(points: projected).grown(by: projectedMargin)) }
        }
        if let found { areas.append(found.grown(by: margin)) }
        return areas
    }

    /// The photo with every pixel whose centre is inside an area set to the flat grey.
    public static func blank(_ photo: DecodedPhoto, _ areas: [CardCorners]) -> DecodedPhoto {
        var photo = photo
        let (width, height) = (photo.size.width, photo.size.height)
        for area in areas where !area.points.isEmpty {
            let (xs, ys) = (area.points.map(\.x), area.points.map(\.y))
            let columns = max(0, Int((xs.min() ?? 0).rounded(.down)))..<min(width, Int((xs.max() ?? 0).rounded(.up)) + 1)
            let rows = max(0, Int((ys.min() ?? 0).rounded(.down)))..<min(height, Int((ys.max() ?? 0).rounded(.up)) + 1)
            guard !columns.isEmpty, !rows.isEmpty else { continue }
            for y in rows {
                for x in columns where area.contains(PixelPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) {
                    let pixel = (y * width + x) * 3
                    photo.rgb[pixel] = grey
                    photo.rgb[pixel + 1] = grey
                    photo.rgb[pixel + 2] = grey
                }
            }
        }
        return photo
    }

    /// The frame's image with the areas filled; the image itself, untouched, where there are none.
    public static func blank(_ image: CGImage, _ areas: [CardCorners]) throws -> CGImage {
        guard !areas.isEmpty else { return image }
        return try blank(try PhotoDecoder.decode(image), areas).image()
    }
}

/// A quadrilateral the rectangle detector found, in the frame's pixels, with the detector's confidence.
public struct CardCandidate: Sendable, Equatable {
    public var corners: CardCorners
    public var confidence: Double

    public init(corners: CardCorners, confidence: Double) {
        self.corners = corners
        self.confidence = confidence
    }
}

/// Which of the detector's quadrilaterals is taken for the card (estimation design, The card).
public enum CardFilter {
    /// The longer side of a card, as a share of the frame's width.
    public static let longerSide = 0.04...0.40

    /// The quadrilateral of highest confidence whose longer side is 4 % to 40 % of the frame's
    /// width; the first among equals.
    public static func best(_ candidates: [CardCandidate], frameWidth: Double) -> CardCorners? {
        var best: CardCandidate?
        for candidate in candidates {
            let points = candidate.corners.points
            guard points.count == 4 else { continue }
            let sides = points.indices.map { index -> Double in
                let (a, b) = (points[index], points[(index + 1) % points.count])
                return ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
            }
            guard let longest = sides.max(), longerSide.contains(longest / frameWidth) else { continue }
            if best.map({ candidate.confidence > $0.confidence }) ?? true { best = candidate }
        }
        return best?.corners
    }
}
