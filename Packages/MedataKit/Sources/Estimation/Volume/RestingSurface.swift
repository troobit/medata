import Foundation

/// The surface the food rests on (4.2, 4.3, 4.12, 4.13): which top-down pixels are that surface,
/// the plane through them, what kind it is and how well it fits. Found once for a capture, in
/// the sensor's depth where depth is usable and otherwise in the reconstruction at its own scale.
public struct RestingSurface: Sendable, Equatable {
    /// The depth image a surface is found in.
    public enum Source: Sendable {
        /// The sensor's depth; only its readings are used.
        case depth(DepthMap)
        case reconstruction(DepthImage)

        var name: String {
            switch self {
            case .depth: "depth"
            case .reconstruction: "reconstruction"
            }
        }
    }

    /// The surface pixels: indices into the top-down mask, row-major.
    public var pixels: [Int]
    /// The plane the source shows at the surface pixels; in depth, where they rise, at the level of the low ones.
    public var plane: Plane
    public var facts: SurfaceFacts
    /// The top-down mask's size and the photo's lens at that size.
    let lens: LensParameters

    /// A residual above this, with usable depth, refuses the capture.
    public static let unevenAbove = 20.0

    static let innerRing = 8.0...25.0
    static let outerReach = 60.0
    static let sectors = 8
    static let sectorsNeeded = 5
    static let pixelsNeeded = 20
    /// A ring rises where the heights of the middle 60 % of its points span more than this, in mm (Q72).
    static let riseAbove = 4.0
    /// The share of a rising ring's points that lie below the plane: its low part is the level the food rests at.
    static let level = 0.20

    /// `unevenSurface` where the surface was found in depth and its residual is above 20 mm.
    public var refusal: RefusalReason? {
        Self.refusal(residual: facts.residual ?? 0, source: facts.source)
    }

    static func refusal(residual: Double, source: String) -> RefusalReason? {
        source == "depth" && residual > unevenAbove ? .unevenSurface : nil
    }

    /// Nothing is the refusal `noSurface`: neither ring is sufficient.
    public static func find(mask: FoodMask, lens: LensParameters, in source: Source, card: CardCorners? = nil) -> RestingSurface? {
        let rings = rings(mask: mask, lens: lens, in: source, card: card)
        let lens = lens.scaled(to: mask.size)
        let sampler = sampler(source, at: mask.size)
        for (ring, kind) in [(rings.inner, SurfaceKind.resting), (rings.outer, .surrounding)] where rings.isSufficient(ring) {
            let points = points(ring, lens: lens, sampler, scale: 1)
            guard let fitted = PlaneFit.fit(points) else { continue }
            let facts = SurfaceFacts(kind: kind, source: source.name, residual: fitted.residual)
            let plane = if case .depth = source { lowered(fitted.plane, points) } else { fitted.plane }
            return RestingSurface(pixels: ring, plane: plane, facts: facts, lens: lens)
        }
        return nil
    }

    /// The plane a depth image of the top-down view shows at the surface pixels, with every
    /// distance multiplied by `scale` (Decision 7). Nothing where the image has too few of them.
    public func plane(through image: DepthImage, scale: Double = 1) -> Plane? {
        PlaneFit.fit(Self.points(pixels, lens: lens, DepthSampler(image, at: lens.size), scale: scale))?.plane
    }

    private static func points(_ pixels: [Int], lens: LensParameters, _ sampler: DepthSampler, scale: Double) -> [Vector3] {
        let width = lens.size.width
        return pixels.compactMap { pixel in
            let (x, y) = (pixel % width, pixel / width)
            guard let depth = sampler.value(x: x, y: y) else { return nil }
            return lens.ray(x: Double(x) + 0.5, y: Double(y) + 0.5) * (depth * scale)
        }
    }

    /// Step 5: a dish rises round the food, so where the ring rises its plane is moved along its normal to the ring's low part.
    private static func lowered(_ plane: Plane, _ points: [Vector3]) -> Plane {
        let heights = points.map(plane.height)
        guard let low = heights.percentile(0.2), let high = heights.percentile(0.8), high - low > riseAbove,
              let height = heights.percentile(level)
        else { return plane }
        var plane = plane
        plane.offset -= height
        return plane
    }

    private static func sampler(_ source: Source, at size: PixelSize) -> DepthSampler {
        switch source {
        case .depth(let map): DepthSampler(readings: map, at: size)
        case .reconstruction(let image): DepthSampler(image, at: size)
        }
    }

    /// The two rings round the food area, as mask pixel indices, and where the food area's centre is.
    struct Rings {
        var inner: [Int] = []
        var outer: [Int] = []
        var width = 0
        var centreX = 0.0
        var centreY = 0.0

        /// At least five of eight equal sectors about the food area's centroid hold 20 or more of the ring's pixels.
        func isSufficient(_ ring: [Int]) -> Bool {
            var counts = [Int](repeating: 0, count: RestingSurface.sectors)
            for pixel in ring {
                let angle = atan2(Double(pixel / width) + 0.5 - centreY, Double(pixel % width) + 0.5 - centreX)
                let sector = Int(((angle + .pi) / (2 * .pi) * Double(RestingSurface.sectors)).rounded(.down))
                counts[min(RestingSurface.sectors - 1, max(0, sector))] += 1
            }
            return counts.filter { $0 >= RestingSurface.pixelsNeeded }.count >= RestingSurface.sectorsNeeded
        }
    }

    /// Step 1: background pixels outside the card that the source gives a distance for, 8 to 25 mm
    /// and 25 to 60 mm from the food area, in millimetres at the food's median depth.
    static func rings(mask: FoodMask, lens: LensParameters, in source: Source, card: CardCorners?) -> Rings {
        let (width, height) = (mask.size.width, mask.size.height)
        let classes = mask.indices
        let isFood = classes.map { FoodList.isFoodArea(Int($0)) }
        let sampler = sampler(source, at: mask.size)

        var depths: [Double] = []
        var (sumX, sumY, count) = (0.0, 0.0, 0.0)
        for y in 0..<height {
            for x in 0..<width where isFood[y * width + x] {
                sumX += Double(x) + 0.5
                sumY += Double(y) + 0.5
                count += 1
                if let depth = sampler.value(x: x, y: y) { depths.append(depth) }
            }
        }
        guard let medianDepth = depths.median else { return Rings() }
        var rings = Rings(width: width, centreX: sumX / count, centreY: sumY / count)

        let millimetresPerPixel = medianDepth / lens.scaled(to: mask.size).fx
        let squared = DistanceField.squaredToOutside(isFood.map { !$0 }, width: width, height: height)
        let cardOutline = card.map { $0.points.map { (x: $0.x / mask.scale, y: $0.y * Double(height) / Double(mask.photo.height)) } }
        let isReading = if case .depth = source { true } else { false }
        for y in 0..<height {
            for x in 0..<width {
                let pixel = y * width + x
                guard Int(classes[pixel]) == FoodList.background else { continue }
                let distance = squared[pixel].squareRoot() * millimetresPerPixel
                guard distance >= innerRing.lowerBound, distance <= outerReach else { continue }
                // In depth, a pixel has a reading when the depth-map pixel nearest it does (4.11).
                guard sampler.value(x: x, y: y) != nil, !isReading || sampler.nearestIsValid(x: x, y: y) else { continue }
                if let cardOutline, contains(cardOutline, x: Double(x) + 0.5, y: Double(y) + 0.5) { continue }
                if distance <= innerRing.upperBound { rings.inner.append(pixel) } else { rings.outer.append(pixel) }
            }
        }
        return rings
    }

    /// Whether a point is inside an outline, by counting the edges a line to its right crosses.
    static func contains(_ outline: [(x: Double, y: Double)], x: Double, y: Double) -> Bool {
        var inside = false
        for index in outline.indices {
            let (a, b) = (outline[index], outline[(index + 1) % outline.count])
            if (a.y > y) != (b.y > y), x < a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) {
                inside.toggle()
            }
        }
        return inside
    }
}
