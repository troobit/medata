/// One connected area of a food in a mask: its outline and where its numbered badge sits (9.2).
public struct OutlineArea: Sendable, Equatable {
    /// A closed path along the area's outer pixel edges, in mask pixels; the last point joins the
    /// first. The photo is reached by the mask's scale.
    public var path: [PixelPoint]
    /// The pixel centre inside the area farthest from its edge.
    public var badge: PixelPoint
}

/// The outlines of a food's areas, which the review, meal detail and the remote request draw
/// (estimation design, Outlines).
public enum Outlines {
    /// One `OutlineArea` per 8-connected area of the class, in the row-major order of their first
    /// pixels; none where the class has no pixel.
    public static func areas(of food: Int, in mask: FoodMask) -> [OutlineArea] {
        let target = UInt8(food)
        let classes = mask.classes
        let areas = Areas(size: mask.size) { classes[$0] == target }
        return areas.pixels.indices.map { area in
            OutlineArea(path: trace(Int32(area), in: areas), badge: badge(of: areas.pixels[area], size: mask.size))
        }
    }

    /// Follows the area's outer edge with the area on the right, from the top-left corner of its
    /// first pixel heading right. A diagonal neighbour is followed, as the area is 8-connected.
    private static func trace(_ area: Int32, in areas: Areas) -> [PixelPoint] {
        let size = areas.size
        let inside = { (x: Int, y: Int) in
            x >= 0 && y >= 0 && x < size.width && y < size.height && areas.label[y * size.width + x] == area
        }
        let first = areas.pixels[Int(area)][0]
        let start = (x: first % size.width, y: first / size.width)
        // East, south, west, north: a left turn is three steps on, a right turn one.
        let steps = [(1, 0), (0, 1), (-1, 0), (0, -1)]
        var (x, y, heading) = (start.x, start.y, 0)
        var path = [PixelPoint(x: Double(x), y: Double(y))]
        repeat {
            (x, y) = (x + steps[heading].0, y + steps[heading].1)
            // The two pixels ahead of the corner reached, on the left and on the right.
            let ahead = [
                ((x, y - 1), (x, y)), ((x, y), (x - 1, y)), ((x - 1, y), (x - 1, y - 1)), ((x - 1, y - 1), (x, y - 1)),
            ][heading]
            let turned = inside(ahead.0.0, ahead.0.1) ? (heading + 3) % 4 : inside(ahead.1.0, ahead.1.1) ? heading : (heading + 1) % 4
            if turned != heading, (x, y, turned) != (start.x, start.y, 0) {
                path.append(PixelPoint(x: Double(x), y: Double(y)))
            }
            heading = turned
        } while (x, y, heading) != (start.x, start.y, 0)
        return path
    }

    /// The pixel farthest from the area's edge by a 3-4 chamfer distance, ties to the one nearest
    /// the area's centroid, then the first in row-major order. Outside the image counts as outside.
    private static func badge(of pixels: [Int], size: PixelSize) -> PixelPoint {
        let xs = pixels.map { $0 % size.width }, ys = pixels.map { $0 / size.width }
        let (left, top) = (xs.min()! - 1, ys.min()! - 1)
        let (width, height) = (xs.max()! - left + 2, ys.max()! - top + 2)
        var distance = [Int](repeating: 0, count: width * height)
        for (x, y) in zip(xs, ys) {
            distance[(y - top) * width + (x - left)] = Int.max / 2
        }
        let at = { (x: Int, y: Int) in y * width + x }
        for y in 1..<height - 1 {
            for x in 1..<width - 1 where distance[at(x, y)] > 0 {
                distance[at(x, y)] = min(
                    distance[at(x, y)], distance[at(x - 1, y)] + 3, distance[at(x, y - 1)] + 3,
                    distance[at(x - 1, y - 1)] + 4, distance[at(x + 1, y - 1)] + 4
                )
            }
        }
        for y in stride(from: height - 2, through: 1, by: -1) {
            for x in stride(from: width - 2, through: 1, by: -1) where distance[at(x, y)] > 0 {
                distance[at(x, y)] = min(
                    distance[at(x, y)], distance[at(x + 1, y)] + 3, distance[at(x, y + 1)] + 3,
                    distance[at(x + 1, y + 1)] + 4, distance[at(x - 1, y + 1)] + 4
                )
            }
        }
        let centroid = (
            x: Double(xs.reduce(0, +)) / Double(pixels.count) + 0.5, y: Double(ys.reduce(0, +)) / Double(pixels.count) + 0.5
        )
        var best = (distance: -1, offCentre: Double.infinity, x: 0, y: 0)
        for y in ys.min()!...ys.max()! {
            for x in xs.min()!...xs.max()! {
                let value = distance[at(x - left, y - top)]
                let dx = Double(x) + 0.5 - centroid.x, dy = Double(y) + 0.5 - centroid.y
                let offCentre = dx * dx + dy * dy
                if value > best.distance || (value == best.distance && offCentre < best.offCentre) {
                    best = (value, offCentre, x, y)
                }
            }
        }
        return PixelPoint(x: Double(best.x) + 0.5, y: Double(best.y) + 0.5)
    }
}
