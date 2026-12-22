import Foundation

/// The food pixels of a recent live frame, on a grid of every fourth score in both axes: enough
/// to say whether food is in view and where (1.5, 2.1).
public struct LiveFood: Sendable, Equatable {
    public static let step = 4

    public var size: PixelSize
    /// Row-major: whether the cell's class is part of the food area.
    public var isFood: [Bool]
    /// When the frame was taken.
    public var at: Date

    public init(size: PixelSize, isFood: [Bool], at: Date) {
        precondition(isFood.count == size.count, "one cell per grid position")
        self.size = size
        self.isFood = isFood
        self.at = at
    }

    public init(scores: ClassScores, at: Date) {
        let size = PixelSize(width: (scores.size.width + Self.step - 1) / Self.step, height: (scores.size.height + Self.step - 1) / Self.step)
        var isFood = [Bool](repeating: false, count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                isFood[y * size.width + x] = FoodList.isFoodArea(scores.highestClass(x: x * Self.step, y: y * Self.step))
            }
        }
        self.init(size: size, isFood: isFood, at: at)
    }

    public var hasFood: Bool { isFood.contains(true) }

    /// The food area's centre in the frame's unit square; nothing with no food in view.
    var centre: (x: Double, y: Double)? {
        var (sumX, sumY, count) = (0.0, 0.0, 0.0)
        for index in isFood.indices where isFood[index] {
            sumX += Double(index % size.width) + 0.5
            sumY += Double(index / size.width) + 0.5
            count += 1
        }
        return count > 0 ? (sumX / count / Double(size.width), sumY / count / Double(size.height)) : nil
    }

    /// Whether the cell under a position in the frame's unit square is food.
    func isFood(x: Double, y: Double) -> Bool {
        let column = min(size.width - 1, max(0, Int(x * Double(size.width))))
        let row = min(size.height - 1, max(0, Int(y * Double(size.height))))
        return isFood[row * size.width + column]
    }
}

/// The distance from the camera to the food in view, in millimetres (1.5).
public enum FoodDistance {
    /// Where the frame has depth, the median depth over the food pixels. Otherwise the distance to
    /// the point where the ray through the food area's centre meets the horizontal plane at
    /// `planeHeight`, the world height in millimetres of the plane the camera session estimates.
    /// With no food in view, the same measurement at the frame's centre. Nothing where neither
    /// can be measured.
    public static func measure(food: LiveFood?, depth: DepthMap?, lens: LensParameters, pose: CameraPose, planeHeight: Double?) -> Double? {
        let food = food.flatMap { $0.hasFood ? $0 : nil }
        if let depth, let distance = food.map({ median(of: depth, over: $0) }) ?? centre(of: depth) {
            return distance
        }
        guard let planeHeight else { return nil }
        let centre = food?.centre ?? (0.5, 0.5)
        let ray = lens.ray(x: centre.x * Double(lens.size.width), y: centre.y * Double(lens.size.height))
        let direction = pose.worldFromCamera.rotate(ray)
        let along = (planeHeight - pose.worldFromCamera.translation.y) / direction.y
        return along.isFinite && along > 0 ? along * ray.length : nil
    }

    private static func median(of depth: DepthMap, over food: LiveFood) -> Double? {
        var distances: [Float] = []
        let (width, height) = (depth.size.width, depth.size.height)
        for y in 0..<height {
            for x in 0..<width where food.isFood(x: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height)) {
                let distance = depth.distance(x: x, y: y)
                if distance.isFinite { distances.append(distance) }
            }
        }
        guard !distances.isEmpty else { return nil }
        distances.sort()
        return Double(distances[distances.count / 2])
    }

    private static func centre(of depth: DepthMap) -> Double? {
        let distance = depth.distance(x: depth.size.width / 2, y: depth.size.height / 2)
        return distance.isFinite ? Double(distance) : nil
    }
}

/// Lets something through at most once in each interval.
public struct Throttle: Sendable {
    public let interval: TimeInterval
    private var last: Date?

    public init(interval: TimeInterval) {
        self.interval = interval
    }

    public mutating func pass(at now: Date) -> Bool {
        if let last, now.timeIntervalSince(last) < interval { return false }
        last = now
        return true
    }
}

/// When the live segmenter runs: only when its last run has finished, and at most four times a second (14.1).
public struct LiveRuns: Sendable {
    public static let interval = 0.25

    private var throttle = Throttle(interval: LiveRuns.interval)
    private var running = false

    public init() {}

    /// Whether a run starts now. One that starts is in flight until `finish`.
    public mutating func start(at now: Date) -> Bool {
        guard !running, throttle.pass(at: now) else { return false }
        running = true
        return true
    }

    public mutating func finish() {
        running = false
    }
}

/// How often tilt and distance are published to the level and the telemetry line: 10 times a second at most (1.3, 1.4).
public enum Telemetry {
    public static let interval = 0.1
}
