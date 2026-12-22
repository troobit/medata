import Foundation
import simd

/// The card's plane in the top-down camera's frame, solved from its four corners, the lens
/// parameters and the ID-1 dimensions (4.15; estimation design, Scale). Only the outline is used.
struct CardPose: Equatable {
    enum Rejection: Error, Equatable {
        /// A corner lies within 8 pixels of the photo's edge, so the card may be cut by the frame.
        case cut
        /// The plane's two side lengths differ in ratio from the card's by more than 6 %.
        case shape
        /// Its normal is more than 10° from up: it is not lying flat.
        case tilted
    }

    /// ID-1, in millimetres.
    static let long = 85.60
    static let short = 53.98
    static let ratioTolerance = 0.06
    static let flatness = 10.0
    static let edgeMargin = 8.0

    /// The card's plane, its normal toward the camera.
    var plane: Plane
    /// The corners on that plane, in the order `CardCorners` gives them.
    var corners: [SIMD3<Double>]
    /// The longer of the plane's two side lengths over the shorter.
    var sideRatio: Double

    /// `place`, then the checks: whole in the photo, the card's shape, lying flat.
    static func solve(_ card: CardCorners, lens: LensParameters, pose: CameraPose) throws(Rejection) -> CardPose {
        let (width, height) = (Double(lens.size.width), Double(lens.size.height))
        for point in card.points
        where point.x < edgeMargin || point.y < edgeMargin || point.x > width - edgeMargin || point.y > height - edgeMargin {
            throw .cut
        }
        guard let placed = place(card, lens: lens), abs(placed.sideRatio / (long / short) - 1) <= ratioTolerance else { throw .shape }
        let up = simd_dot(pose.worldFromCamera.rotation * placed.plane.normal, World.up)
        guard acos(min(1, max(-1, up))) * 180 / .pi <= flatness else { throw .tilted }
        return placed
    }

    /// The plane and corners four corners give as an ID-1 card, whatever their shape: the homography
    /// from the unit square to the corners, decomposed in closed form. With K⁻¹H = [m₁ m₂ m₃], the
    /// card's sides lie along m₁ and m₂ and its first corner along m₃, all at one unknown scale,
    /// which the card's area fixes. Nil where the corners give no plane in front of the camera.
    static func place(_ card: CardCorners, lens: LensParameters) -> CardPose? {
        let m = lens.inverseMatrix * homography(card.points)
        let (side1, side2) = (simd_length(m[0]), simd_length(m[1]))
        let across = simd_cross(m[0], m[1])
        guard side1 > 0, side2 > 0, simd_length(across) > 0 else { return nil }
        var normal = simd_normalize(across)
        var origin = m[2] / (side1 * side2 / (long * short)).squareRoot()
        if origin.z < 0 { origin = -origin }
        if simd_dot(normal, origin) > 0 { normal = -normal }
        let plane = Plane(point: origin, normal: normal)
        let corners = card.points.compactMap { plane.meeting(SIMD2(($0.x - lens.cx) / lens.fx, ($0.y - lens.cy) / lens.fy)) }
        guard corners.count == 4 else { return nil }
        return CardPose(plane: plane, corners: corners, sideRatio: max(side1, side2) / min(side1, side2))
    }

    /// H taking (0, 0), (1, 0), (1, 1) and (0, 1) to the four points in turn (Heckbert's square to
    /// quadrilateral mapping).
    static func homography(_ points: [PixelPoint]) -> simd_double3x3 {
        let (x0, y0, x1, y1) = (points[0].x, points[0].y, points[1].x, points[1].y)
        let (x2, y2, x3, y3) = (points[2].x, points[2].y, points[3].x, points[3].y)
        let (dx1, dy1, dx2, dy2) = (x1 - x2, y1 - y2, x3 - x2, y3 - y2)
        let (dx3, dy3) = (x0 - x1 + x2 - x3, y0 - y1 + y2 - y3)
        let determinant = dx1 * dy2 - dx2 * dy1
        let g = determinant == 0 ? 0 : (dx3 * dy2 - dx2 * dy3) / determinant
        let h = determinant == 0 ? 0 : (dx1 * dy3 - dx3 * dy1) / determinant
        return simd_double3x3(rows: [
            SIMD3(x1 - x0 + g * x1, x3 - x0 + h * x3, x0),
            SIMD3(y1 - y0 + g * y1, y3 - y0 + h * y3, y0),
            SIMD3(g, h, 1),
        ])
    }
}
