/// A plane in the top-down camera's frame, in millimetres. `normal` is a unit vector on the
/// camera's side, and `offset` is the camera's height above the plane.
public struct Plane: Sendable, Codable, Equatable {
    public var normal: Vector3
    public var offset: Double

    public init(normal: Vector3, offset: Double) {
        self.normal = normal
        self.offset = offset
    }

    /// How far a point stands above the plane, toward the camera; negative below it.
    public func height(of point: Vector3) -> Double {
        normal.dot(point) + offset
    }

    /// The same plane when every distance from the lens is multiplied by `factor`.
    public func scaled(by factor: Double) -> Plane {
        Plane(normal: normal, offset: offset * factor)
    }

    /// The distance along +z at which a ray from the lens meets the plane; `ray` has a z of 1.
    public func depth(along ray: Vector3) -> Double? {
        let slope = normal.dot(ray)
        return slope < 0 ? -offset / slope : nil
    }
}

/// The one plane fit (estimation design, The resting surface, step 3). The resting surface is
/// found with it, and each method fits its own plane with it at the surface pixels (Decision 7).
public enum PlaneFit {
    public struct Fitted: Sendable, Equatable {
        public var plane: Plane
        /// The root mean square distance to the plane of the points kept in the last round, in mm.
        public var residual: Double
    }

    static let rounds = 3
    static let trim = 2.5
    /// Makes a median absolute deviation comparable with a standard deviation.
    static let deviationScale = 1.4826

    /// A least-squares plane, then three rounds that drop the points farther than 2.5 scaled
    /// median absolute deviations and fit again. No random sampling. Nothing for points that
    /// span no plane.
    public static func fit(_ points: [Vector3]) -> Fitted? {
        guard var plane = leastSquares(points) else { return nil }
        var kept = points
        for _ in 0..<rounds {
            // Every point is judged again each round, so one dropped early can return.
            let heights = points.map(plane.height)
            guard let centre = heights.median, let spread = heights.map({ abs($0 - centre) }).median else { break }
            let limit = trim * deviationScale * spread
            let within = zip(points, heights).filter { abs($0.1 - centre) <= limit }.map(\.0)
            guard let next = leastSquares(within) else { break }
            (plane, kept) = (next, within)
        }
        let squares = kept.reduce(0.0) { $0 + plane.height(of: $1) * plane.height(of: $1) }
        return Fitted(plane: plane, residual: (squares / Double(kept.count)).squareRoot())
    }

    /// The plane z = a·x + b·y + c that leaves the least squared error in z.
    static func leastSquares(_ points: [Vector3]) -> Plane? {
        guard points.count >= 3 else { return nil }
        let mean = points.reduce(Vector3(0, 0, 0), +) / Double(points.count)
        var (sxx, sxy, syy, sxz, syz) = (0.0, 0.0, 0.0, 0.0, 0.0)
        for point in points {
            let d = point - mean
            sxx += d.x * d.x
            sxy += d.x * d.y
            syy += d.y * d.y
            sxz += d.x * d.z
            syz += d.y * d.z
        }
        let determinant = sxx * syy - sxy * sxy
        // Points on one line, or all at one place, span no plane.
        guard determinant > 1e-9 * max(1, sxx * syy) else { return nil }
        let a = (sxz * syy - syz * sxy) / determinant
        let b = (syz * sxx - sxz * sxy) / determinant
        let c = mean.z - a * mean.x - b * mean.y
        let length = (a * a + b * b + 1).squareRoot()
        return Plane(normal: Vector3(a, b, -1) / length, offset: c / length)
    }
}

extension [Double] {
    /// The middle value, or the mean of the two middle values; nothing for an empty list.
    public var median: Double? {
        guard !isEmpty else { return nil }
        let ordered = sorted()
        let middle = count / 2
        return count.isMultiple(of: 2) ? (ordered[middle - 1] + ordered[middle]) / 2 : ordered[middle]
    }

    /// The value that `share` of the list lies below, 0 to 1, between the two nearest values; nothing for an empty list.
    func percentile(_ share: Double) -> Double? {
        guard !isEmpty else { return nil }
        let ordered = sorted()
        let place = share * Double(count - 1)
        let low = Int(place)
        let high = Swift.min(low + 1, count - 1)
        return ordered[low] + (ordered[high] - ordered[low]) * (place - Double(low))
    }
}
