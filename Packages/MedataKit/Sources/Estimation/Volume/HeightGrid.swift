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
    }

    /// The side of a cell in mm.
    public var cellSize: Double
    /// Row by row, each row by column.
    public var cells: [Cell]

    public static let cellSize = 2.0
    /// Adjacent cells of different foods farther apart in height than this are a height step (6.2).
    public static let stepHeight = 10.0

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
        let empty = HeightGrid(cellSize: cellSize, cells: [])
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
        let cells = best.map { place, held in
            Cell(column: place.column, row: place.row, food: held.food, height: max(0, held.height / Double(held.points)))
        }
        return HeightGrid(cellSize: cellSize, cells: cells.sorted { ($0.row, $0.column) < ($1.row, $1.column) })
    }

    /// Step 4: for each food, by its class, the sum of height × the cell's area over its cells,
    /// in cm³. A food whose volume is zero is absent.
    public func volumes() -> [Int: Double] {
        var cubicMillimetres: [Int: Double] = [:]
        for cell in cells {
            cubicMillimetres[cell.food, default: 0] += cell.height * cellSize * cellSize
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
