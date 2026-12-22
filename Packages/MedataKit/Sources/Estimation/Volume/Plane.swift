import Foundation
import simd

/// A plane in the top-down camera's frame, in millimetres.
public struct Plane: Sendable, Codable, Equatable {
    public var point: SIMD3<Double>
    /// Unit length, toward the camera.
    public var normal: SIMD3<Double>

    public init(point: SIMD3<Double>, normal: SIMD3<Double>) {
        self.point = point
        self.normal = normal
    }

    /// Signed distance along the normal: positive on the camera's side.
    public func height(of point: SIMD3<Double>) -> Double {
        simd_dot(normal, point - self.point)
    }

    /// The same plane seen in a depth image whose distances are all multiplied by `factor`.
    public func scaled(by factor: Double) -> Plane {
        Plane(point: point * factor, normal: normal)
    }

    /// Where the line of sight along a direction (x ÷ z, y ÷ z) meets the plane in front of the camera.
    public func meeting(_ ray: SIMD2<Double>) -> SIMD3<Double>? {
        let direction = SIMD3(ray.x, ray.y, 1)
        let denominator = simd_dot(normal, direction)
        guard denominator != 0 else { return nil }
        let t = simd_dot(normal, point) / denominator
        return t > 0 ? direction * t : nil
    }
}

/// The one plane fit (estimation design, The resting surface, step 3; Decision 7): a least-squares
/// plane, then three rounds that drop the points farther from it than 2.5 scaled median absolute
/// deviations and fit again. No random sampling. Every method fits its plane here.
enum PlaneFit {
    struct Fit: Equatable {
        var plane: Plane
        /// The indices of the points kept in the last round.
        var kept: [Int]
        /// The root mean square distance of those points to the plane, in millimetres.
        var residual: Double
    }

    static let rounds = 3
    static let deviations = 2.5
    /// Turns a median absolute deviation into a standard deviation for normally spread residuals.
    static let deviationPerMedian = 1.4826

    static func fit(_ points: [SIMD3<Double>]) -> Fit? {
        var kept = Array(points.indices)
        guard var plane = leastSquares(points, kept) else { return nil }
        for _ in 0..<rounds {
            let residuals = kept.map { plane.height(of: points[$0]) }
            let centre = median(residuals)
            let spread = deviationPerMedian * median(residuals.map { abs($0 - centre) })
            guard spread > 0 else { break }
            let next = zip(kept, residuals).filter { abs($0.1) <= deviations * spread }.map(\.0)
            guard let refitted = leastSquares(points, next) else { break }
            kept = next
            plane = refitted
        }
        var squares = 0.0
        for index in kept {
            let height = plane.height(of: points[index])
            squares += height * height
        }
        return Fit(plane: plane, kept: kept, residual: (squares / Double(kept.count)).squareRoot())
    }

    /// The plane through the points' centroid whose normal is the direction of least spread.
    static func leastSquares(_ points: [SIMD3<Double>], _ indices: [Int]) -> Plane? {
        guard indices.count >= 3 else { return nil }
        var centroid = SIMD3<Double>.zero
        for index in indices { centroid += points[index] }
        centroid /= Double(indices.count)
        var covariance = [[Double]](repeating: [0, 0, 0], count: 3)
        for index in indices {
            let d = points[index] - centroid
            for row in 0..<3 {
                for column in row..<3 { covariance[row][column] += d[row] * d[column] }
            }
        }
        for row in 0..<3 {
            for column in 0..<row { covariance[row][column] = covariance[column][row] }
        }
        var normal = smallestEigenvector(covariance)
        // Toward the camera, which is at the origin.
        if simd_dot(normal, centroid) > 0 { normal = -normal }
        return Plane(point: centroid, normal: simd_normalize(normal))
    }

    /// The eigenvector of the smallest eigenvalue of a symmetric 3 × 3 matrix, by cyclic Jacobi rotations.
    static func smallestEigenvector(_ matrix: [[Double]]) -> SIMD3<Double> {
        var a = matrix
        var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for _ in 0..<50 {
            let off = a[0][1] * a[0][1] + a[0][2] * a[0][2] + a[1][2] * a[1][2]
            let diagonal = a[0][0] * a[0][0] + a[1][1] * a[1][1] + a[2][2] * a[2][2]
            if off <= diagonal * 1e-30 { break }
            for (p, q) in [(0, 1), (0, 2), (1, 2)] where a[p][q] != 0 {
                let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
                let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                let c = 1 / (t * t + 1).squareRoot()
                let s = t * c
                for k in 0..<3 {
                    let (kp, kq) = (a[k][p], a[k][q])
                    a[k][p] = c * kp - s * kq
                    a[k][q] = s * kp + c * kq
                }
                for k in 0..<3 {
                    let (pk, qk) = (a[p][k], a[q][k])
                    a[p][k] = c * pk - s * qk
                    a[q][k] = s * pk + c * qk
                }
                for k in 0..<3 {
                    let (kp, kq) = (v[k][p], v[k][q])
                    v[k][p] = c * kp - s * kq
                    v[k][q] = s * kp + c * kq
                }
            }
        }
        let smallest = (0..<3).min { a[$0][$0] < a[$1][$1] }!
        return SIMD3(v[0][smallest], v[1][smallest], v[2][smallest])
    }
}

/// The middle value, or the mean of the two middle values; 0 for no values.
func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let middle = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
}
