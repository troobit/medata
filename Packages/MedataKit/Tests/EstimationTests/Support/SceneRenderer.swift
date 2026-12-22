import Foundation
import simd
@testable import Estimation

// Rendered scenes for the volume step's tests (estimation design, Testing Strategy): a plane with
// solids of known volume on it, seen through a pinhole camera at a stated pose, in the design's
// convention (millimetres, world +y up, camera +x right, +y down the image, +z forward).

/// What a camera sees: the surface things stand on, the solids on it, and an ID-1 card lying on it.
struct Scene {
    var plane = ScenePlane()
    var solids: [Solid] = []
    var card: Card?
    /// Seeds the photo's texture.
    var textureSeed: UInt64 = 1
}

/// The table, in world millimetres. Its first axis is world +x laid onto it; the second is the first
/// crossed with the normal, so that seen from `Poses.down` the axes run along the image's +x and +y.
struct ScenePlane {
    var point: SIMD3<Double> = .zero
    var normal: SIMD3<Double> = World.up

    var axes: (u: SIMD3<Double>, v: SIMD3<Double>) {
        let n = simd_normalize(normal)
        let x = SIMD3<Double>(1, 0, 0)
        let u = simd_normalize(x - simd_dot(x, n) * n)
        return (u, simd_cross(u, n))
    }
}

/// A solid standing on the plane, or on a plate at `base` millimetres above it.
struct Solid {
    enum Shape {
        case box(width: Double, length: Double, height: Double)
        case hemisphere(radius: Double)
        /// Apex up.
        case cone(radius: Double, height: Double)
        /// A plate, or a glass seen from above.
        case cylinder(radius: Double, height: Double)
    }

    var shape: Shape
    /// Where its centre stands, along the plane's two axes.
    var at: SIMD2<Double>
    var base: Double
    /// The food-list class the mask gives it; nil draws it as background, as a plate is.
    var classIndex: Int?

    init(_ shape: Shape, at: SIMD2<Double> = .zero, base: Double = 0, classIndex: Int? = nil) {
        self.shape = shape
        self.at = at
        self.base = base
        self.classIndex = classIndex
    }

    /// In cubic millimetres.
    var volume: Double {
        switch shape {
        case .box(let width, let length, let height): width * length * height
        case .hemisphere(let r): 2 * .pi * r * r * r / 3
        case .cone(let r, let height): .pi * r * r * height / 3
        case .cylinder(let r, let height): .pi * r * r * height
        }
    }
}

/// An ID-1 card (85.60 × 53.98 mm) lying flat on the plane, its long side along the plane's first
/// axis turned by `angle` degrees.
struct Card {
    static let width = 85.60, height = 53.98

    var at: SIMD2<Double>
    var angle: Double = 0
}

struct SceneCamera {
    var lens: LensParameters
    var pose: CameraPose

    /// A phone's main camera at half its photo size, looking straight down from `distance` mm.
    static func down(from distance: Double = 350) -> SceneCamera {
        SceneCamera(lens: standardLens, pose: Poses.down(at: [0, distance, 0]))
    }

    /// The same camera `degrees` from straight down, looking at the plane's origin from `distance` mm.
    static func oblique(_ degrees: Double = 25, from distance: Double = 350) -> SceneCamera {
        SceneCamera(lens: standardLens, pose: Poses.oblique(degrees, from: distance))
    }

    static let standardLens = LensParameters(fx: 720, fy: 720, cx: 480, cy: 360, size: PixelSize(width: 960, height: 720))
}

/// How a rendered depth image or depth map departs from the scene.
struct DepthOptions {
    /// Every distance is multiplied by this, then `offset` is added.
    var scale = 1.0
    var offset = 0.0
    /// Where, in the photo's pixels, the sensor gives no reading (NaN, confidence 0), and where it
    /// reads at confidence 1. A depth image has no confidence and is NaN over both.
    var removed: ((PixelPoint) -> Bool)?
    var lowered: ((PixelPoint) -> Bool)?
    var outliers: Outliers?
}

/// A share of pixels moved along the ray by a seeded random amount, nearer or farther.
struct Outliers {
    var share: Double
    var offsets: ClosedRange<Double> = 20...80
    var seed: UInt64 = 7
}

/// An 8-bit grey photo, row-major.
struct GreyPhoto: Equatable {
    /// The flat value of a card's face.
    static let card: UInt8 = 240

    var size: PixelSize
    var pixels: [UInt8]
}

/// Ray-traces a scene for one camera.
struct SceneRenderer {
    var scene: Scene
    var camera: SceneCamera

    struct Hit {
        /// Along the camera's +z, in millimetres.
        var distance: Double
        var world: SIMD3<Double>
        var classIndex: Int?
        var onCard: Bool
    }

    /// The depth image at the camera's own size, or at `lens`.
    func depthImage(_ options: DepthOptions = DepthOptions(), lens: LensParameters? = nil) -> DepthImage {
        let lens = lens ?? camera.lens
        let (millimetres, _) = depths(lens: lens, options)
        return DepthImage(size: lens.size, lens: lens, millimetres: millimetres)
    }

    /// The sensor's depth map at `size`, every hit a reading at confidence 2 unless `options` says otherwise.
    func depthMap(size: PixelSize, _ options: DepthOptions = DepthOptions()) -> DepthMap {
        let lens = camera.lens.scaled(to: size)
        let (millimetres, confidence) = depths(lens: lens, options)
        return DepthMap(size: size, lens: lens, millimetres: millimetres, confidence: confidence)
    }

    /// The class under each pixel of a mask at `size`, mapped to the photo by one scale, as the
    /// segmenter's masks are.
    func mask(size: PixelSize) -> FoodMask {
        let scale = Double(camera.lens.size.width) / Double(size.width)
        var classes = [UInt8](repeating: UInt8(FoodList.background), count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let photo = PixelPoint(x: (Double(x) + 0.5) * scale, y: (Double(y) + 0.5) * scale)
                if let food = trace(ray: ray(photo: photo))?.classIndex {
                    classes[y * size.width + x] = UInt8(food)
                }
            }
        }
        return FoodMask(size: size, scale: scale, classes: classes)
    }

    /// The photo in grey at the camera's size or at `size`: a seeded texture fixed to the surfaces,
    /// so two views see the same marks, and the card's face one flat value.
    func grey(size: PixelSize? = nil) -> GreyPhoto {
        let lens = size.map { camera.lens.scaled(to: $0) } ?? camera.lens
        var pixels = [UInt8](repeating: 0, count: lens.size.count)
        for y in 0..<lens.size.height {
            for x in 0..<lens.size.width {
                guard let hit = trace(ray: ray(pixel: x, y, lens: lens)) else { continue }
                pixels[y * lens.size.width + x] = hit.onCard ? GreyPhoto.card : texture(at: hit.world)
            }
        }
        return GreyPhoto(size: lens.size, pixels: pixels)
    }

    /// The card's corners in the photo's pixels, in the order of its long side then its short side.
    var cardCorners: CardCorners? {
        guard let card = scene.card else { return nil }
        let corners = cardCornersOnPlane(card).map(pixel)
        return CardCorners(topLeft: corners[0], topRight: corners[1], bottomRight: corners[2], bottomLeft: corners[3])
    }

    /// The card's corners in the camera's frame, in the order of `cardCorners`.
    var cardCornersInCamera: [SIMD3<Double>] {
        scene.card.map { cardCornersOnPlane($0).map(camera.pose.worldFromCamera.inverse().apply) } ?? []
    }

    /// Where a world point lies in the photo.
    func pixel(of world: SIMD3<Double>) -> PixelPoint {
        let point = camera.pose.worldFromCamera.inverse().apply(world)
        return PixelPoint(x: camera.lens.cx + camera.lens.fx * point.x / point.z, y: camera.lens.cy + camera.lens.fy * point.y / point.z)
    }

    /// The direction through a pixel's centre, as x ÷ z and y ÷ z in the camera's frame.
    func ray(pixel x: Int, _ y: Int, lens: LensParameters) -> SIMD2<Double> {
        SIMD2((Double(x) + 0.5 - lens.cx) / lens.fx, (Double(y) + 0.5 - lens.cy) / lens.fy)
    }

    func ray(photo point: PixelPoint) -> SIMD2<Double> {
        SIMD2((point.x - camera.lens.cx) / camera.lens.fx, (point.y - camera.lens.cy) / camera.lens.fy)
    }

    /// The nearest surface along a ray, if any.
    func trace(ray: SIMD2<Double>) -> Hit? {
        let transform = camera.pose.worldFromCamera
        let origin = transform.translation
        let direction = transform.rotation * SIMD3(ray.x, ray.y, 1)
        let plane = scene.plane
        let (u, v) = plane.axes
        let n = simd_normalize(plane.normal)
        var nearest: (t: Double, classIndex: Int?)?
        let denominator = simd_dot(n, direction)
        if denominator < 0 {
            let t = simd_dot(n, plane.point - origin) / denominator
            if t > 0 { nearest = (t, nil) }
        }
        for solid in scene.solids {
            let centre = plane.point + solid.at.x * u + solid.at.y * v + solid.base * n
            let o = SIMD3(simd_dot(origin - centre, u), simd_dot(origin - centre, v), simd_dot(origin - centre, n))
            let d = SIMD3(simd_dot(direction, u), simd_dot(direction, v), simd_dot(direction, n))
            if let t = Self.intersect(solid.shape, origin: o, direction: d), t < nearest?.t ?? .infinity {
                nearest = (t, solid.classIndex)
            }
        }
        guard let nearest else { return nil }
        let world = origin + nearest.t * direction
        let onCard = nearest.classIndex == nil && scene.card.map { isOnCard(world, $0) } == true
        return Hit(distance: nearest.t, world: world, classIndex: nearest.classIndex, onCard: onCard)
    }

    private func depths(lens: LensParameters, _ options: DepthOptions) -> ([Float], [UInt8]) {
        var random = options.outliers.map { Seeded($0.seed) }
        var millimetres = [Float](repeating: .nan, count: lens.size.count)
        var confidence = [UInt8](repeating: 0, count: lens.size.count)
        for y in 0..<lens.size.height {
            for x in 0..<lens.size.width {
                let index = y * lens.size.width + x
                let ray = ray(pixel: x, y, lens: lens)
                let photo = PixelPoint(x: camera.lens.cx + camera.lens.fx * ray.x, y: camera.lens.cy + camera.lens.fy * ray.y)
                // Drawn for every pixel, hit or not, so the outliers fall in the same places whatever is seen.
                var moved = 0.0
                if let outliers = options.outliers, var generator = random {
                    let chosen = Double.random(in: 0..<1, using: &generator) < outliers.share
                    let amount = Double.random(in: outliers.offsets, using: &generator)
                    let nearer = Bool.random(using: &generator)
                    random = generator
                    if chosen { moved = nearer ? -amount : amount }
                }
                guard let hit = trace(ray: ray), options.removed?(photo) != true else { continue }
                millimetres[index] = Float((hit.distance + moved) * options.scale + options.offset)
                confidence[index] = options.lowered?(photo) == true ? 1 : 2
            }
        }
        return (millimetres, confidence)
    }

    func cardCornersOnPlane(_ card: Card) -> [SIMD3<Double>] {
        let (u, v) = scene.plane.axes
        let angle = card.angle * .pi / 180
        let along = cos(angle) * u + sin(angle) * v
        let across = -sin(angle) * u + cos(angle) * v
        let centre = scene.plane.point + card.at.x * u + card.at.y * v
        let (w, h) = (Card.width / 2, Card.height / 2)
        return [(-w, -h), (w, -h), (w, h), (-w, h)].map { centre + $0.0 * along + $0.1 * across }
    }

    private func isOnCard(_ world: SIMD3<Double>, _ card: Card) -> Bool {
        let (u, v) = scene.plane.axes
        let angle = card.angle * .pi / 180
        let offset = world - (scene.plane.point + card.at.x * u + card.at.y * v)
        let a = simd_dot(offset, cos(angle) * u + sin(angle) * v)
        let b = simd_dot(offset, -sin(angle) * u + cos(angle) * v)
        return abs(a) <= Card.width / 2 && abs(b) <= Card.height / 2
    }

    /// Value noise on a 3 mm lattice, interpolated, in 40 to 215.
    private func texture(at point: SIMD3<Double>) -> UInt8 {
        let cell = point / 3
        let base = SIMD3<Double>(cell.x.rounded(.down), cell.y.rounded(.down), cell.z.rounded(.down))
        let t = cell - base
        var value = 0.0
        for corner in 0..<8 {
            let offset = SIMD3<Double>(Double(corner & 1), Double((corner >> 1) & 1), Double((corner >> 2) & 1))
            let weight = (0..<3).reduce(1.0) { $0 * (offset[$1] == 1 ? t[$1] : 1 - t[$1]) }
            value += weight * lattice(base + offset)
        }
        return UInt8(40 + value * 175)
    }

    private func lattice(_ point: SIMD3<Double>) -> Double {
        var generator = Seeded(
            scene.textureSeed &* 0x9E37_79B9 ^ UInt64(bitPattern: Int64(point.x)) &* 73_856_093
                ^ UInt64(bitPattern: Int64(point.y)) &* 19_349_663 ^ UInt64(bitPattern: Int64(point.z)) &* 83_492_791
        )
        return Double(generator.next() >> 11) / Double(1 << 53)
    }

    /// The nearest positive parameter at which a ray, in the solid's axes (two along its base, the
    /// third its height), meets the solid.
    static func intersect(_ shape: Solid.Shape, origin o: SIMD3<Double>, direction d: SIMD3<Double>) -> Double? {
        switch shape {
        case .box(let width, let length, let height):
            var (enter, leave) = (-Double.infinity, Double.infinity)
            for (axis, low, high) in [(0, -width / 2, width / 2), (1, -length / 2, length / 2), (2, 0.0, height)] {
                if d[axis] == 0 {
                    guard o[axis] >= low, o[axis] <= high else { return nil }
                    continue
                }
                let (a, b) = ((low - o[axis]) / d[axis], (high - o[axis]) / d[axis])
                enter = max(enter, min(a, b))
                leave = min(leave, max(a, b))
            }
            return enter <= leave && enter > 0 ? enter : nil
        case .hemisphere(let r):
            let a = simd_dot(d, d), b = 2 * simd_dot(o, d), c = simd_dot(o, o) - r * r
            let discriminant = b * b - 4 * a * c
            guard discriminant >= 0 else { return nil }
            let t = (-b - discriminant.squareRoot()) / (2 * a)
            return t > 0 && o.z + t * d.z >= 0 ? t : nil
        case .cone(let r, let height):
            let k = r / height
            let rest = height - o.z
            let a = d.x * d.x + d.y * d.y - k * k * d.z * d.z
            let b = 2 * (o.x * d.x + o.y * d.y + k * k * rest * d.z)
            let c = o.x * o.x + o.y * o.y - k * k * rest * rest
            return roots(a, b, c).first { t in t > 0 && (0...height).contains(o.z + t * d.z) }
        case .cylinder(let r, let height):
            var best: Double?
            if d.z != 0 {
                let t = (height - o.z) / d.z
                let (x, y) = (o.x + t * d.x, o.y + t * d.y)
                if t > 0, x * x + y * y <= r * r { best = t }
            }
            let side = roots(d.x * d.x + d.y * d.y, 2 * (o.x * d.x + o.y * d.y), o.x * o.x + o.y * o.y - r * r)
                .first { t in t > 0 && (0...height).contains(o.z + t * d.z) }
            if let side, side < best ?? .infinity { best = side }
            return best
        }
    }

    /// The real roots of a t² + b t + c, smallest first.
    private static func roots(_ a: Double, _ b: Double, _ c: Double) -> [Double] {
        guard a != 0 else { return b == 0 ? [] : [-c / b] }
        let discriminant = b * b - 4 * a * c
        guard discriminant >= 0 else { return [] }
        let root = discriminant.squareRoot()
        return [(-b - root) / (2 * a), (-b + root) / (2 * a)].sorted()
    }
}

extension SceneRenderer {
    /// The segmenter's mask at half the photo's size, and the sensor's depth map at ARKit's.
    static let maskSize = PixelSize(width: 480, height: 360)
    static let depthSize = PixelSize(width: 256, height: 192)

    /// The photo as the volume step takes it. The photo's bytes are empty: `measure` reads none.
    func view(mask maskSize: PixelSize = maskSize, depth depthSize: PixelSize? = depthSize, _ options: DepthOptions = DepthOptions()) -> ViewInput {
        ViewInput(
            photo: Data(), size: camera.lens.size, lens: camera.lens, pose: camera.pose,
            depth: depthSize.map { depthMap(size: $0, options) }, mask: mask(size: maskSize)
        )
    }

    /// The grey photo at the camera's size, encoded as PNG, which the photo decoder reads as it does HEIC.
    var photo: Data {
        let grey = grey()
        return Photos.encoded(width: grey.size.width, height: grey.size.height) { x, y in
            let value = grey.pixels[y * grey.size.width + x]
            return (value, value, value)
        }
    }

    /// The scene's foods, numbered from 1 by food-list index.
    var foods: [VolumeFood] {
        Set(scene.solids.compactMap(\.classIndex)).sorted().enumerated().map { VolumeFood(number: $0.offset + 1, classIndex: $0.element) }
    }

    /// The scene's plane, raised along its normal by `raised` millimetres, in the camera's frame.
    func cameraPlane(raised: Double = 0) -> Plane {
        let cameraFromWorld = camera.pose.worldFromCamera.inverse()
        let normal = simd_normalize(scene.plane.normal)
        var plane = Plane(point: cameraFromWorld.apply(scene.plane.point + raised * normal), normal: cameraFromWorld.rotation * normal)
        if simd_dot(plane.normal, plane.point) > 0 { plane.normal = -plane.normal }
        return plane
    }
}
