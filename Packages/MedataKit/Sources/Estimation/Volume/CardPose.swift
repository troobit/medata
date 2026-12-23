import Foundation

/// The card's plane from its outline alone (4.15; estimation design, Scale): the homography of
/// a planar rectangle, decomposed in closed form.
public enum CardPose {
    /// An ID-1 card's sides in mm.
    public static let longSide = 85.60
    public static let shortSide = 53.98

    /// How far the ratio of the two sides may be from an ID-1 card's.
    static let sizeTolerance = 0.06
    /// How far the card's normal may be from `World.up`, in degrees.
    static let tiltLimit = 10.0
    /// A corner nearer the photo's edge than this, in pixels, is a card cut by the frame.
    static let edgeMargin = 8.0

    /// The card's plane in the camera's frame, from its four corners in the photo's pixels, in
    /// order round its outline. Nothing where the corners are not a whole ID-1 card lying flat.
    public static func solve(_ card: CardCorners, lens: LensParameters, pose: CameraPose) -> Plane? {
        let p = card.points
        guard p.count == 4 else { return nil }
        let (width, height) = (Double(lens.size.width), Double(lens.size.height))
        guard p.allSatisfy({ $0.x >= edgeMargin && $0.y >= edgeMargin && $0.x <= width - edgeMargin && $0.y <= height - edgeMargin })
        else { return nil }

        // The homography that takes the unit square to the corners: its columns are h1, h2, h3.
        let (dx1, dy1, dx2, dy2) = (p[1].x - p[2].x, p[1].y - p[2].y, p[3].x - p[2].x, p[3].y - p[2].y)
        let (sx, sy) = (p[0].x - p[1].x + p[2].x - p[3].x, p[0].y - p[1].y + p[2].y - p[3].y)
        let determinant = dx1 * dy2 - dx2 * dy1
        guard abs(determinant) > 1e-9 else { return nil }
        let g = (sx * dy2 - dx2 * sy) / determinant
        let h = (dx1 * sy - sx * dy1) / determinant
        /// K⁻¹ applied to a column.
        func unprojected(_ x: Double, _ y: Double, _ w: Double) -> Vector3 {
            Vector3((x - lens.cx * w) / lens.fx, (y - lens.cy * w) / lens.fy, w)
        }
        let first = unprojected(p[1].x - p[0].x + g * p[1].x, p[1].y - p[0].y + g * p[1].y, g)
        let second = unprojected(p[3].x - p[0].x + h * p[3].x, p[3].y - p[0].y + h * p[3].y, h)
        let corner = unprojected(p[0].x, p[0].y, 1)

        // The two columns are the card's sides at one unknown scale, so their lengths give its shape.
        let (longer, shorter) = (max(first.length, second.length), min(first.length, second.length))
        guard shorter > 0, longer.isFinite else { return nil }
        let ratio = longer / shorter
        guard abs(ratio / (longSide / shortSide) - 1) <= sizeTolerance else { return nil }
        let scale = (longSide * shortSide / (longer * shorter)).squareRoot()

        var normal = first.cross(second).normalised
        let centre = (corner + (first + second) / 2) * scale
        // The normal is on the camera's side.
        if normal.dot(centre) > 0 { normal = -normal }
        let cosine = pose.worldFromCamera.rotate(normal).dot(World.up)
        guard cosine >= cos(tiltLimit * .pi / 180) else { return nil }
        let plane = Plane(normal: normal, offset: -normal.dot(centre))
        return plane.offset.isFinite ? plane : nil
    }
}
