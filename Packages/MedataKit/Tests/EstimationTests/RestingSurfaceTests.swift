import Foundation
import Testing
@testable import Estimation

/// `DepthUse` and `RestingSurface` (estimation design: Depth use, The resting surface).
struct RestingSurfaceTests {
    private let half = PixelSize(width: 240, height: 180)

    // MARK: DepthUse

    private func lens(_ size: PixelSize) -> LensParameters {
        LensParameters(fx: 10, fy: 10, cx: Double(size.width) / 2, cy: Double(size.height) / 2, size: size)
    }

    @Test func coverageCountsOnlyFoodPixelsWhoseNearestDepthPixelIsAtTheHighestConfidence() {
        // Four mask pixels to each depth pixel across; the right depth pixel is at confidence 1.
        let background = UInt8(FoodList.background)
        let mask = FoodMask(
            size: PixelSize(width: 4, height: 2), photo: PixelSize(width: 8, height: 4),
            classes: [0, 0, 0, 0, background, background, background, UInt8(FoodList.unknownFood)]
        )
        let size = PixelSize(width: 2, height: 1)
        let depth = DepthMap(size: size, lens: lens(size), millimetres: [300, 300], confidence: [2, 1])
        #expect(DepthUse.coverage(mask: mask, depth: depth) == 0.4)

        let none = DepthMap(size: size, lens: lens(size), millimetres: [.nan, 300], confidence: [2, 0])
        #expect(DepthUse.coverage(mask: mask, depth: none) == 0)
    }

    @Test func depthIsUsableAtThirtyPerCentAndNotJustUnder() {
        let size = PixelSize(width: 10, height: 10)
        let mask = FoodMask(size: size, photo: size, classes: [UInt8](repeating: 0, count: 100))
        func depth(readings: Int) -> DepthMap {
            DepthMap(size: size, lens: lens(size), millimetres: [Float](repeating: 300, count: 100), confidence: (0..<100).map { $0 < readings ? 2 : 1 })
        }
        #expect(DepthUse.coverage(mask: mask, depth: depth(readings: 30)) == 0.30)
        #expect(DepthUse.isUsable(hasDepthSensor: true, mask: mask, depth: depth(readings: 30)))
        #expect(!DepthUse.isUsable(hasDepthSensor: true, mask: mask, depth: depth(readings: 29)))
    }

    @Test func noSensorAndNoDepthMapEachGiveNotUsable() {
        let size = PixelSize(width: 10, height: 10)
        let mask = FoodMask(size: size, photo: size, classes: [UInt8](repeating: 0, count: 100))
        let depth = DepthMap(size: size, lens: lens(size), millimetres: [Float](repeating: 300, count: 100), confidence: [UInt8](repeating: 2, count: 100))
        #expect(DepthUse.isUsable(hasDepthSensor: true, mask: mask, depth: depth))
        #expect(!DepthUse.isUsable(hasDepthSensor: false, mask: mask, depth: depth))
        #expect(!DepthUse.isUsable(hasDepthSensor: true, mask: mask, depth: nil))
    }

    // MARK: RestingSurface

    private func hemisphere(tilt: Double = 0, on base: Double = 0) -> SceneRenderer {
        SceneRenderer(solids: [Solid(shape: .hemisphere(radius: 35), base: base, food: 0)], camera: .looking(from: 350, tilt: tilt))
    }

    private func find(_ scene: SceneRenderer, depth: DepthMap, card: CardCorners? = nil) -> RestingSurface? {
        RestingSurface.find(mask: scene.mask(), lens: scene.camera.lens, in: .depth(depth), card: card)
    }

    /// The scene's plane in its camera's frame.
    private func truePlane(_ scene: SceneRenderer, raisedBy height: Double = 0) -> Plane {
        let pose = scene.camera.pose.worldFromCamera
        return Plane(normal: pose.inverse().rotate(World.up), offset: pose.translation.y - height)
    }

    private func degrees(between a: Vector3, _ b: Vector3) -> Double {
        acos(min(1, a.dot(b))) * 180 / .pi
    }

    @Test func aTiltedPlaneIsRecovered() throws {
        let scene = hemisphere(tilt: 20)
        let surface = try #require(find(scene, depth: scene.depthMap(size: half)))
        let expected = truePlane(scene)
        #expect(abs(surface.plane.offset - expected.offset) < 0.1)
        #expect(degrees(between: surface.plane.normal, expected.normal) < 0.1)
        #expect(surface.facts.kind == .resting)
        #expect(surface.facts.source == "depth")
        #expect(try #require(surface.facts.residual) < 0.1)
        #expect(surface.refusal == nil)
        #expect(surface.pixels == surface.pixels.sorted())
    }

    @Test func aPlateOnATableGivesThePlate() throws {
        var scene = hemisphere(on: 15)
        scene.solids.append(Solid(shape: .cylinder(radius: 110, height: 15)))
        let surface = try #require(find(scene, depth: scene.depthMap(size: half)))
        #expect(surface.facts.kind == .resting)
        #expect(abs(surface.plane.offset - truePlane(scene, raisedBy: 15).offset) < 0.1)
        #expect(degrees(between: surface.plane.normal, Vector3(0, 0, -1)) < 0.1)
    }

    /// Depth pixels less than `radius` from the image's middle, on its left half or on all of it.
    private func near(_ radius: Double, leftOnly: Bool) -> (Int, Int) -> Bool {
        { x, y in
            let (dx, dy) = (Double(x) + 0.5 - 120, Double(y) + 0.5 - 90)
            return (dx * dx + dy * dy).squareRoot() < radius && (!leftOnly || dx < 0)
        }
    }

    @Test func aRingWithFourEmptySectorsFallsToTheOuterRingAndReportsSurrounding() throws {
        // No reading on the left half out past the inner ring, which ends about 62 photo pixels from the middle.
        let scene = hemisphere()
        let depth = scene.depthMap(size: half, DepthOptions(lowConfidence: near(33, leftOnly: true)))
        let rings = RestingSurface.rings(mask: scene.mask(), lens: scene.camera.lens, in: .depth(depth), card: nil)
        #expect(!rings.isSufficient(rings.inner))
        let surface = try #require(find(scene, depth: depth))
        #expect(surface.facts.kind == .surrounding)
        #expect(surface.pixels == rings.outer)
        #expect(abs(surface.plane.offset - 350) < 0.1)
    }

    @Test func neitherRingSufficientGivesNoSurface() {
        // Readings on the food and nowhere round it.
        let scene = hemisphere()
        let all = scene.depthMap(size: half)
        let onlyFood = DepthMap(
            size: half, lens: all.lens, millimetres: all.distances,
            confidence: (0..<half.count).map { near(19, leftOnly: false)($0 % 240, $0 / 240) ? 2 : 1 }
        )
        #expect(DepthUse.coverage(mask: scene.mask(), depth: onlyFood) > 0.9)
        #expect(find(scene, depth: onlyFood) == nil)
    }

    @Test func aResidualOfTwentyMillimetresPassesAndJustAboveIsUnevenWithDepthOnly() {
        #expect(RestingSurface.refusal(residual: 20, source: "depth") == nil)
        #expect(RestingSurface.refusal(residual: 20.nextUp, source: "depth") == .unevenSurface)
        #expect(RestingSurface.refusal(residual: 60, source: "reconstruction") == nil)
    }

    /// The scene's depth with a ripple of `amplitude` mm added off the food.
    private func rippled(_ scene: SceneRenderer, amplitude: Float) -> [Float] {
        let classes = scene.mask(size: half).indices
        return scene.depthImage(size: half).distances.enumerated().map { pixel, distance in
            classes[pixel] == 0 ? distance : distance + amplitude * sin(Float(pixel % 240) * 0.8) * sin(Float(pixel / 240) * 0.8 + 1)
        }
    }

    @Test func anUnevenSurfaceRefusesInDepthAndNotInTheReconstruction() throws {
        let scene = hemisphere()
        let lens = scene.camera.lens.scaled(to: half)
        func map(_ amplitude: Float) -> DepthMap {
            DepthMap(size: half, lens: lens, millimetres: rippled(scene, amplitude: amplitude), confidence: [UInt8](repeating: 2, count: half.count))
        }
        let rough = try #require(find(scene, depth: map(60)))
        #expect(try #require(rough.facts.residual) > 20)
        #expect(rough.refusal == .unevenSurface)

        let gentle = try #require(find(scene, depth: map(20)))
        #expect(try #require(gentle.facts.residual) > 5)
        #expect(try #require(gentle.facts.residual) <= 20)
        #expect(gentle.refusal == nil)

        let image = DepthImage(size: half, lens: lens, millimetres: rippled(scene, amplitude: 60))
        let own = try #require(RestingSurface.find(mask: scene.mask(), lens: scene.camera.lens, in: .reconstruction(image)))
        #expect(try #require(own.facts.residual) > 20)
        #expect(own.refusal == nil)
    }

    @Test func outliersOnAFifthOfTheRingDoNotMoveThePlaneByAMillimetre() throws {
        let scene = SceneRenderer(solids: [Solid(shape: .hemisphere(radius: 35), food: 0)], camera: .looking(from: 350, tilt: 10), seed: 11)
        let size = scene.camera.lens.size
        let surface = try #require(find(scene, depth: scene.depthMap(size: size, DepthOptions(outlierShare: 0.2))))
        let expected = truePlane(scene)
        #expect(abs(surface.plane.offset - expected.offset) < 1)
        #expect(degrees(between: surface.plane.normal, expected.normal) < 0.1)
        // The surface pixels are the same ones: an outlier is still a reading.
        let clean = try #require(find(scene, depth: scene.depthMap(size: size)))
        #expect(surface.pixels == clean.pixels)
    }

    @Test func pixelsInsideTheCardAreLeftOutOfBothRings() throws {
        // The card lies across both rings, to the right of the food.
        let scene = SceneRenderer(solids: [Solid(shape: .hemisphere(radius: 25), food: 0)], card: SceneCard(x: 75), camera: .looking(from: 350))
        let depth = scene.depthMap(size: half)
        let card = try #require(scene.card)
        let hits = scene.cast(scene.camera.lens.size)
        func onCard(_ ring: [Int]) -> Int {
            ring.filter { card.covers(x: hits[$0].point.x, z: hits[$0].point.z) }.count
        }
        let with = RestingSurface.rings(mask: scene.mask(), lens: scene.camera.lens, in: .depth(depth), card: scene.cardCorners)
        let without = RestingSurface.rings(mask: scene.mask(), lens: scene.camera.lens, in: .depth(depth), card: nil)
        #expect(onCard(without.inner) > 100)
        #expect(onCard(without.outer) > 100)
        #expect(onCard(with.inner) == 0)
        #expect(onCard(with.outer) == 0)
        #expect(with.inner.count == without.inner.count - onCard(without.inner))
        #expect(find(scene, depth: depth, card: scene.cardCorners)?.pixels == with.inner)
    }

    @Test func theRingsAreEightToTwentyFiveAndTwentyFiveToSixtyMillimetresFromTheFood() {
        let scene = SceneRenderer(solids: [Solid(shape: .cylinder(radius: 30, height: 1), food: 0)], camera: .looking(from: 350))
        let rings = RestingSurface.rings(mask: scene.mask(), lens: scene.camera.lens, in: .depth(scene.depthMap(size: half)), card: nil)
        let hits = scene.cast(scene.camera.lens.size)
        func reach(_ ring: [Int]) -> (Double, Double) {
            let distances = ring.map { (hits[$0].point.x * hits[$0].point.x + hits[$0].point.z * hits[$0].point.z).squareRoot() - 30 }
            return (distances.min() ?? 0, distances.max() ?? 0)
        }
        let (inner, outer) = (reach(rings.inner), reach(rings.outer))
        #expect(abs(inner.0 - 8) < 1.5 && abs(inner.1 - 25) < 1.5)
        #expect(abs(outer.0 - 25) < 1.5 && abs(outer.1 - 60) < 1.5)
    }

    @Test func withoutUsableDepthTheSurfaceIsFoundInTheReconstructionAtItsOwnScale() throws {
        let scene = hemisphere()
        let reconstruction = scene.depthImage(DepthOptions(scale: 0.8))
        let surface = try #require(RestingSurface.find(mask: scene.mask(), lens: scene.camera.lens, in: .reconstruction(reconstruction)))
        #expect(surface.facts.source == "reconstruction")
        #expect(surface.facts.kind == .resting)
        #expect(abs(surface.plane.offset - 280) < 0.1)
    }

    @Test func eachDepthImageGivesItsOwnPlaneAtTheSurfacePixels() throws {
        let scene = hemisphere()
        let surface = try #require(find(scene, depth: scene.depthMap(size: half)))
        let offset = try #require(surface.plane(through: scene.depthImage(DepthOptions(offset: 5))))
        #expect(abs(offset.offset - 355) < 0.1)
        let scaled = try #require(surface.plane(through: scene.depthImage(DepthOptions(scale: 0.5)), scale: 3))
        #expect(abs(scaled.offset - 525) < 0.1)
        let empty = DepthImage(size: half, lens: scene.camera.lens.scaled(to: half), millimetres: [Float](repeating: .nan, count: half.count))
        #expect(surface.plane(through: empty) == nil)
    }

    @Test func thePlaneFitIsTheSameOnEveryRun() throws {
        var random = SeededRandom(seed: 3)
        let points = (0..<500).map { _ in
            let (x, y) = (random.between(-100, 100), random.between(-100, 100))
            return Vector3(x, y, 300 + 0.1 * x - 0.05 * y + random.between(-2, 2))
        }
        let first = try #require(PlaneFit.fit(points))
        #expect(PlaneFit.fit(points) == first)
        #expect(first.residual > 0.5 && first.residual < 2)
        #expect(PlaneFit.fit(Array(points.prefix(2))) == nil)
    }
}
