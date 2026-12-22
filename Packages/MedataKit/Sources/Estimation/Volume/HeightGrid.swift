import Foundation
import simd

/// The one integrator every method's volumes come from (4.4 to 4.7; estimation design, From surface
/// to volume; Q45): a grid of square cells in the method's plane, filled by dropping each food
/// pixel's surface point into its cell. Training calls it on a depth image, a plane and a mask alone.
public struct HeightGrid: Sendable {
    /// A cell some point reached: the food it belongs to and its height in millimetres, never below 0.
    public struct Cell: Sendable, Equatable {
        public var column: Int
        public var row: Int
        public var number: Int
        public var height: Double
    }

    public static let cellSide = 2.0
    /// Two foods meet at a height step where adjacent cells differ by more than this, in millimetres (6.2).
    public static let stepHeight = 10.0

    public let cellSide: Double
    /// Row by row, then column by column.
    public let cells: [Cell]
    /// Step 1's frame, in the top-down camera's frame: a cell's corner nearest the origin is at
    /// origin + column × side × u + row × side × v, and heights run along the plane's normal.
    let origin: SIMD3<Double>
    let u: SIMD3<Double>
    let v: SIMD3<Double>
    let normal: SIMD3<Double>

    /// Steps 1 to 4 of the design's table on one depth image, its distances multiplied by `scale`,
    /// measured from `plane` (in the top-down camera's frame, at the same scale). `lens` is the
    /// photo's, which the mask maps to by its own scale.
    public static func build(
        depth: DepthImage, scale: Double = 1, plane: Plane, mask: FoodMask, lens: LensParameters, foods: [VolumeFood],
        cellSide: Double = cellSide
    ) -> HeightGrid {
        build(reader: .image(depth, scale: scale), plane: plane, rays: MaskRays(mask: mask, lens: lens), foods: foods, cellSide: cellSide)
    }

    static func build(reader: DepthReader, plane: Plane, rays: MaskRays, foods: [VolumeFood], cellSide: Double = cellSide) -> HeightGrid {
        let foods = foods.sorted { $0.number < $1.number }
        var slot = [Int](repeating: -1, count: 256)
        for (index, food) in foods.enumerated() where (0..<256).contains(food.classIndex) {
            slot[food.classIndex] = index
        }
        let classes = rays.mask.classes
        let pixels = classes.indices.filter { slot[Int(classes[$0])] >= 0 }

        // Step 1: the frame, from where the line of sight through the food's centroid meets the plane.
        let centre = rays.centroid(of: pixels)
        let origin = plane.meeting(rays.ray(x: centre.x, y: centre.y)) ?? plane.point
        let n = plane.normal
        let across = SIMD3<Double>(1, 0, 0)
        let u = simd_normalize(across - simd_dot(across, n) * n)
        let v = simd_cross(n, u)

        // Step 2: each point adds its height to its cell's sum for its food, in pixel order.
        struct Key: Hashable { var column: Int, row: Int }
        var sums: [Key: [(height: Double, points: Int)]] = [:]
        for pixel in pixels {
            guard let point = reader.point(rays.ray(pixel)) else { continue }
            let offset = point - origin
            let (a, b) = (simd_dot(offset, u) / cellSide, simd_dot(offset, v) / cellSide)
            guard a.isFinite, b.isFinite, abs(a) < 1e9, abs(b) < 1e9 else { continue }
            let key = Key(column: Int(a.rounded(.down)), row: Int(b.rounded(.down)))
            let food = slot[Int(classes[pixel])]
            sums[key, default: Array(repeating: (0, 0), count: foods.count)][food].height += simd_dot(offset, n)
            sums[key]![food].points += 1
        }

        // Step 3: a cell belongs to the food with the most points, ties to the lower number, at that
        // food's mean height, or 0 where the mean is negative.
        let cells = sums.keys.sorted { ($0.row, $0.column) < ($1.row, $1.column) }.map { key in
            let entries = sums[key]!
            var owner = 0
            for index in entries.indices where entries[index].points > entries[owner].points { owner = index }
            let mean = entries[owner].height / Double(entries[owner].points)
            return Cell(column: key.column, row: key.row, number: foods[owner].number, height: max(0, mean))
        }
        return HeightGrid(cellSide: cellSide, cells: cells, origin: origin, u: u, v: v, normal: n)
    }

    /// The height of the steps a column is cut into for the carve; a column's last step is partial.
    static let columnStep = 2.0

    /// Steps 5 and 6: each column of a food the oblique mask shows is cut into 2 mm steps from the
    /// plane up, and only the steps whose centres land on food of any kind in the oblique photo, or
    /// outside its frame, are counted. A column every step of which counts keeps its height exactly.
    /// A food the oblique mask does not show keeps its columns whole.
    func carved(by outline: ObliqueOutline, foods: [VolumeFood]) -> HeightGrid {
        let seen = Set(foods.filter { outline.shows($0.classIndex) }.map(\.number))
        let cells = cells.map { cell in
            guard seen.contains(cell.number), cell.height > 0 else { return cell }
            let foot = origin + (Double(cell.column) + 0.5) * cellSide * u + (Double(cell.row) + 0.5) * cellSide * v
            var (counted, every) = (0.0, true)
            for step in 0..<Int((cell.height / Self.columnStep).rounded(.up)) {
                let bottom = Double(step) * Self.columnStep
                let length = min(Self.columnStep, cell.height - bottom)
                if outline.counts(foot + (bottom + length / 2) * normal) {
                    counted += length
                } else {
                    every = false
                }
            }
            var carved = cell
            if !every { carved.height = counted }
            return carved
        }
        return HeightGrid(cellSide: cellSide, cells: cells, origin: origin, u: u, v: v, normal: normal)
    }

    /// Step 4 and step 7: food number → cm³, the sum of height × cell area over its cells. A food whose
    /// volume is zero is absent.
    public func volumes() -> [Int: Double] {
        var volumes: [Int: Double] = [:]
        for cell in cells {
            volumes[cell.number, default: 0] += cell.height * cellSide * cellSide / 1000
        }
        return volumes.filter { $0.value > 0 }
    }

    /// Pairs of edge-adjacent cells of different foods whose heights differ by more than 10 mm.
    public var heightSteps: Int {
        struct Key: Hashable { var column: Int, row: Int }
        let byKey = Dictionary(cells.map { (Key(column: $0.column, row: $0.row), $0) }) { first, _ in first }
        var steps = 0
        for cell in cells {
            for neighbour in [Key(column: cell.column + 1, row: cell.row), Key(column: cell.column, row: cell.row + 1)] {
                guard let other = byKey[neighbour], other.number != cell.number else { continue }
                if abs(other.height - cell.height) > Self.stepHeight { steps += 1 }
            }
        }
        return steps
    }
}

/// The oblique photo as the carve reads it (4.5; estimation design, From surface to volume, step 5):
/// its foods' mask, its lens parameters and where its camera was against the top-down one.
struct ObliqueOutline {
    /// From the top-down camera's frame to the oblique camera's.
    let transform: RigidTransform
    let lens: LensParameters
    let mask: FoodMask

    init(top: CameraPose, oblique: CameraPose, lens: LensParameters, mask: FoodMask) {
        transform = RigidTransform.between(top, oblique)
        self.lens = lens
        self.mask = mask
    }

    /// Whether a point in the top-down camera's frame, taken to the oblique camera and projected,
    /// lands on a pixel of any food in the oblique mask, or outside the oblique photo's frame.
    func counts(_ point: SIMD3<Double>) -> Bool {
        let seen = transform.apply(point)
        guard seen.z > 0 else { return true }
        let (x, y) = (lens.cx + lens.fx * seen.x / seen.z, lens.cy + lens.fy * seen.y / seen.z)
        guard x >= 0, y >= 0, x < Double(lens.size.width), y < Double(lens.size.height) else { return true }
        let column = min(Int(x / mask.scale), mask.size.width - 1)
        let row = min(Int(y / mask.scale), mask.size.height - 1)
        return FoodList.isFoodArea(mask.classAt(x: column, y: row))
    }

    /// Whether any pixel of the oblique mask holds a class (4.6).
    func shows(_ classIndex: Int) -> Bool {
        mask.classes.contains(UInt8(truncatingIfNeeded: classIndex))
    }
}
