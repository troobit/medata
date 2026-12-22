import Foundation

/// What the food rests on (4.2, 4.3, 4.12, 4.13; estimation design, The resting surface). It is
/// found once for a capture, in one depth image: the sensor's where depth is usable, otherwise the
/// reconstruction at its own scale. Its pixels are the capture's surface pixels, through which every
/// method fits its own plane (Decision 7).
public struct RestingSurface: Sendable, Equatable {
    public enum Source: String, Sendable {
        case depth, reconstruction
    }

    /// The chosen ring's pixels: top-down mask indices, row-major.
    public var pixels: [Int]
    /// The plane fitted through the ring in the depth image it was found in.
    public var plane: Plane
    public var kind: SurfaceKind
    public var source: Source
    /// Millimetres: the root mean square distance to the plane of the points kept in the last round.
    public var residual: Double

    public var facts: SurfaceFacts {
        SurfaceFacts(kind: kind, source: source.rawValue, residual: residual)
    }

    /// With usable depth, a fit whose residual is above this is the refusal `unevenSurface`.
    public static let maximumResidual = 20.0

    public func isUneven(depthUsable: Bool) -> Bool {
        depthUsable && residual > Self.maximumResidual
    }

    /// The ring's band, in millimetres from the food area.
    static let inner = 8.0..<25.0
    static let outer = 25.0..<60.0
    static let sectors = 8
    static let sectorsNeeded = 5
    static let pixelsPerSector = 20

    /// Finds the surface in the sensor's depth where it is usable, otherwise in the reconstruction at
    /// its own scale; nil where neither ring is sufficient or there is nothing to find it in.
    static func find(top: ViewInput, depthUsable: Bool, reconstruction: DepthImage?, card: CardCorners?) -> RestingSurface? {
        if depthUsable, let map = top.depth {
            return find(mask: top.mask, lens: top.lens, depth: .readings(map), source: .depth, card: card)
        }
        guard let reconstruction else { return nil }
        return find(mask: top.mask, lens: top.lens, depth: .image(reconstruction), source: .reconstruction, card: card)
    }

    /// Steps 1 to 4 of the design's table on one depth image. `lens` is the photo's; `card` is in the
    /// photo's pixels.
    static func find(mask: FoodMask, lens: LensParameters, depth: DepthReader, source: Source, card: CardCorners?) -> RestingSurface? {
        let rays = MaskRays(mask: mask, lens: lens)
        let area = rays.foodArea
        let distances = area.compactMap { depth.distance(rays.ray($0)) }
        guard !distances.isEmpty else { return nil }
        let millimetresPerPixel = median(distances) * mask.scale / lens.fx
        var isFood = [Bool](repeating: false, count: mask.size.count)
        for pixel in area { isFood[pixel] = true }
        let fromFood = Self.distances(size: mask.size, inside: isFood)
        let centre = rays.centroid(of: area)
        let quadrilateral = card.map { corners in
            [corners.topLeft, corners.topRight, corners.bottomRight, corners.bottomLeft].map {
                PixelPoint(x: $0.x / mask.scale, y: $0.y / mask.scale)
            }
        }

        var rings: [[Int]] = [[], []]
        var counts = [[Int]](repeating: [Int](repeating: 0, count: sectors), count: 2)
        for pixel in 0..<mask.size.count where Int(mask.classes[pixel]) == FoodList.background {
            let millimetres = fromFood[pixel] * millimetresPerPixel
            guard let ring = inner.contains(millimetres) ? 0 : outer.contains(millimetres) ? 1 : nil else { continue }
            let (x, y) = (Double(pixel % mask.size.width) + 0.5, Double(pixel / mask.size.width) + 0.5)
            if let quadrilateral, Self.isInside(PixelPoint(x: x, y: y), quadrilateral) { continue }
            guard depth.distance(rays.ray(pixel)) != nil else { continue }
            rings[ring].append(pixel)
            let angle = atan2(y - centre.y, x - centre.x)
            counts[ring][min(sectors - 1, Int((angle + .pi) / (2 * .pi / Double(sectors))))] += 1
        }
        let sufficient = counts.map { $0.count { $0 >= pixelsPerSector } >= sectorsNeeded }
        guard let ring = sufficient.firstIndex(of: true) else { return nil }
        let points = rings[ring].map { depth.point(rays.ray($0))! }
        guard let fit = PlaneFit.fit(points) else { return nil }
        return RestingSurface(
            pixels: rings[ring], plane: fit.plane, kind: ring == 0 ? .resting : .surrounding, source: source,
            residual: fit.residual
        )
    }

    /// Whether a point lies inside a convex quadrilateral given corner by corner.
    static func isInside(_ point: PixelPoint, _ corners: [PixelPoint]) -> Bool {
        let sides = corners.indices.map { index in
            let (a, b) = (corners[index], corners[(index + 1) % corners.count])
            return (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
        }
        return sides.allSatisfy { $0 >= 0 } || sides.allSatisfy { $0 <= 0 }
    }

    /// The exact Euclidean distance in pixels from every pixel to the nearest pixel `inside` holds,
    /// by the lower envelope of parabolas (Felzenszwalb and Huttenlocher), down the columns then
    /// along the rows. Infinite where `inside` holds no pixel.
    static func distances(size: PixelSize, inside: [Bool]) -> [Double] {
        let far = 1e20
        var squared = inside.map { $0 ? 0 : far }
        var line = [Double]()
        for x in 0..<size.width {
            line = (0..<size.height).map { squared[$0 * size.width + x] }
            for (y, value) in envelope(line).enumerated() { squared[y * size.width + x] = value }
        }
        for y in 0..<size.height {
            line = Array(squared[(y * size.width)..<((y + 1) * size.width)])
            for (x, value) in envelope(line).enumerated() { squared[y * size.width + x] = value }
        }
        return squared.map { $0 >= far ? .infinity : $0.squareRoot() }
    }

    /// The squared distance transform of one line of sampled values.
    private static func envelope(_ f: [Double]) -> [Double] {
        let n = f.count
        guard n > 0 else { return [] }
        var vertices = [Int](repeating: 0, count: n)
        var bounds = [Double](repeating: 0, count: n + 1)
        var k = 0
        bounds[0] = -.infinity
        bounds[1] = .infinity
        for q in 1..<max(1, n) {
            var s: Double
            repeat {
                let v = vertices[k]
                s = ((f[q] + Double(q * q)) - (f[v] + Double(v * v))) / Double(2 * q - 2 * v)
                if s <= bounds[k] { k -= 1 } else { break }
            } while k >= 0
            k += 1
            vertices[k] = q
            bounds[k] = s
            bounds[k + 1] = .infinity
        }
        var result = [Double](repeating: 0, count: n)
        k = 0
        for q in 0..<n {
            while bounds[k + 1] < Double(q) { k += 1 }
            let d = q - vertices[k]
            result[q] = Double(d * d) + f[vertices[k]]
        }
        return result
    }
}
