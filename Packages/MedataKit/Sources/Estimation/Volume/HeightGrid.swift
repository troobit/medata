/// From surface to volume (4.4 to 4.7): one implementation used by every method. The food's
/// points are dropped onto square cells laid on the method's plane, and each cell's column of
/// space goes to one food, so no space is counted twice.
public struct HeightGrid: Sendable, Equatable {
    public struct Cell: Sendable, Equatable {
        /// The cell's place along the plane's two axes, in cells from the origin.
        public var column: Int
        public var row: Int
        /// The class of the food it belongs to: a food-list index, or `Unknown food`'s.
        public var food: Int
        /// In mm above the plane; never negative.
        public var height: Double
        /// The part of the cell that food of any kind covers, 0 to 1.
        public var share: Double
    }

    /// Where the cells lie, in the top-down camera's frame: a cell's corner is
    /// `origin + first × column × cellSize + second × row × cellSize`, and height runs along `normal`.
    public struct Frame: Sendable, Equatable {
        public var origin: Vector3
        public var first: Vector3
        public var second: Vector3
        public var normal: Vector3
    }

    /// The oblique photo the columns are cut by in 2-view (4.5).
    public struct Carve: Sendable {
        /// From the top-down camera's frame to the oblique camera's.
        var toOblique: RigidTransform
        /// The oblique lens at its mask's size.
        var lens: LensParameters
        var mask: FoodMask

        public init(top: ViewInput, oblique: ViewInput) {
            toOblique = RigidTransform.between(top.pose, oblique.pose)
            lens = oblique.lens.scaled(to: oblique.mask.size)
            mask = oblique.mask
        }

        /// Whether a point of the top-down camera's frame counts: seen from the oblique photo it
        /// falls on food of any kind, or outside the photo's frame.
        func counts(_ point: Vector3, classes: [UInt8]) -> Bool {
            let seen = toOblique.apply(point)
            guard seen.z > 0 else { return true }
            let (x, y) = ((lens.fx * seen.x / seen.z + lens.cx).rounded(.down), (lens.fy * seen.y / seen.z + lens.cy).rounded(.down))
            guard x >= 0, y >= 0, x < Double(mask.size.width), y < Double(mask.size.height) else { return true }
            return FoodList.isFoodArea(Int(classes[Int(y) * mask.size.width + Int(x)]))
        }
    }

    /// The side of a cell in mm.
    public var cellSize: Double
    /// Row by row, each row by column.
    public var cells: [Cell]
    /// Nothing for a grid with no cells.
    public var frame: Frame?

    public static let cellSize = 2.0
    /// The height of one step of a column in 2-view, in mm.
    public static let stepSize = 2.0
    /// Adjacent cells of different foods farther apart in height than this are a height step (6.2).
    public static let stepHeight = 10.0
    /// A cell's share is judged at this many places along each side.
    static let placesAcross = 4

    /// Steps 1 to 3. `depth` is a depth image of the top-down view and `mask` the top-down mask;
    /// every distance is multiplied by `scale`, and `plane` is the method's plane at that scale.
    public static func build(depth: DepthImage, scale: Double = 1, plane: Plane, mask: FoodMask, cellSize: Double = cellSize) -> HeightGrid {
        let (width, height) = (mask.size.width, mask.size.height)
        let classes = mask.indices
        let lens = depth.lens.scaled(to: mask.size)
        let sampler = DepthSampler(depth, at: mask.size)

        // Step 1: the origin is where the ray through the food area's centroid meets the plane;
        // the first axis is the camera's +x laid on the plane.
        var (sumX, sumY, count) = (0.0, 0.0, 0.0)
        for pixel in classes.indices where FoodList.isFoodArea(Int(classes[pixel])) {
            sumX += Double(pixel % width) + 0.5
            sumY += Double(pixel / width) + 0.5
            count += 1
        }
        let empty = HeightGrid(cellSize: cellSize, cells: [], frame: nil)
        guard count > 0 else { return empty }
        let centre = lens.ray(x: sumX / count, y: sumY / count)
        guard let reach = plane.depth(along: centre) else { return empty }
        let origin = centre * reach
        let across = Vector3(1, 0, 0) - plane.normal * plane.normal.x
        guard across.length > 0 else { return empty }
        let first = across.normalised
        let second = plane.normal.cross(first)

        // Step 2: one point per food pixel, added to its cell's sum for its food.
        struct Key: Hashable {
            var column: Int
            var row: Int
            var food: Int
        }
        var sums: [Key: (points: Int, height: Double)] = [:]
        for y in 0..<height {
            for x in 0..<width {
                let food = Int(classes[y * width + x])
                guard FoodList.isFoodArea(food), let distance = sampler.value(x: x, y: y) else { continue }
                let point = lens.ray(x: Double(x) + 0.5, y: Double(y) + 0.5) * (distance * scale)
                let offset = point - origin
                let key = Key(
                    column: Int((offset.dot(first) / cellSize).rounded(.down)), row: Int((offset.dot(second) / cellSize).rounded(.down)),
                    food: food
                )
                let sum = sums[key] ?? (0, 0)
                sums[key] = (sum.points + 1, sum.height + plane.height(of: point))
            }
        }

        // Step 3: a cell goes to the food with the most points in it, ties to the lower number.
        // A food's number rises with its class, so the lower class is the lower number.
        struct Place: Hashable {
            var column: Int
            var row: Int
        }
        var best: [Place: (food: Int, points: Int, height: Double)] = [:]
        for (key, sum) in sums {
            let place = Place(column: key.column, row: key.row)
            if let held = best[place], held.points > sum.points || (held.points == sum.points && held.food < key.food) { continue }
            best[place] = (key.food, sum.points, sum.height)
        }
        // A place in a cell is covered when the lens shows it, at the cell's height, on a food pixel.
        func share(of place: Place, at level: Double) -> Double {
            var covered = 0
            for i in 0..<placesAcross * placesAcross {
                let along = (Double(place.column) + (Double(i % placesAcross) + 0.5) / Double(placesAcross)) * cellSize
                let down = (Double(place.row) + (Double(i / placesAcross) + 0.5) / Double(placesAcross)) * cellSize
                let point = origin + first * along + second * down + plane.normal * level
                let (x, y) = ((lens.fx * point.x / point.z + lens.cx).rounded(.down), (lens.fy * point.y / point.z + lens.cy).rounded(.down))
                guard point.z > 0, x >= 0, y >= 0, x < Double(width), y < Double(height) else { continue }
                if FoodList.isFoodArea(Int(classes[Int(y) * width + Int(x)])) { covered += 1 }
            }
            return Double(covered) / Double(placesAcross * placesAcross)
        }
        let cells = best.map { place, held in
            let mean = held.height / Double(held.points)
            return Cell(column: place.column, row: place.row, food: held.food, height: max(0, mean), share: share(of: place, at: mean))
        }
        return HeightGrid(
            cellSize: cellSize, cells: cells.sorted { ($0.row, $0.column) < ($1.row, $1.column) },
            frame: Frame(origin: origin, first: first, second: second, normal: plane.normal)
        )
    }

    /// Steps 4 to 6: for each food, by its class, the sum of height × the area the food covers
    /// over its cells, in cm³. A food whose volume is zero is absent. With `carve`, each column of a food
    /// the oblique mask shows is cut into 2 mm steps from the plane up, the last one partial, and
    /// a step counts by its centre; a food the oblique mask does not show is summed whole.
    public func volumes(carvedBy carve: Carve? = nil) -> [Int: Double] {
        let oblique = carve?.mask.indices ?? []
        let seen = Set(oblique)
        var cubicMillimetres: [Int: Double] = [:]
        for cell in cells {
            var height = cell.height
            if let carve, let frame, seen.contains(UInt8(cell.food)) {
                let foot = frame.origin + frame.first * ((Double(cell.column) + 0.5) * cellSize)
                    + frame.second * ((Double(cell.row) + 0.5) * cellSize)
                height = 0
                var low = 0.0
                while low < cell.height {
                    let high = min(cell.height, low + Self.stepSize)
                    if carve.counts(foot + frame.normal * ((low + high) / 2), classes: oblique) { height += high - low }
                    low += Self.stepSize
                }
            }
            cubicMillimetres[cell.food, default: 0] += height * cell.share * cellSize * cellSize
        }
        return cubicMillimetres.filter { $0.value > 0 }.mapValues { $0 / 1000 }
    }

    /// The pairs of edge-adjacent cells that belong to different foods and differ in height by more than 10 mm.
    public var heightSteps: Int {
        struct Place: Hashable {
            var column: Int
            var row: Int
        }
        let byPlace = Dictionary(uniqueKeysWithValues: cells.map { (Place(column: $0.column, row: $0.row), $0) })
        var steps = 0
        for cell in cells {
            for neighbour in [Place(column: cell.column + 1, row: cell.row), Place(column: cell.column, row: cell.row + 1)] {
                if let other = byPlace[neighbour], other.food != cell.food, abs(other.height - cell.height) > Self.stepHeight {
                    steps += 1
                }
            }
        }
        return steps
    }
}
