import Foundation
@testable import Estimation

/// A solid of known volume standing on the scene's plane, or `base` mm above it.
struct Solid {
    enum Shape {
        /// `width` along the world's x and `depth` along its z.
        case box(width: Double, depth: Double, height: Double)
        case hemisphere(radius: Double)
        case cone(radius: Double, height: Double)
        case cylinder(radius: Double, height: Double)
    }

    var shape: Shape
    /// Where the centre of its base is, in the world's x and z.
    var x = 0.0
    var z = 0.0
    var base = 0.0
    /// Its class in the mask; nothing is background, as for a plate.
    var food: Int?

    /// In cm³.
    var volume: Double {
        let cubicMillimetres = switch shape {
        case .box(let width, let depth, let height): width * depth * height
        case .hemisphere(let radius): 2 * Double.pi * radius * radius * radius / 3
        case .cone(let radius, let height): Double.pi * radius * radius * height / 3
        case .cylinder(let radius, let height): Double.pi * radius * radius * height
        }
        return cubicMillimetres / 1000
    }

    /// Whether a point of the plane is under the solid.
    func covers(x px: Double, z pz: Double) -> Bool {
        switch shape {
        case .box(let width, let depth, _): abs(px - x) < width / 2 && abs(pz - z) < depth / 2
        case .hemisphere(let radius), .cone(let radius, _), .cylinder(let radius, _): (px - x) * (px - x) + (pz - z) * (pz - z) < radius * radius
        }
    }

    /// How far along a ray, in multiples of `direction`, the ray first meets the solid. `floor` is the plane's height.
    func hit(from origin: Vector3, along direction: Vector3, floor: Double) -> Double? {
        let bottom = floor + base
        let o = origin - Vector3(x, bottom, z)
        let d = direction
        func height(_ t: Double) -> Double { o.y + t * d.y }
        func roots(_ a: Double, _ b: Double, _ c: Double) -> [Double] {
            guard abs(a) > 1e-12 else { return b == 0 ? [] : [-c / b] }
            let discriminant = b * b - 4 * a * c
            guard discriminant >= 0 else { return [] }
            return [(-b - discriminant.squareRoot()) / (2 * a), (-b + discriminant.squareRoot()) / (2 * a)]
        }
        switch shape {
        case .box(let width, let depth, let top):
            var (near, far) = (-Double.infinity, Double.infinity)
            for (start, step, low, high) in [(o.x, d.x, -width / 2, width / 2), (o.y, d.y, 0, top), (o.z, d.z, -depth / 2, depth / 2)] {
                if step == 0 {
                    if start < low || start > high { return nil }
                    continue
                }
                let (a, b) = ((low - start) / step, (high - start) / step)
                near = max(near, min(a, b))
                far = min(far, max(a, b))
            }
            return far >= near && near > 0 ? near : nil
        case .hemisphere(let radius):
            return roots(d.dot(d), 2 * o.dot(d), o.dot(o) - radius * radius).first { $0 > 0 && height($0) >= 0 }
        case .cone(let radius, let top):
            let slope = radius / top
            let oy = o.y - top
            let hits = roots(
                d.x * d.x + d.z * d.z - slope * slope * d.y * d.y, 2 * (o.x * d.x + o.z * d.z - slope * slope * oy * d.y),
                o.x * o.x + o.z * o.z - slope * slope * oy * oy
            )
            return hits.filter { $0 > 0 && height($0) >= 0 && height($0) <= top }.min()
        case .cylinder(let radius, let top):
            var hits = roots(d.x * d.x + d.z * d.z, 2 * (o.x * d.x + o.z * d.z), o.x * o.x + o.z * o.z - radius * radius)
                .prefix(1).filter { $0 > 0 && height($0) >= 0 && height($0) <= top }
            if d.y != 0 {
                let t = (top - o.y) / d.y
                let (px, pz) = (o.x + t * d.x, o.z + t * d.z)
                if t > 0, px * px + pz * pz <= radius * radius { hits.append(t) }
            }
            return hits.min()
        }
    }
}

/// An ID-1 card lying on the plane.
struct SceneCard {
    static let width = 85.60
    static let height = 53.98

    var x = 0.0
    var z = 0.0
    /// Turned about the world's up, in degrees.
    var angle = 0.0

    /// Its four corners on the plane, in order round its outline, as the world's x and z.
    var corners: [(x: Double, z: Double)] {
        let (sine, cosine) = (sin(angle * .pi / 180), cos(angle * .pi / 180))
        return [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { sx, sz in
            let (dx, dz) = (sx * Self.width / 2, sz * Self.height / 2)
            return (x + dx * cosine - dz * sine, z + dx * sine + dz * cosine)
        }
    }

    func covers(x px: Double, z pz: Double) -> Bool {
        let (sine, cosine) = (sin(angle * .pi / 180), cos(angle * .pi / 180))
        let (dx, dz) = (px - x, pz - z)
        return abs(dx * cosine + dz * sine) < Self.width / 2 && abs(-dx * sine + dz * cosine) < Self.height / 2
    }
}

/// A pinhole camera with its lens parameters and its pose, in the design's convention.
struct SceneCamera {
    var lens: LensParameters
    var pose: CameraPose

    /// A camera `distance` mm from a point of the plane (at height 0), along its own +z, tilted
    /// `tilt` degrees from straight down about the world's x. Its +x is the world's.
    static func looking(
        atX x: Double = 0, z: Double = 0, from distance: Double, tilt: Double = 0, size: PixelSize = PixelSize(width: 480, height: 360),
        focal: Double = 350
    ) -> SceneCamera {
        // Straight down: +z is the world's down and the image's down is the world's +z.
        let down = RigidTransform(xAxis: Vector3(1, 0, 0), yAxis: Vector3(0, 0, 1), zAxis: Vector3(0, -1, 0), translation: Vector3(0, 0, 0))
        var pose = RigidTransform.rotation(about: Vector3(1, 0, 0), degrees: tilt) * down
        pose.translation = Vector3(x, 0, z) - pose.zAxis * distance
        return SceneCamera(
            lens: LensParameters(fx: focal, fy: focal, cx: Double(size.width) / 2, cy: Double(size.height) / 2, size: size),
            pose: CameraPose(worldFromCamera: pose)
        )
    }
}

/// What can be done to a rendered depth image, as the volume tests need.
struct DepthOptions {
    /// Every distance is multiplied by this, then `offset` is added.
    var scale = 1.0
    var offset = 0.0
    /// The share of pixels moved 40 to 120 mm nearer or farther, by the scene's seed.
    var outlierShare = 0.0
    /// For a depth map: the pixels with no distance, and those at the lowest confidence.
    var removed: ((_ x: Int, _ y: Int) -> Bool)?
    var lowConfidence: ((_ x: Int, _ y: Int) -> Bool)?
}

/// Renders a scene the volume tests can check against arithmetic: a horizontal plane, solids of
/// known volume on it and an optional card, seen through a pinhole camera.
struct SceneRenderer {
    /// The plane's height in the world.
    var plane = 0.0
    var solids: [Solid] = []
    var card: SceneCard?
    var camera: SceneCamera
    var seed: UInt64 = 1

    struct Hit {
        /// Distance along the camera's +z in mm; `nan` where the ray meets nothing.
        var depth: Double
        var point: Vector3
        var food: Int?
        var onCard = false
    }

    /// What each pixel of an image of `size` sees, at its centre.
    func cast(_ size: PixelSize) -> [Hit] {
        let lens = camera.lens.scaled(to: size)
        let pose = camera.pose.worldFromCamera
        let origin = pose.translation
        var hits: [Hit] = []
        hits.reserveCapacity(size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let direction = pose.rotate(Vector3((Double(x) + 0.5 - lens.cx) / lens.fx, (Double(y) + 0.5 - lens.cy) / lens.fy, 1))
                var hit = Hit(depth: .nan, point: origin, food: nil)
                if direction.y < 0 {
                    hit.depth = (plane - origin.y) / direction.y
                    hit.point = origin + direction * hit.depth
                    hit.onCard = card?.covers(x: hit.point.x, z: hit.point.z) ?? false
                }
                for solid in solids {
                    if let t = solid.hit(from: origin, along: direction, floor: plane), hit.depth.isNaN || t < hit.depth {
                        hit = Hit(depth: t, point: origin + direction * t, food: solid.food)
                    }
                }
                hits.append(hit)
            }
        }
        return hits
    }

    private func distances(_ size: PixelSize, _ options: DepthOptions) -> [Float] {
        var random = SeededRandom(seed: seed)
        return cast(size).map { hit in
            var depth = hit.depth * options.scale + options.offset
            if options.outlierShare > 0, random.unit() < options.outlierShare {
                depth += (random.unit() < 0.5 ? -1 : 1) * (40 + 80 * random.unit())
            }
            return Float(depth)
        }
    }

    func depthImage(size: PixelSize? = nil, _ options: DepthOptions = DepthOptions()) -> DepthImage {
        let size = size ?? camera.lens.size
        return DepthImage(size: size, lens: camera.lens.scaled(to: size), millimetres: distances(size, options))
    }

    /// The sensor's map: every pixel at the highest confidence but those the options name.
    func depthMap(size: PixelSize, _ options: DepthOptions = DepthOptions()) -> DepthMap {
        var millimetres = distances(size, options)
        var confidence = [UInt8](repeating: DepthMap.highestConfidence, count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                if options.removed?(x, y) ?? false { millimetres[y * size.width + x] = .nan }
                if options.lowConfidence?(x, y) ?? false { confidence[y * size.width + x] = 0 }
            }
        }
        return DepthMap(size: size, lens: camera.lens.scaled(to: size), millimetres: millimetres, confidence: confidence)
    }

    func mask(size: PixelSize? = nil) -> FoodMask {
        let size = size ?? camera.lens.size
        return FoodMask(size: size, photo: camera.lens.size, classes: cast(size).map { UInt8($0.food ?? FoodList.background) })
    }

    /// An 8-bit grey photo at the camera's size: a texture fixed to the surfaces, by the scene's
    /// seed, and one flat grey over the card.
    func photo() -> [UInt8] {
        cast(camera.lens.size).map { hit in
            hit.depth.isNaN || hit.onCard ? 128 : UInt8(texture(hit.point).rounded())
        }
    }

    /// The card's corners in photo pixels.
    var cardCorners: CardCorners? {
        guard let card else { return nil }
        let cameraFromWorld = camera.pose.worldFromCamera.inverse()
        return CardCorners(points: card.corners.map { corner in
            let point = cameraFromWorld.apply(Vector3(corner.x, plane, corner.z))
            return PixelPoint(x: camera.lens.fx * point.x / point.z + camera.lens.cx, y: camera.lens.fy * point.y / point.z + camera.lens.cy)
        })
    }

    /// The scene's foods as `FoodFinder` would number them.
    var foods: [VolumeFood] {
        Set(solids.compactMap(\.food)).sorted().enumerated().map { VolumeFood(DetectedFood(number: $0 + 1, index: $1)) }
    }

    /// The top-down view as the volume step receives it; the photo is not an image, because `measure` reads none.
    func view(depth: DepthMap? = nil, maskSize: PixelSize? = nil, sessionGeneration: Int = 0) -> ViewInput {
        ViewInput(
            photo: Data(), size: camera.lens.size, lens: camera.lens, pose: camera.pose, depth: depth, mask: mask(size: maskSize),
            sessionGeneration: sessionGeneration
        )
    }

    /// A 1-view request for the scene.
    func request(depth: DepthMap? = nil, hasDepthSensor: Bool = true, userOrder: [MethodName]? = nil) -> VolumeRequest {
        VolumeRequest(path: .oneView, top: view(depth: depth), foods: foods, card: cardCorners, hasDepthSensor: hasDepthSensor, userOrder: userOrder)
    }

    /// Smooth noise on a 3 mm lattice in the world, 0 to 255.
    private func texture(_ point: Vector3) -> Double {
        let scaled = point / 3
        let base = (scaled.x.rounded(.down), scaled.y.rounded(.down), scaled.z.rounded(.down))
        let (fx, fy, fz) = (scaled.x - base.0, scaled.y - base.1, scaled.z - base.2)
        var value = 0.0
        for (dx, wx) in [(0.0, 1 - fx), (1, fx)] {
            for (dy, wy) in [(0.0, 1 - fy), (1, fy)] {
                for (dz, wz) in [(0.0, 1 - fz), (1, fz)] {
                    var random = SeededRandom(seed: seed)
                    for part in [base.0 + dx, base.1 + dy, base.2 + dz] {
                        random.state ^= UInt64(bitPattern: Int64(part)) &* 0x9E37_79B9_7F4A_7C15
                        _ = random.next()
                    }
                    value += wx * wy * wz * random.unit() * 255
                }
            }
        }
        return value
    }
}

/// SplitMix64: the same seed always gives the same numbers.
struct SeededRandom {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// From 0 up to, not including, 1.
    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    mutating func between(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * unit()
    }
}
