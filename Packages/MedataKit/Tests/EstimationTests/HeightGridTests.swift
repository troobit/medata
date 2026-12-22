import Foundation
import simd
import Testing
@testable import Estimation

/// The one integrator: volume above a plane on a grid of 2 mm cells (4.2, 4.4, 4.5, 4.7, 4.9; Q45).
struct HeightGridTests {
    /// The depth image on the mask's own grid, so that each mask pixel reads one depth pixel and the
    /// integrator is measured alone.
    static let depthLens = SceneCamera.standardLens.scaled(to: SceneRenderer.maskSize)

    /// Volumes in cm³ by food number, from the scene's true depth and plane.
    static func volumes(_ renderer: SceneRenderer, plane: Plane? = nil) -> [Int: Double] {
        grid(renderer, plane: plane).volumes()
    }

    static func grid(_ renderer: SceneRenderer, plane: Plane? = nil, cellSide: Double = HeightGrid.cellSide, scale: Double = 1) -> HeightGrid {
        HeightGrid.build(
            depth: renderer.depthImage(lens: depthLens), scale: scale, plane: (plane ?? renderer.cameraPlane()).scaled(by: scale),
            mask: renderer.mask(size: SceneRenderer.maskSize), lens: renderer.camera.lens, foods: renderer.foods, cellSide: cellSide
        )
    }

    @Test(arguments: [250.0, 350, 500], [
        Solid.Shape.hemisphere(radius: 40), .box(width: 80, length: 60, height: 40), .cone(radius: 45, height: 40),
    ])
    func aSolidUnderTheLensGivesItsVolumeToTwoPercent(distance: Double, shape: Solid.Shape) throws {
        let solid = Solid(shape, classIndex: Scores.rice)
        let volume = try #require(Self.volumes(SceneRenderer(scene: Scene(solids: [solid]), camera: .down(from: distance)))[1])
        #expect(abs(volume * 1000 / solid.volume - 1) < 0.02, "\(volume) cm³")
    }

    @Test func aBoxTenCentimetresOffTheAxisGivesItsVolumeToEightPercent() throws {
        let solid = Solid(.box(width: 80, length: 60, height: 40), at: [100, 0], classIndex: Scores.rice)
        let volume = try #require(Self.volumes(SceneRenderer(scene: Scene(solids: [solid]), camera: .down()))[1])
        #expect(abs(volume * 1000 / solid.volume - 1) < 0.08, "\(volume) cm³")
    }

    @Test func twoTouchingFoodsShareNoCellAndSumToTheWhole() throws {
        let left = Solid(.box(width: 40, length: 60, height: 40), at: [-20, 0], classIndex: Scores.rice)
        var right = Solid(.box(width: 40, length: 60, height: 40), at: [20, 0], classIndex: Scores.chicken)
        let two = Self.grid(SceneRenderer(scene: Scene(solids: [left, right]), camera: .down()))
        right.classIndex = Scores.rice
        let one = Self.grid(SceneRenderer(scene: Scene(solids: [left, right]), camera: .down()))
        let volumes = two.volumes()
        let whole = try #require(one.volumes()[1])
        #expect(abs(volumes[1, default: 0] + volumes[2, default: 0] - whole) < 1e-9 * whole)
        #expect(abs(whole * 1000 / 192_000 - 1) < 0.02)
        let cellsOf = { (number: Int) in Set(two.cells.filter { $0.number == number }.map { [$0.column, $0.row] }) }
        #expect(cellsOf(1).isDisjoint(with: cellsOf(2)))
        #expect(cellsOf(1).union(cellsOf(2)) == Set(one.cells.map { [$0.column, $0.row] }))
    }

    @Test func aCellGoesToTheFoodWithTheMostPointsAndTiesToTheLowerNumber() {
        // In each quadrant's cell, three pixels of food 2 at 20 mm and one of food 1 at 10 mm.
        let most = Self.quadrants(classes: [Scores.rice, Scores.chicken, Scores.chicken, Scores.chicken], heights: [10, 20, 20, 20])
        #expect(most.volumes() == [2: 4 * 100 * 20 / 1000])
        // Two of each: food 1, at its own mean height.
        let tied = Self.quadrants(classes: [Scores.chicken, Scores.rice, Scores.chicken, Scores.rice], heights: [20, 10, 20, 10])
        #expect(tied.volumes() == [1: 4 * 100 * 10 / 1000])
        #expect(tied.cells.count == 4)
    }

    @Test func nothingBelowThePlaneCounts() {
        // Two cells above the plane and two below.
        let grid = Self.quadrants(classes: [Scores.rice, Scores.rice, Scores.rice, Scores.rice], heights: [10, 10, -10, -10], pattern: .rows)
        #expect(grid.volumes() == [1: 2 * 100 * 10 / 1000])
        #expect(grid.cells.map(\.height).sorted() == [0, 0, 10, 10])
        let sunk = Self.quadrants(classes: [Scores.rice, Scores.rice, Scores.rice, Scores.rice], heights: [-5, -5, -5, -5])
        #expect(sunk.volumes().isEmpty)
    }

    @Test func aPlatesOwnHeightIsNotFoodWhenThePlaneIsThePlate() throws {
        let scene = Scene(solids: [
            Solid(.cylinder(radius: 120, height: 15)),
            Solid(.box(width: 60, length: 60, height: 32), base: 15, classIndex: Scores.rice),
        ])
        let renderer = SceneRenderer(scene: scene, camera: .down())
        let volume = try #require(Self.volumes(renderer, plane: renderer.cameraPlane(raised: 15))[1])
        #expect(abs(volume * 1000 / (60 * 60 * 32) - 1) < 0.02)
    }

    @Test func aLiquidIsMeasuredLikeAnyFoodAndAFlatFoodHasNoVolume() throws {
        let glass = { (classIndex: Int) in Solid(.cylinder(radius: 35, height: 60), classIndex: classIndex) }
        let water = Self.volumes(SceneRenderer(scene: Scene(solids: [glass(Scores.water)]), camera: .down()))
        let rice = Self.volumes(SceneRenderer(scene: Scene(solids: [glass(Scores.rice)]), camera: .down()))
        #expect(water == rice)
        #expect(try #require(water[1]) > 200)
        let flat = Self.quadrants(classes: [Scores.water, Scores.water, Scores.rice, Scores.rice], heights: [0, 0, 12, 12], pattern: .rows)
        // Two cells of 100 mm² at 12 mm.
        #expect(flat.volumes() == [1: 2.4])
    }

    @Test func twoFoodsMeetingAtAStepAboveTenMillimetresCountOnePairARow() {
        let step = { (height: Double) in
            Scene(solids: [
                Solid(.box(width: 40, length: 60, height: 40), at: [-20, 0], classIndex: Scores.rice),
                Solid(.box(width: 40, length: 60, height: height), at: [20, 0], classIndex: Scores.chicken),
            ])
        }
        #expect(Self.grid(SceneRenderer(scene: step(20), camera: .down())).heightSteps == 30)
        #expect(Self.grid(SceneRenderer(scene: step(31), camera: .down())).heightSteps == 0)
    }

    @Test(arguments: 1...6)
    func scalingTheDepthItsPlaneAndTheCellTogetherByKMultipliesEveryVolumeByKCubed(seed: UInt64) {
        var random = Seeded(seed)
        let renderer = Self.randomScene(&random)
        let k = [0.5, 0.73, 1.6, 2][Int(seed) % 4]
        let plain = Self.grid(renderer).volumes()
        let scaled = Self.grid(renderer, cellSide: HeightGrid.cellSide * k, scale: k).volumes()
        #expect(!plain.isEmpty)
        #expect(Set(scaled.keys) == Set(plain.keys))
        for (number, volume) in plain {
            #expect(abs(scaled[number]! / (volume * k * k * k) - 1) < 1e-9, "food \(number)")
        }
    }

    @Test(arguments: 1...4)
    func theSameInputGivesByteEqualVolumes(seed: UInt64) throws {
        var random = Seeded(seed)
        let renderer = Self.randomScene(&random)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(Self.grid(renderer).volumes()) == encoder.encode(Self.grid(renderer).volumes()))
    }

    // MARK: The oblique carve (4.5, 4.6)

    /// A box of rice 80 mm wide, centred under the lens.
    static let wide = SceneRenderer(scene: Scene(solids: [Solid(.box(width: 80, length: 60, height: 30), classIndex: Scores.rice)]), camera: .down())

    /// The scene's oblique photo from 25° as the carve reads it, its mask changed by `change` and,
    /// where `cropped`, its frame cut at the lens centre so that the right half lies outside it. The
    /// oblique camera is turned about its own +x axis, which is the top-down camera's, so a point
    /// right of the top-down lens centre lands right of the oblique one.
    static func outline(_ renderer: SceneRenderer, cropped: Bool = false, _ change: (Int, Int, Int) -> Int = { $2 }) -> ObliqueOutline {
        let camera = SceneCamera.oblique()
        var mask = SceneRenderer(scene: renderer.scene, camera: camera).mask(size: SceneRenderer.maskSize).with(change)
        var lens = camera.lens
        if cropped {
            let half = PixelSize(width: mask.size.width / 2, height: mask.size.height)
            let classes = (0..<half.count).map { mask.classes[($0 / half.width) * mask.size.width + $0 % half.width] }
            mask = FoodMask(size: half, scale: mask.scale, classes: classes)
            lens.size.width /= 2
        }
        return ObliqueOutline(top: renderer.camera.pose, oblique: camera.pose, lens: lens, mask: mask)
    }

    /// Left of the oblique lens centre as it is, right of it `classIndex`.
    static func rightHalf(_ classIndex: Int) -> (Int, Int, Int) -> Int {
        { x, _, food in x >= SceneRenderer.maskSize.width / 2 ? classIndex : food }
    }

    @Test func aBoxWiderThanItsObliqueOutlineLosesExactlyThePartOutsideIt() throws {
        let grid = Self.grid(Self.wide)
        let carved = grid.carved(by: Self.outline(Self.wide, Self.rightHalf(FoodList.background)), foods: Self.wide.foods)
        // Cells are counted from the food's centre, which is on the lens axis: column 0 is the first right of it.
        #expect(carved.cells.filter { $0.column >= 0 }.allSatisfy { $0.height == 0 })
        let whole = try #require(grid.volumes()[1])
        let left = try #require(carved.volumes()[1])
        #expect(abs(left / whole - 0.5) < 0.01, "\(left) of \(whole) cm³")
    }

    @Test func aPartLandingOnAnotherFoodOrOutsideTheObliqueFrameIsKept() {
        let grid = Self.grid(Self.wide)
        let onChicken = grid.carved(by: Self.outline(Self.wide, Self.rightHalf(Scores.chicken)), foods: Self.wide.foods)
        let outside = grid.carved(by: Self.outline(Self.wide, cropped: true), foods: Self.wide.foods)
        let right = { (grid: HeightGrid) in grid.cells.filter { $0.column >= 0 } }
        #expect(!right(grid).isEmpty)
        #expect(right(onChicken) == right(grid))
        #expect(right(outside) == right(grid))
    }

    @Test func aFoodAbsentFromTheObliqueMaskIsNotCarved() {
        let renderer = SceneRenderer(scene: StandardVolumeTests.pair, camera: .down())
        let grid = Self.grid(renderer)
        let unseen = Self.outline(renderer) { _, _, food in food == Scores.chicken ? FoodList.background : food }
        let carved = grid.carved(by: unseen, foods: renderer.foods)
        #expect(carved.cells.filter { $0.number == 2 } == grid.cells.filter { $0.number == 2 })
        #expect(carved.volumes()[1]! < grid.volumes()[1]!)
    }

    @Test(arguments: 1...8)
    func theCarveNeverIncreasesAVolumeAndCountsNoSpaceForTwoFoods(seed: UInt64) {
        var random = Seeded(seed)
        let renderer = Self.randomScene(&random)
        let tilt = Double.random(in: 10...40, using: &random)
        let camera = SceneCamera(lens: SceneCamera.standardLens, pose: Poses.oblique(tilt, from: Double.random(in: 250...500, using: &random)))
        let mask = SceneRenderer(scene: renderer.scene, camera: camera).mask(size: SceneRenderer.maskSize)
        let outline = ObliqueOutline(top: renderer.camera.pose, oblique: camera.pose, lens: camera.lens, mask: mask)
        let grid = Self.grid(renderer)
        let carved = grid.carved(by: outline, foods: renderer.foods)
        let (before, after) = (grid.volumes(), carved.volumes())
        #expect(Set(after.keys).isSubset(of: Set(before.keys)))
        for (number, volume) in after {
            #expect(volume <= before[number]!, "food \(number)")
        }
        // Each cell keeps its one food, and no cell appears twice.
        #expect(carved.cells.map { [$0.column, $0.row, $0.number] } == grid.cells.map { [$0.column, $0.row, $0.number] })
        #expect(Set(carved.cells.map { [$0.column, $0.row] }).count == carved.cells.count)
    }

    /// One to three solids of random shape, size, place and food, seen from 25 to 50 cm at up to 15°.
    static func randomScene(_ random: inout Seeded) -> SceneRenderer {
        let foods = [Scores.rice, Scores.pasta, Scores.chicken, Scores.water]
        var solids: [Solid] = []
        for _ in 0..<Int.random(in: 1...3, using: &random) {
            let sizes = (0..<3).map { _ in Double.random(in: 15...40, using: &random) }
            let shape: Solid.Shape = switch Int.random(in: 0..<3, using: &random) {
            case 0: .box(width: sizes[0], length: sizes[1], height: sizes[2])
            case 1: .hemisphere(radius: sizes[0])
            default: .cone(radius: sizes[0], height: sizes[1])
            }
            let at = SIMD2(Double.random(in: -60...60, using: &random), Double.random(in: -40...40, using: &random))
            solids.append(Solid(shape, at: at, classIndex: foods.randomElement(using: &random)!))
        }
        let pose = Poses.tilted(Double.random(in: 0...15, using: &random), at: [0, Double.random(in: 250...500, using: &random), 0])
        return SceneRenderer(scene: Scene(solids: solids), camera: SceneCamera(lens: SceneCamera.standardLens, pose: pose))
    }

    enum Pattern {
        /// The four pixels of each quadrant in row-major order take the four classes and heights.
        case cells
        /// The top two rows take the first two classes and heights, the bottom two the last two.
        case rows
    }

    /// Four by four pixels, a millimetre each at 350 mm, over a plane square to the lens at 350 mm,
    /// in cells of 10 mm, so each quadrant's four pixels fall in one cell.
    static func quadrants(classes: [Int], heights: [Double], pattern: Pattern = .cells) -> HeightGrid {
        let size = PixelSize(width: 4, height: 4)
        let lens = LensParameters(fx: 350, fy: 350, cx: 2, cy: 2, size: size)
        var mask = [UInt8](repeating: 0, count: 16)
        var depth = [Float](repeating: 350, count: 16)
        for y in 0..<4 {
            for x in 0..<4 {
                let slot = switch pattern {
                case .cells: (y % 2) * 2 + x % 2
                case .rows: (y / 2) * 2 + x % 2
                }
                mask[y * 4 + x] = UInt8(classes[slot])
                depth[y * 4 + x] = Float(350 - heights[slot])
            }
        }
        let foods = Set(classes).sorted().enumerated().map { VolumeFood(number: $0.offset + 1, classIndex: $0.element) }
        return HeightGrid.build(
            depth: DepthImage(size: size, lens: lens, millimetres: depth), plane: Plane(point: [0, 0, 350], normal: [0, 0, -1]),
            mask: FoodMask(size: size, scale: 1, classes: mask), lens: lens, foods: foods, cellSide: 10
        )
    }
}
