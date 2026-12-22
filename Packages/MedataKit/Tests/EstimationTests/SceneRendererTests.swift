import Foundation
import Testing
@testable import Estimation

/// The scene renderer the volume tests measure from: depth and masks that match the geometry they
/// were rendered from (4.4, 4.9).
struct SceneRendererTests {
    /// A small camera whose principal point falls on a pixel's centre.
    static let lens = LensParameters(fx: 72, fy: 72, cx: 48.5, cy: 36.5, size: PixelSize(width: 97, height: 73))

    static func camera(_ pose: CameraPose = Poses.down()) -> SceneCamera {
        SceneCamera(lens: lens, pose: pose)
    }

    @Test func aPlaneSeenStraightDownIsThreeHundredAndFiftyMillimetresAtEveryPixel() {
        let depth = SceneRenderer(scene: Scene(), camera: Self.camera()).depthImage()
        #expect(depth.size == Self.lens.size)
        #expect(depth.lens == Self.lens)
        // Distance along +z, not along the ray: the same over a plane square to the lens.
        #expect(depth.millimetres.allSatisfy { $0 == 350 })
    }

    @Test func aTiltedCameraGivesTheDistancesItsPoseImplies() {
        let depth = SceneRenderer(scene: Scene(), camera: Self.camera(Poses.tilted(20))).depthImage()
        let theta = 20 * Double.pi / 180
        for y in stride(from: 0, to: 73, by: 6) {
            for x in stride(from: 0, to: 97, by: 6) {
                // Turned about its +x axis, a camera 350 mm up meets the table at 350 ÷ (cos θ + y sin θ).
                let ry = (Double(y) + 0.5 - Self.lens.cy) / Self.lens.fy
                let expected = 350 / (cos(theta) + ry * sin(theta))
                #expect(abs(Double(depth.millimetres[y * 97 + x]) - expected) < 1e-3, "(\(x), \(y))")
            }
        }
    }

    @Test(arguments: [
        Solid.Shape.box(width: 40, length: 30, height: 20),
        .hemisphere(radius: 20),
        .cone(radius: 20, height: 25),
    ])
    func aSolidUnderTheLensRendersItsAnalyticDepthAndAMaskOverItsFootprint(shape: Solid.Shape) {
        let scene = Scene(solids: [Solid(shape, classIndex: Scores.rice)])
        let renderer = SceneRenderer(scene: scene, camera: Self.camera())
        let depth = renderer.depthImage()
        let mask = renderer.mask(size: Self.lens.size)
        #expect(mask.scale == 1)
        // The centre pixel looks straight down at the top of the solid.
        #expect(abs(Double(depth.millimetres[36 * 97 + 48]) - (350 - shape.height)) < 1e-3)
        var food = 0
        for y in 0..<73 {
            for x in 0..<97 {
                let ray = SIMD2((Double(x) + 0.5 - 48.5) / 72, (Double(y) + 0.5 - 36.5) / 72)
                let expected = Self.analytic(shape, ray: ray, distance: 350)
                #expect(abs(Double(depth.millimetres[y * 97 + x]) - expected) < 1e-3, "(\(x), \(y))")
                let isFood = mask.classAt(x: x, y: y) == Scores.rice
                // Food exactly where the ray meets the solid, which includes every pixel over its footprint.
                #expect(isFood == (expected < 350), "(\(x), \(y))")
                if shape.covers(ray * 350) { #expect(isFood, "(\(x), \(y))") }
                food += isFood ? 1 : 0
            }
        }
        // About 4 pixels of radius at this lens and distance.
        #expect(food > 40)
    }

    @Test func aMaskAtAnotherSizeCarriesItsScale() {
        let renderer = SceneRenderer(scene: Scene(solids: [Solid(.hemisphere(radius: 20), classIndex: Scores.chicken)]), camera: Self.camera())
        let half = renderer.mask(size: PixelSize(width: 48, height: 36))
        #expect(half.scale == 97.0 / 48.0)
        #expect(half.classAt(x: 24, y: 18) == Scores.chicken)
        #expect(half.classAt(x: 0, y: 0) == FoodList.background)
    }

    @Test func aPlateIsBackgroundAndTheFoodOnItStandsOnItsTop() {
        let scene = Scene(solids: [
            Solid(.cylinder(radius: 40, height: 15)),
            Solid(.box(width: 20, length: 20, height: 10), base: 15, classIndex: Scores.rice),
        ])
        let renderer = SceneRenderer(scene: scene, camera: Self.camera())
        let depth = renderer.depthImage()
        let mask = renderer.mask(size: Self.lens.size)
        #expect(depth.millimetres[36 * 97 + 48] == 325)
        #expect(mask.classAt(x: 48, y: 36) == Scores.rice)
        // 25 mm out from the centre is plate.
        let plate = 36 * 97 + 48 + Int((25.0 / 335 * 72).rounded())
        #expect(abs(depth.millimetres[plate] - 335) < 1e-3)
        #expect(mask.classes[plate] == UInt8(FoodList.background))
    }

    @Test func theDepthOptionsScaleOffsetRemoveLowerAndSpoilReadings() throws {
        let renderer = SceneRenderer(scene: Scene(), camera: Self.camera())
        let image = renderer.depthImage(DepthOptions(scale: 0.5, offset: 4))
        #expect(image.millimetres.allSatisfy { $0 == 179 })

        let size = PixelSize(width: 32, height: 24)
        var options = DepthOptions()
        options.removed = { $0.x < 30 }
        options.lowered = { $0.x > 70 }
        let map = renderer.depthMap(size: size, options)
        #expect(map.lens == Self.lens.scaled(to: size))
        for x in 0..<32 {
            let photoX = (Double(x) + 0.5) * 97 / 32
            let expected: UInt8 = photoX < 30 ? 0 : photoX > 70 ? 1 : 2
            #expect(map.confidence[5 * 32 + x] == expected)
            #expect(map.millimetres[5 * 32 + x].isNaN == (expected == 0))
        }

        let spoilt = renderer.depthMap(size: size, DepthOptions(outliers: Outliers(share: 0.2, seed: 3)))
        let moved = spoilt.millimetres.filter { abs($0 - 350) >= 20 }.count
        #expect(abs(Double(moved) / Double(size.count) - 0.2) < 0.06)
        #expect(spoilt.millimetres.allSatisfy { abs($0 - 350) <= 80 })
        #expect(spoilt.confidence.allSatisfy { $0 == 2 })
    }

    @Test func aCardOnThePlaneIsProjectedToItsCornersAndIsFlatInThePhoto() throws {
        let scene = Scene(card: Card(at: [10, -5]))
        let renderer = SceneRenderer(scene: scene, camera: Self.camera())
        let corners = try #require(renderer.cardCorners)
        // Straight down from 350 mm, a millimetre on the table is 72 ÷ 350 pixels.
        let perMillimetre = 72.0 / 350
        #expect(abs(corners.topLeft.x - (48.5 + (10 - 42.8) * perMillimetre)) < 1e-9)
        #expect(abs(corners.topLeft.y - (36.5 + (-5 - 26.99) * perMillimetre)) < 1e-9)
        #expect(abs(corners.bottomRight.x - (48.5 + (10 + 42.8) * perMillimetre)) < 1e-9)
        #expect(abs(corners.bottomRight.y - (36.5 + (-5 + 26.99) * perMillimetre)) < 1e-9)
        let photo = renderer.grey()
        let inside = photo.pixels[Int(36.5 - 5 * perMillimetre) * 97 + Int(48.5 + 10 * perMillimetre)]
        #expect(inside == GreyPhoto.card)
        // The rest is textured.
        #expect(Set(photo.pixels).count > 20)
    }

    @Test func theSameSceneRendersToEqualBytesTwice() {
        let scene = Scene(
            solids: [Solid(.cone(radius: 20, height: 25), at: [-5, 3], classIndex: Scores.pasta)],
            card: Card(at: [30, 20], angle: 15), textureSeed: 9
        )
        let first = SceneRenderer(scene: scene, camera: Self.camera(Poses.tilted(12)))
        let second = SceneRenderer(scene: scene, camera: Self.camera(Poses.tilted(12)))
        let options = DepthOptions(scale: 1.3, offset: -2, outliers: Outliers(share: 0.1, seed: 5))
        #expect(first.depthImage(options).millimetres.elementsEqual(second.depthImage(options).millimetres) { $0.bitPattern == $1.bitPattern })
        #expect(first.depthMap(size: PixelSize(width: 40, height: 30), options) == second.depthMap(size: PixelSize(width: 40, height: 30), options))
        #expect(first.mask(size: Self.lens.size) == second.mask(size: Self.lens.size))
        #expect(first.grey() == second.grey())
        #expect(first.cardCorners == second.cardCorners)
    }

    /// The distance along +z at which a ray from a camera `distance` above the table, looking straight
    /// down at the solid's centre, meets it, or the table where it misses.
    static func analytic(_ shape: Solid.Shape, ray: SIMD2<Double>, distance d: Double) -> Double {
        let spread = (ray.x * ray.x + ray.y * ray.y).squareRoot()
        switch shape {
        case .box(let width, let length, let height):
            let top = d - height
            return abs(ray.x) * top <= width / 2 && abs(ray.y) * top <= length / 2 ? top : d
        case .hemisphere(let r):
            let a = spread * spread + 1
            let discriminant = d * d - a * (d * d - r * r)
            return discriminant < 0 ? d : (d - discriminant.squareRoot()) / a
        case .cone(let r, let height):
            let z = (d - height) / (1 - height * spread / r)
            return z > 0 && spread * z <= r ? z : d
        case .cylinder:
            fatalError("Not analysed here")
        }
    }
}

extension Solid.Shape {
    var height: Double {
        switch self {
        case .box(_, _, let height), .cone(_, let height), .cylinder(_, let height): height
        case .hemisphere(let radius): radius
        }
    }

    /// Whether a point of the table, in the solid's own axes, lies under it.
    func covers(_ point: SIMD2<Double>) -> Bool {
        switch self {
        case .box(let width, let length, _): abs(point.x) <= width / 2 && abs(point.y) <= length / 2
        case .hemisphere(let radius), .cone(let radius, _), .cylinder(let radius, _): (point * point).sum() <= radius * radius
        }
    }
}
