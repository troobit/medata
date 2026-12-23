extension LensParameters {
    /// The ray from the lens through an image position, with a z of 1. A pixel's centre is at its index plus a half.
    func ray(x: Double, y: Double) -> Vector3 {
        Vector3((x - cx) / fx, (y - cy) / fy, 1)
    }
}

/// Reads a depth image of the top-down view at the pixels of another image of the same view,
/// which is the top-down mask everywhere in the volume step. Pixel centres are aligned.
struct DepthSampler {
    private let values: [Float]
    private let valid: [Bool]
    private let width: Int
    private let columns: [Sample]
    private let rows: [Sample]
    private let nearestColumns: [Int]
    private let nearestRows: [Int]

    private init(values: [Float], valid: [Bool], size: PixelSize, target: PixelSize) {
        self.values = values
        self.valid = valid
        width = size.width
        columns = (0..<target.width).map { Sample(at: $0, of: target.width, in: size.width) }
        rows = (0..<target.height).map { Sample(at: $0, of: target.height, in: size.height) }
        nearestColumns = (0..<target.width).map { min(size.width - 1, (2 * $0 + 1) * size.width / (2 * target.width)) }
        nearestRows = (0..<target.height).map { min(size.height - 1, (2 * $0 + 1) * size.height / (2 * target.height)) }
    }

    /// Every pixel the image gives a distance for.
    init(_ image: DepthImage, at target: PixelSize) {
        let values = image.distances
        self.init(values: values, valid: values.map(\.isFinite), size: image.size, target: target)
    }

    /// Every pixel the sensor gives a distance for, whatever its confidence.
    init(_ map: DepthMap, at target: PixelSize) {
        let values = map.distances
        self.init(values: values, valid: values.map(\.isFinite), size: map.size, target: target)
    }

    /// The sensor's depth readings only: its pixels at the highest confidence (4.11).
    init(readings map: DepthMap, at target: PixelSize) {
        let values = map.distances
        let valid = zip(values, map.confidences).map { $0.isFinite && $1 == DepthMap.highestConfidence }
        self.init(values: values, valid: valid, size: map.size, target: target)
    }

    /// The distance at a target pixel, bilinear over those of its four neighbours that hold one;
    /// nothing where none does.
    func value(x: Int, y: Int) -> Double? {
        let (column, row) = (columns[x], rows[y])
        let (across, down) = (Double(column.fraction), Double(row.fraction))
        var (sum, total) = (0.0, 0.0)
        func add(_ px: Int, _ py: Int, _ weight: Double) {
            let index = py * width + px
            guard weight > 0, valid[index] else { return }
            sum += weight * Double(values[index])
            total += weight
        }
        add(column.low, row.low, (1 - across) * (1 - down))
        add(column.high, row.low, across * (1 - down))
        add(column.low, row.high, (1 - across) * down)
        add(column.high, row.high, across * down)
        return total > 0 ? sum / total : nil
    }

    /// Whether the image's pixel nearest a target pixel holds a distance.
    func nearestIsValid(x: Int, y: Int) -> Bool {
        valid[nearestRows[y] * width + nearestColumns[x]]
    }
}
