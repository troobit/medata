import Foundation
import simd
import Testing
@testable import Estimation

/// Whether depth is usable (4.11, 13.11).
struct DepthUseTests {
    @Test func coverageCountsOnlyFoodPixelsWhoseNearestDepthPixelIsAReading() {
        let renderer = SceneRenderer(scene: Scene(solids: [Solid(.hemisphere(radius: 40), classIndex: Scores.rice)]), camera: .down())
        var options = DepthOptions()
        options.lowered = { $0.x < 440 }
        options.removed = { $0.y < 330 }
        let mask = renderer.mask(size: SceneRenderer.maskSize)
        // At half the mask's size, the depth pixel nearest mask pixel (x, y) is (x / 2, y / 2).
        let depth = renderer.depthMap(size: PixelSize(width: 240, height: 180), options)
        let food = mask.classes.indices.filter { Int(mask.classes[$0]) == Scores.rice }
        let readings = food.count { depth.confidence[($0 / 480 / 2) * 240 + ($0 % 480) / 2] == 2 }
        let anyDistance = food.count { depth.confidence[($0 / 480 / 2) * 240 + ($0 % 480) / 2] > 0 }
        #expect(readings > 0 && readings < anyDistance && anyDistance < food.count)
        #expect(DepthUse.coverage(mask: mask, lens: renderer.camera.lens, depth: depth) == Double(readings) / Double(food.count))
    }

    @Test func depthIsUsableFromThirtyPercentCoverageAndNotJustUnder() {
        #expect(DepthUse.assess(Self.view(readings: 30), hasDepthSensor: true) == (0.30, true))
        #expect(DepthUse.assess(Self.view(readings: 29), hasDepthSensor: true) == (0.29, false))
    }

    @Test func noDepthSensorOrNoDepthMapIsNotUsable() {
        #expect(DepthUse.assess(Self.view(readings: 100), hasDepthSensor: false) == (1, false))
        var view = Self.view(readings: 100)
        view.depth = nil
        #expect(DepthUse.assess(view, hasDepthSensor: true) == (nil, false))
    }

    /// Ten by ten pixels, all food, the first `readings` of them read at the highest confidence and the
    /// rest at confidence 1.
    static func view(readings: Int) -> ViewInput {
        let size = PixelSize(width: 10, height: 10)
        let lens = LensParameters(fx: 10, fy: 10, cx: 5, cy: 5, size: size)
        let depth = DepthMap(
            size: size, lens: lens, millimetres: Array(repeating: 350, count: 100),
            confidence: (0..<100).map { $0 < readings ? 2 : 1 }
        )
        let mask = FoodMask(size: size, scale: 1, classes: Array(repeating: UInt8(Scores.rice), count: 100))
        return ViewInput(photo: Data(), size: size, lens: lens, pose: Poses.down(), depth: depth, mask: mask)
    }
}

/// Finding the resting surface (4.2, 4.3, 4.12, 4.13; Decision 7).
struct RestingSurfaceTests {
    static let dome = Scene(solids: [Solid(.hemisphere(radius: 40), classIndex: Scores.rice)])

    static func find(_ top: ViewInput, card: CardCorners? = nil) -> RestingSurface? {
        RestingSurface.find(top: top, depthUsable: true, reconstruction: nil, card: card)
    }

    @Test func aTiltedPlaneIsRecoveredToATenthOfAMillimetreAndATenthOfADegree() throws {
        let renderer = SceneRenderer(scene: Self.dome, camera: SceneCamera(lens: SceneCamera.standardLens, pose: Poses.tilted(20)))
        let surface = try #require(Self.find(renderer.view()))
        let truth = renderer.cameraPlane()
        #expect(Self.degrees(between: surface.plane.normal, truth.normal) < 0.1)
        #expect(abs(Self.distance(surface.plane) - Self.distance(truth)) < 0.1)
        #expect(surface.kind == .resting)
        #expect(surface.source == .depth)
        #expect(surface.residual < 0.1)
        #expect(surface.facts == SurfaceFacts(kind: .resting, source: "depth", residual: surface.residual))
    }

    @Test func aPlateOnATableGivesThePlateNotTheTable() throws {
        let scene = Scene(solids: [
            Solid(.cylinder(radius: 120, height: 15)),
            Solid(.box(width: 60, length: 60, height: 30), base: 15, classIndex: Scores.rice),
        ])
        let renderer = SceneRenderer(scene: scene, camera: .down())
        let surface = try #require(Self.find(renderer.view()))
        #expect(abs(Self.distance(surface.plane) - 335) < 0.1)
        #expect(Self.degrees(between: surface.plane.normal, renderer.cameraPlane(raised: 15).normal) < 0.1)
        #expect(surface.kind == .resting)
    }

    @Test func fourEmptySectorsOfTheInnerRingFallToTheOuterRing() throws {
        let renderer = SceneRenderer(scene: Self.dome, camera: .down())
        var options = DepthOptions()
        // No readings 3 to 30 mm out from the dome on its left, and a little past its middle.
        options.removed = { point in
            let (dx, dy) = (point.x - 480, point.y - 360)
            let out = (dx * dx + dy * dy).squareRoot() * 350 / 720 - 40
            return dx < 10 && out > 3 && out < 30
        }
        let surface = try #require(Self.find(renderer.view(options)))
        #expect(surface.kind == .surrounding)
        #expect(abs(Self.distance(surface.plane) - 350) < 0.1)
        #expect(surface.facts.kind == .surrounding)
    }

    @Test func neitherRingSufficientFindsNoSurface() {
        let renderer = SceneRenderer(scene: Self.dome, camera: .down())
        var options = DepthOptions()
        options.removed = { point in
            let (dx, dy) = (point.x - 480, point.y - 360)
            return (dx * dx + dy * dy).squareRoot() > 90
        }
        #expect(Self.find(renderer.view(options)) == nil)
        // With depth not usable and no reconstruction there is nothing to find it in.
        #expect(RestingSurface.find(top: renderer.view(), depthUsable: false, reconstruction: nil, card: nil) == nil)
    }

    @Test func aResidualOfTwentyMillimetresPassesAndJustAboveIsUnevenWithUsableDepthOnly() {
        let surface = { (residual: Double) in
            RestingSurface(pixels: [], plane: Plane(point: [0, 0, 350], normal: [0, 0, -1]), kind: .resting, source: .depth, residual: residual)
        }
        #expect(!surface(20).isUneven(depthUsable: true))
        #expect(surface(20.000_001).isUneven(depthUsable: true))
        #expect(!surface(20.000_001).isUneven(depthUsable: false))
    }

    @Test(arguments: [(15.0, false), (25.0, true)])
    func aBumpySurfaceGivesItsResidual(bump: Double, uneven: Bool) throws {
        // Depth at the mask's own size, so that each mask pixel reads one depth pixel.
        let renderer = SceneRenderer(scene: Self.dome, camera: .down())
        var top = renderer.view(depth: SceneRenderer.maskSize)
        var depth = try #require(top.depth)
        for index in depth.millimetres.indices where Int(top.mask.classes[index]) == FoodList.background {
            depth.millimetres[index] += Float((index % 480 + index / 480).isMultiple(of: 2) ? bump : -bump)
        }
        top.depth = depth
        let surface = try #require(Self.find(top))
        #expect(abs(surface.residual - bump) < 0.5)
        #expect(surface.isUneven(depthUsable: true) == uneven)
        #expect(!surface.isUneven(depthUsable: false))
    }

    @Test func outliersOnAFifthOfTheRingMoveThePlaneByLessThanAMillimetre() throws {
        let renderer = SceneRenderer(scene: Self.dome, camera: SceneCamera(lens: SceneCamera.standardLens, pose: Poses.tilted(10)))
        let clean = try #require(Self.find(renderer.view(depth: SceneRenderer.maskSize)))
        let spoilt = try #require(Self.find(renderer.view(depth: SceneRenderer.maskSize, DepthOptions(outliers: Outliers(share: 0.2)))))
        let rays = MaskRays(mask: renderer.mask(size: SceneRenderer.maskSize), lens: renderer.camera.lens)
        let moved = clean.pixels.map { pixel in
            abs(clean.plane.meeting(rays.ray(pixel))!.z - spoilt.plane.meeting(rays.ray(pixel))!.z)
        }
        #expect(moved.max()! < 1)
    }

    @Test func pixelsInsideTheCardAreLeftOutOfTheRings() throws {
        let scene = Scene(solids: [Solid(.hemisphere(radius: 30), classIndex: Scores.rice)], card: Card(at: [75, 0]))
        let renderer = SceneRenderer(scene: scene, camera: .down())
        let card = try #require(renderer.cardCorners)
        let corners = [card.topLeft, card.topRight, card.bottomRight, card.bottomLeft]
        let inCard = { (pixel: Int) in
            RestingSurface.isInside(PixelPoint(x: (Double(pixel % 480) + 0.5) * 2, y: (Double(pixel / 480) + 0.5) * 2), corners)
        }
        let top = renderer.view()
        let without = try #require(Self.find(top))
        #expect(without.pixels.contains(where: inCard))
        let with = try #require(Self.find(top, card: card))
        #expect(!with.pixels.contains(where: inCard))
        #expect(abs(Self.distance(with.plane) - 350) < 0.1)
    }

    @Test func withoutUsableDepthTheSurfaceIsFoundInTheReconstructionAtItsOwnScale() throws {
        let renderer = SceneRenderer(scene: Self.dome, camera: .down())
        let lens = SceneCamera.standardLens.scaled(to: PixelSize(width: 512, height: 384))
        let reconstruction = renderer.depthImage(DepthOptions(scale: 0.6), lens: lens)
        let surface = try #require(RestingSurface.find(top: renderer.view(), depthUsable: false, reconstruction: reconstruction, card: nil))
        #expect(surface.source == .reconstruction)
        #expect(surface.facts.source == "reconstruction")
        #expect(abs(Self.distance(surface.plane) - 210) < 0.1)
    }

    /// The camera's distance from a plane.
    static func distance(_ plane: Plane) -> Double {
        -simd_dot(plane.normal, plane.point)
    }

    static func degrees(between a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        acos(min(1, simd_dot(simd_normalize(a), simd_normalize(b)))) * 180 / .pi
    }
}
