import Foundation
import Testing
@testable import Estimation

/// `HeightGrid` for one photo (estimation design: From surface to volume, steps 1 to 4 and 7).
struct HeightGridTests {
    /// The scene's plane in its camera's frame, or one `height` mm above it.
    private func plane(_ scene: SceneRenderer, raisedBy height: Double = 0) -> Plane {
        let pose = scene.camera.pose.worldFromCamera
        return Plane(normal: pose.inverse().rotate(World.up), offset: pose.translation.y - height)
    }

    private func grid(_ scene: SceneRenderer, raisedBy height: Double = 0) -> HeightGrid {
        HeightGrid.build(depth: scene.depthImage(), plane: plane(scene, raisedBy: height), mask: scene.mask())
    }

    private func relativeError(_ measured: Double?, _ expected: Double) -> Double {
        abs((measured ?? 0) - expected) / expected
    }

    @Test(arguments: [
        Solid.Shape.hemisphere(radius: 40), .box(width: 60, depth: 40, height: 30), .cone(radius: 40, height: 40),
    ], [250.0, 350, 500])
    func aSolidUnderTheLensGivesItsVolumeToTwoPerCent(shape: Solid.Shape, distance: Double) {
        let solid = Solid(shape: shape, food: 0)
        let volumes = grid(SceneRenderer(solids: [solid], camera: .looking(from: distance))).volumes()
        #expect(relativeError(volumes[0], solid.volume) < 0.02)
        #expect(volumes.count == 1)
    }

    @Test func aBoxTenCentimetresOffTheAxisGivesItsVolumeToEightPerCent() {
        let solid = Solid(shape: .box(width: 60, depth: 40, height: 30), x: 100, food: 0)
        let volumes = grid(SceneRenderer(solids: [solid], camera: .looking(from: 350))).volumes()
        #expect(relativeError(volumes[0], solid.volume) < 0.08)
    }

    private func touching(heights: (Double, Double)) -> SceneRenderer {
        SceneRenderer(
            solids: [
                Solid(shape: .box(width: 40, depth: 40, height: heights.0), x: -20, food: 0),
                Solid(shape: .box(width: 40, depth: 40, height: heights.1), x: 20, food: 1),
            ],
            camera: .looking(from: 350)
        )
    }

    @Test func twoTouchingFoodsShareNoCellAndSumToTheWhole() {
        let scene = touching(heights: (30, 15))
        let grid = grid(scene)
        let places = Set(grid.cells.map { [$0.column, $0.row] })
        #expect(places.count == grid.cells.count)
        let volumes = grid.volumes()
        #expect(relativeError(volumes[0], 48) < 0.03)
        #expect(relativeError(volumes[1], 24) < 0.03)
        #expect(relativeError((volumes[0] ?? 0) + (volumes[1] ?? 0), 72) < 0.02)
    }

    // MARK: Edges

    /// A slab 10 mm high whose food is where `food` says, in mm from the middle of its top; 0.5 mm to a pixel.
    /// `drawn` is its volume as the mask's pixels draw it, which at an angle is not quite the shape's own.
    private func slab(_ food: (_ x: Double, _ y: Double) -> UInt8?) -> (volumes: [Int: Double], drawn: Double) {
        let size = PixelSize(width: 240, height: 180)
        let lens = LensParameters(fx: 700, fy: 700, cx: 120, cy: 90, size: size)
        let classes = (0..<size.count).map { food((Double($0 % 240) - 119.5) / 2, (Double($0 / 240) - 89.5) / 2) ?? UInt8(FoodList.background) }
        let grid = HeightGrid.build(
            depth: DepthImage(size: size, lens: lens, millimetres: [Float](repeating: 350, count: size.count)),
            plane: Plane(normal: Vector3(0, 0, -1), offset: 360), mask: FoodMask(size: size, photo: size, classes: classes)
        )
        return (grid.volumes(), Double(classes.count { $0 != UInt8(FoodList.background) }) * 0.25 * 10 / 1000)
    }

    /// Whether a point is in a rectangle about the middle, turned by `angle` degrees.
    private func isIn(_ width: Double, _ depth: Double, turnedBy angle: Double, _ x: Double, _ y: Double) -> Bool {
        let (sine, cosine) = (sin(angle * .pi / 180), cos(angle * .pi / 180))
        return abs(x * cosine + y * sine) < width / 2 && abs(-x * sine + y * cosine) < depth / 2
    }

    @Test(arguments: [0.0, 17, 45]) func aCellCountsForTheShareTheFoodCovers(angle: Double) {
        // One whose edges run through cells, and one thinner than two cells.
        for (width, depth) in [(31.5, 25.0), (3, 50)] {
            let slab = slab { isIn(width, depth, turnedBy: angle, $0, $1) ? 0 : nil }
            #expect(relativeError(slab.volumes[0], slab.drawn) < 0.03)
        }
    }

    @Test func foodsThatMeetInACellSumToNoMoreThanTheWhole() {
        // A disc 50 mm across in three equal parts, which meet at the middle and along lines at an angle to the cells.
        let slab = slab { x, y in
            (x * x + y * y).squareRoot() < 25 ? UInt8(min(2, (atan2(y, x) + .pi) / (2 * .pi) * 3)) : nil
        }
        #expect(slab.volumes.count == 3)
        for food in 0..<3 { #expect(relativeError(slab.volumes[food], slab.drawn / 3) < 0.03) }
        #expect(relativeError(slab.volumes.values.reduce(0, +), slab.drawn) < 0.01)
    }

    @Test(arguments: [0.0, 20]) func aCylinderAndABoxSeenFromATiltedCameraGiveTheirVolumes(tilt: Double) {
        for shape in [Solid.Shape.cylinder(radius: 30.5, height: 6), .box(width: 61, depth: 43, height: 6)] {
            let solid = Solid(shape: shape, food: 0)
            let volumes = grid(SceneRenderer(solids: [solid], camera: .looking(from: 350, tilt: tilt))).volumes()
            #expect(relativeError(volumes[0], solid.volume) < 0.03)
        }
    }

    /// Eight by eight pixels half a millimetre apart, 10 mm above the plane, every row the same: two by two cells.
    private func strip(_ classes: [UInt8]) -> HeightGrid {
        let size = PixelSize(width: 8, height: 8)
        let lens = LensParameters(fx: 200, fy: 200, cx: 4, cy: 4, size: size)
        return HeightGrid.build(
            depth: DepthImage(size: size, lens: lens, millimetres: [Float](repeating: 100, count: 64)),
            plane: Plane(normal: Vector3(0, 0, -1), offset: 110), mask: FoodMask(size: size, photo: size, classes: (0..<8).flatMap { _ in classes })
        )
    }

    @Test func aCellGoesToTheFoodWithTheMostPointsAndATieToTheLowerNumber() {
        let tie = strip([1, 1, 0, 0, 0, 0, 0, 1])
        #expect(tie.cells.map(\.food) == [0, 0, 0, 0])
        #expect(tie.cells.map(\.column) == [-1, 0, -1, 0])
        #expect(tie.volumes() == [0: 0.16])

        let most = strip([1, 1, 1, 0, 0, 0, 0, 1])
        #expect(most.cells.map(\.food) == [1, 0, 1, 0])
        #expect(most.volumes() == [0: 0.08, 1: 0.08])
    }

    @Test func nothingBelowThePlaneCounts() {
        let solid = Solid(shape: .box(width: 60, depth: 40, height: 30), food: 0)
        let scene = SceneRenderer(solids: [solid], camera: .looking(from: 350))
        // A plane 10 mm up leaves the top 20 mm.
        #expect(relativeError(grid(scene, raisedBy: 10).volumes()[0], 48) < 0.02)

        // A cell whose mean height is negative holds 0, and a food of no volume is absent.
        let sunk = grid(scene, raisedBy: 40)
        #expect(!sunk.cells.isEmpty)
        #expect(sunk.cells.allSatisfy { $0.height == 0 })
        #expect(sunk.volumes().isEmpty)
    }

    @Test func aPlatesOwnHeightIsNotFoodWhenThePlaneIsThePlate() {
        let food = Solid(shape: .hemisphere(radius: 40), base: 15, food: 0)
        let scene = SceneRenderer(solids: [food, Solid(shape: .cylinder(radius: 110, height: 15))], camera: .looking(from: 350))
        #expect(relativeError(grid(scene, raisedBy: 15).volumes()[0], food.volume) < 0.02)
        // From the table, the plate under the food is counted.
        #expect(relativeError(grid(scene).volumes()[0], food.volume) > 0.3)
    }

    @Test func aLiquidIsMeasuredLikeAnyFood() {
        func volume(food: Int) -> Double? {
            let solid = Solid(shape: .box(width: 60, depth: 40, height: 30), food: food)
            return grid(SceneRenderer(solids: [solid], camera: .looking(from: 350))).volumes()[food]
        }
        let milk = FoodList.index(of: "milk") ?? -1
        #expect(FoodList.kind(of: milk) == .liquid)
        #expect(volume(food: milk) != nil)
        #expect(volume(food: milk) == volume(food: 0))
        #expect(volume(food: FoodList.unknownFood) == volume(food: 0))
    }

    @Test func aHeightStepIsAPairOfAdjacentCellsOfDifferentFoodsMoreThanTenMillimetresApart() {
        // The two boxes meet along 40 mm, which is 20 cells.
        #expect(grid(touching(heights: (30, 15))).heightSteps == 20)
        #expect(grid(touching(heights: (30, 25))).heightSteps == 0)
        #expect(grid(touching(heights: (30, 30))).heightSteps == 0)
    }

    private func randomScene(seed: UInt64) -> SceneRenderer {
        var random = SeededRandom(seed: seed)
        let solids = (0..<2).map { food in
            let shape: Solid.Shape = switch random.next() % 3 {
            case 0: .box(width: random.between(20, 60), depth: random.between(20, 60), height: random.between(5, 40))
            case 1: .hemisphere(radius: random.between(15, 40))
            default: .cone(radius: random.between(15, 40), height: random.between(10, 40))
            }
            return Solid(shape: shape, x: random.between(-60, 60), z: random.between(-40, 40), food: food)
        }
        let size = PixelSize(width: 240, height: 180)
        let camera = SceneCamera.looking(from: random.between(300, 450), tilt: random.between(0, 12), size: size, focal: 175)
        return SceneRenderer(solids: solids, camera: camera, seed: seed)
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6] as [UInt64])
    func scalingTheDepthImageItsFactorAndTheCellSizeTogetherMultipliesEveryVolumeByTheCube(seed: UInt64) {
        let scene = randomScene(seed: seed)
        let (mask, plane) = (scene.mask(), plane(scene))
        let base = HeightGrid.build(depth: scene.depthImage(), plane: plane, mask: mask).volumes()
        #expect(!base.isEmpty)
        for k in [2.0, 0.5, 1.7] {
            // The image's own distances multiplied, and the factor that multiplies them: each is the same scene k times the size.
            let image = HeightGrid.build(
                depth: scene.depthImage(DepthOptions(scale: k)), plane: plane.scaled(by: k), mask: mask, cellSize: HeightGrid.cellSize * k
            ).volumes()
            let factor = HeightGrid.build(
                depth: scene.depthImage(), scale: k, plane: plane.scaled(by: k), mask: mask, cellSize: HeightGrid.cellSize * k
            ).volumes()
            #expect(Set(image.keys) == Set(base.keys))
            #expect(Set(factor.keys) == Set(base.keys))
            for (food, volume) in base {
                #expect(relativeError(image[food], volume * k * k * k) < 1e-3)
                #expect(relativeError(factor[food], volume * k * k * k) < 1e-3)
            }
        }
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6] as [UInt64])
    func theSameInputGivesByteEqualVolumes(seed: UInt64) throws {
        let first = grid(randomScene(seed: seed))
        let second = grid(randomScene(seed: seed))
        #expect(first == second)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(first.volumes()) == encoder.encode(second.volumes()))
    }
}
