import Foundation

/// The top-down mask's pixels as directions from the top-down camera: x ÷ z and y ÷ z in its frame.
/// Every depth image is read along these through its own lens parameters, so images of different
/// sizes are read at the same places.
struct MaskRays {
    let mask: FoodMask
    /// The photo's.
    let lens: LensParameters

    func ray(_ index: Int) -> SIMD2<Double> {
        ray(x: Double(index % mask.size.width) + 0.5, y: Double(index / mask.size.width) + 0.5)
    }

    /// The direction through a point given in mask pixels.
    func ray(x: Double, y: Double) -> SIMD2<Double> {
        SIMD2((x * mask.scale - lens.cx) / lens.fx, (y * mask.scale - lens.cy) / lens.fy)
    }

    /// The pixels whose class is in the food area (3.3), row-major.
    var foodArea: [Int] {
        mask.classes.indices.filter { FoodList.isFoodArea(Int(mask.classes[$0])) }
    }

    /// The mean position of some pixels' centres, in mask pixels.
    func centroid(of pixels: [Int]) -> (x: Double, y: Double) {
        var (x, y) = (0.0, 0.0)
        for pixel in pixels {
            x += Double(pixel % mask.size.width) + 0.5
            y += Double(pixel / mask.size.width) + 0.5
        }
        return (x / Double(max(1, pixels.count)), y / Double(max(1, pixels.count)))
    }
}

/// A depth image as the volume step reads it: the distance along +z for a direction, or none.
struct DepthReader: Sendable {
    let distance: @Sendable (SIMD2<Double>) -> Double?

    /// The point a direction meets, in the top-down camera's frame.
    func point(_ ray: SIMD2<Double>) -> SIMD3<Double>? {
        distance(ray).map { SIMD3(ray.x * $0, ray.y * $0, $0) }
    }

    /// The same image with every distance multiplied by `factor`.
    func scaled(by factor: Double) -> DepthReader {
        DepthReader { ray in distance(ray).map { $0 * factor } }
    }

    /// This image, and `fallback` where it has no distance.
    func orElse(_ fallback: DepthReader?) -> DepthReader {
        guard let fallback else { return self }
        return DepthReader { ray in distance(ray) ?? fallback.distance(ray) }
    }

    /// The sensor's depth, read bilinearly from readings only: a pixel below the highest confidence
    /// counts as having no distance (4.11). A direction with no reading among its four nearest pixels
    /// has none.
    static func readings(_ map: DepthMap) -> DepthReader {
        let (millimetres, confidence, lens) = (map.millimetres, map.confidence, map.lens)
        return DepthReader { ray in
            bilinear(ray, lens: lens) { index in
                confidence[index] == DepthMap.highestConfidence && millimetres[index].isFinite ? Double(millimetres[index]) : nil
            }
        }
    }

    /// A model's depth image with every distance multiplied by `scale`, read bilinearly from the
    /// pixels that have a distance.
    static func image(_ image: DepthImage, scale: Double = 1) -> DepthReader {
        let (millimetres, lens) = (image.millimetres, image.lens)
        return DepthReader { ray in
            bilinear(ray, lens: lens) { millimetres[$0].isFinite ? Double(millimetres[$0]) * scale : nil }
        }
    }

    /// The four pixels nearest a direction, weighted by distance; pixels with no value are left out
    /// and the rest weighted again. Positions beyond the outer pixel centres take the edge's values.
    static func bilinear(_ ray: SIMD2<Double>, lens: LensParameters, value: (Int) -> Double?) -> Double? {
        let (width, height) = (lens.size.width, lens.size.height)
        let x = min(max(lens.cx + lens.fx * ray.x - 0.5, 0), Double(width - 1))
        let y = min(max(lens.cy + lens.fy * ray.y - 0.5, 0), Double(height - 1))
        guard x.isFinite, y.isFinite else { return nil }
        let (x0, y0) = (Int(x), Int(y))
        let (x1, y1) = (min(x0 + 1, width - 1), min(y0 + 1, height - 1))
        let (tx, ty) = (x - Double(x0), y - Double(y0))
        var (sum, weights, plain, count) = (0.0, 0.0, 0.0, 0)
        for (index, weight) in [
            (y0 * width + x0, (1 - tx) * (1 - ty)), (y0 * width + x1, tx * (1 - ty)),
            (y1 * width + x0, (1 - tx) * ty), (y1 * width + x1, tx * ty),
        ] {
            guard let value = value(index) else { continue }
            sum += weight * value
            weights += weight
            plain += value
            count += 1
        }
        guard count > 0 else { return nil }
        // Every pixel with a value carries no weight only where the position is exactly on another's centre.
        return weights > 0 ? sum / weights : plain / Double(count)
    }

    /// The pixel whose area holds a direction.
    static func nearest(_ ray: SIMD2<Double>, lens: LensParameters) -> Int {
        let x = min(max(Int((lens.cx + lens.fx * ray.x).rounded(.down)), 0), lens.size.width - 1)
        let y = min(max(Int((lens.cy + lens.fy * ray.y).rounded(.down)), 0), lens.size.height - 1)
        return y * lens.size.width + x
    }
}
