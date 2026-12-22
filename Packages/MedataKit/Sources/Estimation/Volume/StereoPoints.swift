import Foundation
import simd

/// A point of the food or the resting surface placed from both photos of a 2-view capture (4.21).
struct PlacedPoint: Sendable, Codable, Equatable {
    /// Where it lies in the top-down photo, in that photo's pixels.
    var pixel: PixelPoint
    /// Its distance along the top-down camera's +z, in millimetres.
    var depth: Double
}

/// The `stereo` blob: the points placed, none where the two photos are from different sessions.
struct StereoBlob: Codable, Equatable {
    var points: [PlacedPoint]
}

/// Places points both photos show from the camera positions tracking gives for them (4.21;
/// estimation design, Points placed from two photos). The positions are known, so a point's match
/// can lie only along one line in the oblique photo, and no learned matcher is needed. It reads
/// photo pixels, so it runs in `prepare`.
enum StereoPoints {
    /// Both photos are compared as 8-bit grey at this width.
    static let width = 640
    static let candidateCount = 400
    /// Pixels between two candidates, at least.
    static let spacing = 8
    /// The structure tensor's window, and the patch compared.
    static let window = 7
    static let patch = 11
    /// The depths searched, evenly spaced in inverse depth, in millimetres.
    static let depthCount = 256
    static let nearest = 200.0
    static let farthest = 600.0
    static let acceptance = 0.80
    /// No score at a depth whose match lies more than `spread` pixels from the best one's may exceed
    /// this share of the best.
    static let ambiguity = 0.90
    static let spread = 2.0
    /// The surface pixels' bounding box is grown by this share, the card's area by `cardGrowth`.
    static let regionGrowth = 0.10
    static let cardGrowth = 0.15

    /// Steps 1 to 4 of the design's table. `surface` is the capture's surface pixels in the top-down
    /// mask; `card` the top-down card's corners. Nothing is placed when the two photos are from
    /// different sessions.
    static func place(top: ViewInput, oblique: ViewInput, surface: [Int], card: CardCorners?) throws -> [PlacedPoint] {
        guard top.sessionGeneration == oblique.sessionGeneration else { return [] }
        let first = try GreyImage(top.photo, lens: top.lens)
        let second = try GreyImage(oblique.photo, lens: oblique.lens)
        let candidates = corners(in: first, allowed: region(in: first, top: top, surface: surface, card: card))
        let forward = Search(from: first, to: second, transform: RigidTransform.between(top.pose, oblique.pose), pose: top.pose)
        let backward = Search(from: second, to: first, transform: RigidTransform.between(oblique.pose, top.pose), pose: oblique.pose)
        let scale = (x: Double(top.size.width) / Double(first.width), y: Double(top.size.height) / Double(first.height))
        return candidates.compactMap { pixel in
            // Step 3's last check: the match, searched back from the oblique photo, leads to the candidate.
            guard let inverse = forward.inverseDepth(at: pixel),
                  let match = second.pixel(nearest: forward.position(of: pixel, inverseDepth: inverse)),
                  let back = backward.inverseDepth(at: match),
                  simd_distance(backward.position(of: match, inverseDepth: back), first.centre(of: pixel)) <= spread
            else { return nil }
            let centre = first.centre(of: pixel)
            return PlacedPoint(pixel: PixelPoint(x: centre.x * scale.x, y: centre.y * scale.y), depth: 1 / inverse)
        }
    }

    // MARK: Step 1: candidates

    /// The grey pixels where a candidate may lie: inside the food area or the surface pixels'
    /// bounding box grown by 10 %, and outside the card's area grown by 15 %.
    static func region(in image: GreyImage, top: ViewInput, surface: [Int], card: CardCorners?) -> [Bool] {
        let mask = top.mask
        let photoPerGrey = (x: Double(top.size.width) / Double(image.width), y: Double(top.size.height) / Double(image.height))
        var box: (minX: Double, minY: Double, maxX: Double, maxY: Double)?
        if !surface.isEmpty {
            var (minX, minY, maxX, maxY) = (Int.max, Int.max, Int.min, Int.min)
            for pixel in surface {
                let (x, y) = (pixel % mask.size.width, pixel / mask.size.width)
                (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x + 1), max(maxY, y + 1))
            }
            // In the photo's pixels, grown about its centre.
            let (centreX, centreY) = (Double(minX + maxX) / 2 * mask.scale, Double(minY + maxY) / 2 * mask.scale)
            let (halfWidth, halfHeight) = (Double(maxX - minX) / 2 * mask.scale * (1 + regionGrowth), Double(maxY - minY) / 2 * mask.scale * (1 + regionGrowth))
            box = (centreX - halfWidth, centreY - halfHeight, centreX + halfWidth, centreY + halfHeight)
        }
        let blanked = card.map { $0.grown(by: cardGrowth) }
        var allowed = [Bool](repeating: false, count: image.width * image.height)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let photo = PixelPoint(x: (Double(x) + 0.5) * photoPerGrey.x, y: (Double(y) + 0.5) * photoPerGrey.y)
                let (column, row) = (Int(photo.x / mask.scale), Int(photo.y / mask.scale))
                let isFood = column < mask.size.width && row < mask.size.height
                    && FoodList.isFoodArea(Int(mask.classes[row * mask.size.width + column]))
                let inBox = box.map { photo.x >= $0.minX && photo.x < $0.maxX && photo.y >= $0.minY && photo.y < $0.maxY } ?? false
                guard isFood || inBox else { continue }
                if let blanked, RestingSurface.isInside(photo, blanked) { continue }
                allowed[y * image.width + x] = true
            }
        }
        return allowed
    }

    /// The strongest corners, by the smaller eigenvalue of the 7 × 7 structure tensor, at least 8
    /// pixels apart, strongest first: grey pixel indices. Ties go to the earlier pixel.
    static func corners(in image: GreyImage, allowed: [Bool]) -> [Int] {
        let (width, height) = (image.width, image.height)
        let values = image.values
        var xx = [Double](repeating: 0, count: values.count)
        var xy = xx, yy = xx
        for y in 1..<max(1, height - 1) {
            for x in 1..<max(1, width - 1) {
                let index = y * width + x
                let dx = (values[index + 1] - values[index - 1]) / 2
                let dy = (values[index + width] - values[index - width]) / 2
                (xx[index], xy[index], yy[index]) = (dx * dx, dx * dy, dy * dy)
            }
        }
        let (a, b, c) = (boxSums(xx, width: width, height: height), boxSums(xy, width: width, height: height), boxSums(yy, width: width, height: height))
        // A candidate's patch lies wholly inside the photo.
        let margin = patch / 2
        var strengths: [(strength: Double, index: Int)] = []
        for y in margin..<max(margin, height - margin) {
            for x in margin..<max(margin, width - margin) {
                let index = y * width + x
                guard allowed[index] else { continue }
                let half = (a[index] - c[index]) / 2
                let smaller = (a[index] + c[index]) / 2 - (half * half + b[index] * b[index]).squareRoot()
                if smaller > 0 { strengths.append((smaller, index)) }
            }
        }
        strengths.sort { $0.strength != $1.strength ? $0.strength > $1.strength : $0.index < $1.index }

        // Kept corners by 8-pixel bucket, so each is checked against its neighbours only.
        let columns = width / spacing + 1
        var buckets: [Int: [Int]] = [:]
        var kept: [Int] = []
        for candidate in strengths {
            let (x, y) = (candidate.index % width, candidate.index / width)
            let (column, row) = (x / spacing, y / spacing)
            var isClear = true
            search: for r in (row - 1)...(row + 1) {
                for c in (column - 1)...(column + 1) {
                    for other in buckets[r * columns + c] ?? [] {
                        let (ox, oy) = (other % width, other / width)
                        if (ox - x) * (ox - x) + (oy - y) * (oy - y) < spacing * spacing {
                            isClear = false
                            break search
                        }
                    }
                }
            }
            guard isClear else { continue }
            kept.append(candidate.index)
            buckets[row * columns + column, default: []].append(candidate.index)
            if kept.count == candidateCount { break }
        }
        return kept
    }

    /// Each pixel's sum over the 7 × 7 window centred on it; pixels outside the image add nothing.
    private static func boxSums(_ values: [Double], width: Int, height: Int) -> [Double] {
        let half = window / 2
        var across = [Double](repeating: 0, count: values.count)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0.0
                for k in max(0, x - half)...min(width - 1, x + half) { sum += values[y * width + k] }
                across[y * width + x] = sum
            }
        }
        var sums = [Double](repeating: 0, count: values.count)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0.0
                for k in max(0, y - half)...min(height - 1, y + half) { sum += across[k * width + x] }
                sums[y * width + x] = sum
            }
        }
        return sums
    }
}

// MARK: Steps 2 and 3: search and acceptance

extension StereoPoints {
    /// The search along one candidate's line in the other photo. For a plane in the first camera's
    /// frame whose points X hold n · X = d, the other photo's pixel of a first-photo pixel q is
    /// (A + B ÷ d) q, with A = K′ R K⁻¹ and B = K′ t nᵀ K⁻¹: R and t take the first camera to the
    /// other, and n is up in the first camera's frame.
    struct Search {
        let from: GreyImage
        let to: GreyImage
        let a: simd_double3x3
        let b: simd_double3x3
        /// Up, in the first camera's frame.
        let up: SIMD3<Double>
        /// Inverse depths, nearest first.
        let inverseDepths: [Double]

        init(from: GreyImage, to: GreyImage, transform: RigidTransform, pose: CameraPose) {
            self.from = from
            self.to = to
            let unproject = from.lens.inverseMatrix
            let up = pose.worldFromCamera.rotation.transpose * World.up
            let t = transform.translation
            a = to.lens.matrix * transform.rotation * unproject
            b = to.lens.matrix * simd_double3x3(columns: (t * up.x, t * up.y, t * up.z)) * unproject
            self.up = up
            let (near, far) = (1 / StereoPoints.nearest, 1 / StereoPoints.farthest)
            inverseDepths = (0..<StereoPoints.depthCount).map { near - (near - far) * Double($0) / Double(StereoPoints.depthCount - 1) }
        }

        /// The other photo's position of a pixel's centre, on the horizontal plane through its point at
        /// an inverse depth.
        func position(of pixel: Int, inverseDepth: Double) -> SIMD2<Double> {
            let q = SIMD3(from.centre(of: pixel), 1)
            let mapped = a * q + b * q * (inverseDepth / simd_dot(up, from.lens.inverseMatrix * q))
            return SIMD2(mapped.x, mapped.y) / mapped.z
        }

        /// Steps 2 and 3 for one candidate, whose patch lies wholly inside its photo: the inverse
        /// depth of its best match where that is good enough and unambiguous, refined; nil otherwise.
        func inverseDepth(at pixel: Int) -> Double? {
            let width = from.width
            let (cx, cy) = (pixel % width, pixel / width)
            let half = StereoPoints.patch / 2
            // The candidate's patch, without its mean, and each of its pixels taken by A and by B.
            var template: [Double] = []
            var throughA: [SIMD3<Double>] = []
            var throughB: [SIMD3<Double>] = []
            for dy in -half...half {
                for dx in -half...half {
                    template.append(from.values[(cy + dy) * width + cx + dx])
                    let q = SIMD3(Double(cx + dx) + 0.5, Double(cy + dy) + 0.5, 1)
                    throughA.append(a * q)
                    throughB.append(b * q)
                }
            }
            let mean = template.reduce(0, +) / Double(template.count)
            template = template.map { $0 - mean }
            let templateNorm = template.reduce(0) { $0 + $1 * $1 }
            let rise = simd_dot(up, from.lens.inverseMatrix * SIMD3(from.centre(of: pixel), 1))
            guard templateNorm > 0, rise != 0 else { return nil }

            let centre = template.count / 2
            var scores = [Double?](repeating: nil, count: inverseDepths.count)
            var matches = [SIMD2<Double>?](repeating: nil, count: inverseDepths.count)
            var sample = [Double](repeating: 0, count: template.count)
            for (k, inverse) in inverseDepths.enumerated() {
                // The horizontal plane through the candidate's point at this depth.
                let reciprocal = inverse / rise
                var inside = true
                for index in template.indices {
                    let mapped = throughA[index] + throughB[index] * reciprocal
                    guard mapped.z > 0, let value = to.bilinear(x: mapped.x / mapped.z - 0.5, y: mapped.y / mapped.z - 0.5) else {
                        inside = false
                        break
                    }
                    sample[index] = value
                    if index == centre { matches[k] = SIMD2(mapped.x, mapped.y) / mapped.z }
                }
                if inside { scores[k] = Self.correlation(template, templateNorm, sample) }
            }
            return accepted(scores: scores, matches: matches)
        }

        /// Zero-mean normalised cross-correlation of the candidate's patch with a sampled one.
        private static func correlation(_ template: [Double], _ templateNorm: Double, _ sample: [Double]) -> Double? {
            let mean = sample.reduce(0, +) / Double(sample.count)
            var (product, norm) = (0.0, 0.0)
            for index in sample.indices {
                let value = sample[index] - mean
                product += template[index] * value
                norm += value * value
            }
            guard norm > 0 else { return nil }
            return product / (templateNorm * norm).squareRoot()
        }

        /// The best score is at least 0.80, and no score whose match lies more than 2 pixels from the
        /// best one's exceeds 0.90 of it. The inverse depth is refined by a parabola through the best
        /// score and its neighbours.
        private func accepted(scores: [Double?], matches: [SIMD2<Double>?]) -> Double? {
            var best: Int?
            for (k, score) in scores.enumerated() {
                guard let score else { continue }
                if best.map({ score > scores[$0]! }) ?? true { best = k }
            }
            guard let best, let top = scores[best], top >= StereoPoints.acceptance, let match = matches[best] else { return nil }
            for (k, score) in scores.enumerated() {
                guard let score, let other = matches[k], simd_distance(other, match) > StereoPoints.spread else { continue }
                if score > StereoPoints.ambiguity * top { return nil }
            }
            var inverse = inverseDepths[best]
            if best > 0, best < scores.count - 1, let before = scores[best - 1], let after = scores[best + 1] {
                let curvature = before - 2 * top + after
                if curvature < 0 {
                    let offset = min(0.5, max(-0.5, 0.5 * (before - after) / curvature))
                    inverse += offset * (inverseDepths[best + 1] - inverseDepths[best])
                }
            }
            return inverse
        }
    }
}

// MARK: Grey images

/// A photo as 8-bit grey at 640 pixels wide, its height in proportion, with the photo's lens
/// parameters scaled to that size. The values are held as `Double` for the arithmetic.
struct GreyImage {
    let width: Int
    let height: Int
    let lens: LensParameters
    let values: [Double]

    init(_ photo: Data, lens photoLens: LensParameters) throws {
        let decoded = try PhotoDecoder.decode(photo)
        let size = decoded.size
        var grey = [Double](repeating: 0, count: size.count)
        for pixel in 0..<size.count {
            let (r, g, b) = (Int(decoded.rgb[pixel * 3]), Int(decoded.rgb[pixel * 3 + 1]), Int(decoded.rgb[pixel * 3 + 2]))
            grey[pixel] = Double((299 * r + 587 * g + 114 * b + 500) / 1000)
        }
        let width = StereoPoints.width
        let height = max(1, Int((Double(size.height) * Double(width) / Double(size.width)).rounded()))
        // Each grey pixel is the mean of the photo pixels its area covers, then rounded to 8 bits.
        let columns = Self.coverage(from: size.width, to: width)
        var across = [Double](repeating: 0, count: size.height * width)
        for y in 0..<size.height {
            for (x, parts) in columns.enumerated() {
                var sum = 0.0
                for part in parts { sum += grey[y * size.width + part.index] * part.weight }
                across[y * width + x] = sum
            }
        }
        var down = [Double](repeating: 0, count: height * width)
        for (y, parts) in Self.coverage(from: size.height, to: height).enumerated() {
            for x in 0..<width {
                var sum = 0.0
                for part in parts { sum += across[part.index * width + x] * part.weight }
                down[y * width + x] = min(255, max(0, sum.rounded()))
            }
        }
        self.width = width
        self.height = height
        lens = photoLens.scaled(to: PixelSize(width: width, height: height))
        values = down
    }

    /// For each of `target` pixels along one axis, the `source` pixels its area covers, each weighted
    /// by the share of the target pixel it fills.
    private static func coverage(from source: Int, to target: Int) -> [[(index: Int, weight: Double)]] {
        let scale = Double(source) / Double(target)
        return (0..<target).map { i in
            let (start, end) = (Double(i) * scale, Double(i + 1) * scale)
            return (Int(start)..<min(source, Int(end.rounded(.up)))).compactMap { j in
                let overlap = min(end, Double(j + 1)) - max(start, Double(j))
                return overlap > 0 ? (j, overlap / scale) : nil
            }
        }
    }

    /// A pixel's centre, as a position in the image.
    func centre(of pixel: Int) -> SIMD2<Double> {
        SIMD2(Double(pixel % width) + 0.5, Double(pixel / width) + 0.5)
    }

    /// The pixel holding a position, where a candidate's patch about it lies wholly inside the image.
    func pixel(nearest position: SIMD2<Double>) -> Int? {
        let half = Double(StereoPoints.patch / 2)
        guard position.x >= half, position.y >= half, position.x < Double(width) - half, position.y < Double(height) - half else {
            return nil
        }
        return Int(position.y) * width + Int(position.x)
    }

    /// The value at an array position, bilinear between the four nearest pixels; nil outside the
    /// outer pixel centres.
    func bilinear(x: Double, y: Double) -> Double? {
        guard x >= 0, y >= 0, x <= Double(width - 1), y <= Double(height - 1) else { return nil }
        let (x0, y0) = (Int(x), Int(y))
        let (x1, y1) = (min(x0 + 1, width - 1), min(y0 + 1, height - 1))
        let (tx, ty) = (x - Double(x0), y - Double(y0))
        let top = values[y0 * width + x0] * (1 - tx) + values[y0 * width + x1] * tx
        let bottom = values[y1 * width + x0] * (1 - tx) + values[y1 * width + x1] * tx
        return top * (1 - ty) + bottom * ty
    }
}

extension LensParameters {
    /// K: a point in the camera's frame to homogeneous pixel positions.
    var matrix: simd_double3x3 {
        simd_double3x3(rows: [SIMD3(fx, 0, cx), SIMD3(0, fy, cy), SIMD3(0, 0, 1)])
    }

    /// K⁻¹: a pixel position to the direction (x ÷ z, y ÷ z, 1).
    var inverseMatrix: simd_double3x3 {
        simd_double3x3(rows: [SIMD3(1 / fx, 0, -cx / fx), SIMD3(0, 1 / fy, -cy / fy), SIMD3(0, 0, 1)])
    }
}
