import Foundation
import Testing
@testable import Estimation

/// The volume step with two photos (estimation design: Scale, Methods, From surface to volume steps 5 and 6).
struct TwoViewVolumeTests {
    // MARK: CardPose

    /// The scene's plane in its camera's frame.
    private func plane(_ scene: SceneRenderer) -> Plane {
        let pose = scene.camera.pose.worldFromCamera
        return Plane(normal: pose.inverse().rotate(World.up), offset: -pose.inverse().rotate(World.up).dot(pose.inverse().apply(Vector3(0, 0, 0))))
    }

    @Test(arguments: [(250.0, 0.0), (350, 0), (500, 0), (350, 20)])
    func aRenderedCardsPlaneIsRecoveredToAMillimetre(distance: Double, tilt: Double) throws {
        let scene = SceneRenderer(card: SceneCard(x: 20, z: -10, angle: 30), camera: .looking(from: distance, tilt: tilt))
        let corners = try #require(scene.cardCorners)
        let solved = try #require(CardPose.solve(corners, lens: scene.camera.lens, pose: scene.camera.pose))
        let truth = plane(scene)
        #expect(abs(solved.offset - truth.offset) < 1)
        #expect((solved.normal - truth.normal).length < 0.005)
        // Where the card lies, the two planes are a millimetre apart at most.
        let ray = scene.camera.lens.ray(x: 260, y: 170)
        let (found, real) = (try #require(solved.depth(along: ray)), try #require(truth.depth(along: ray)))
        #expect(abs(found - real) < 1)
    }

    /// A rectangle of the given sides on a plane through the scene's origin, tilted `tilt` degrees about the world's x, as the camera sees it.
    private func corners(width: Double, height: Double, tilt: Double = 0, x: Double = 0, camera: SceneCamera) -> CardCorners {
        let turn = RigidTransform.rotation(about: Vector3(1, 0, 0), degrees: tilt)
        let cameraFromWorld = camera.pose.worldFromCamera.inverse()
        return CardCorners(points: [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { sx, sz in
            let point = cameraFromWorld.apply(turn.rotate(Vector3(sx * width / 2, 0, sz * height / 2)) + Vector3(x, 0, 0))
            return PixelPoint(x: camera.lens.fx * point.x / point.z + camera.lens.cx, y: camera.lens.fy * point.y / point.z + camera.lens.cy)
        })
    }

    @Test func aSquareATiltedCardAndOneCutByTheFrameAreRejected() {
        let camera = SceneCamera.looking(from: 350)
        func solved(_ card: CardCorners) -> Plane? { CardPose.solve(card, lens: camera.lens, pose: camera.pose) }
        #expect(solved(corners(width: 85.60, height: 53.98, camera: camera)) != nil)
        // The corners may start at any of the four, and run either way round.
        let card = corners(width: 85.60, height: 53.98, camera: camera).points
        #expect(solved(CardCorners(points: [card[1], card[2], card[3], card[0]])) != nil)
        #expect(solved(CardCorners(points: card.reversed())) != nil)

        // The side ratio: 6 % from an ID-1 card's passes and more does not.
        #expect(solved(corners(width: 70, height: 70, camera: camera)) == nil)
        #expect(solved(corners(width: 85.60 * 1.055, height: 53.98, camera: camera)) != nil)
        #expect(solved(corners(width: 85.60 * 1.065, height: 53.98, camera: camera)) == nil)
        #expect(solved(corners(width: 85.60 * 0.935, height: 53.98, camera: camera)) == nil)

        // The normal: 10° from up at most.
        #expect(solved(corners(width: 85.60, height: 53.98, tilt: 9, camera: camera)) != nil)
        #expect(solved(corners(width: 85.60, height: 53.98, tilt: 11, camera: camera)) == nil)
        #expect(solved(corners(width: 85.60, height: 53.98, tilt: -11, camera: camera)) == nil)

        // A corner within 8 pixels of the photo's edge: the frame is 480 wide, a millimetre to the pixel.
        #expect(solved(corners(width: 85.60, height: 53.98, x: 240 - 42.8 - 9, camera: camera)) != nil)
        #expect(solved(corners(width: 85.60, height: 53.98, x: 240 - 42.8 - 7, camera: camera)) == nil)
        #expect(solved(corners(width: 85.60, height: 53.98, x: -(240 - 42.8 - 7), camera: camera)) == nil)

        #expect(solved(CardCorners(points: Array(card.prefix(3)))) == nil)
    }

    // MARK: scenes with two photos

    /// A reconstruction and a completion handed back as given.
    private struct FixedModels: ModelProvider {
        struct Shape: ReconstructionModel {
            let identity = ModelIdentity(source: .bundled, version: "shape-1")
            let scaleThreshold = 0.5
            let output: Reconstruction

            func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction { output }
        }

        struct Filled: DepthCompletionModel {
            let identity = ModelIdentity(source: .bundled, version: "fill-1")
            let output: DepthImage

            func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage { output }
        }

        var shape: Reconstruction?
        var filled: DepthImage

        func segmenter() throws -> any SegmenterModel { StubSegmenter() }
        func depthCompletion() throws -> (any DepthCompletionModel)? { Filled(output: filled) }
        func reconstruction() throws -> (any ReconstructionModel)? { shape.map { Shape(output: $0) } }
    }

    private let half = PixelSize(width: 240, height: 180)
    private let hemisphere = Solid(shape: .hemisphere(radius: 40), food: 0)

    /// The same solids seen from above and from 25° to the side.
    private func pair(_ solids: [Solid], card: SceneCard? = nil) -> (top: SceneRenderer, oblique: SceneRenderer) {
        (SceneRenderer(solids: solids, card: card, camera: .looking(from: 350)),
         SceneRenderer(solids: solids, card: card, camera: .looking(from: 350, tilt: 25)))
    }

    private func request(_ top: SceneRenderer, _ oblique: SceneRenderer, depth: Bool = false, card: Bool = true) -> VolumeRequest {
        VolumeRequest(
            path: .twoView, top: top.view(depth: depth ? top.depthMap(size: half) : nil, sessionGeneration: 1),
            oblique: oblique.view(sessionGeneration: 1), foods: top.foods, card: card ? top.cardCorners : nil, hasDepthSensor: depth
        )
    }

    /// `count` points at their true depths, spread over the top-down photo.
    private func points(_ scene: SceneRenderer, count: Int) -> [StereoPoints.Point] {
        let size = scene.camera.lens.size
        let hits = scene.cast(size)
        return (0..<count).map { index in
            let (x, y) = (40 + index * 17 % 400, 40 + index * 29 % 280)
            return StereoPoints.Point(pixel: PixelPoint(x: Double(x) + 0.5, y: Double(y) + 0.5), depth: hits[y * size.width + x].depth)
        }
    }

    /// Measures with models that see the top-down scene as it is, the reconstruction shrunk by
    /// `shrink`. The shape models' blobs come from `prepare` on the top-down photo alone, since
    /// the scenes carry no photo to place points from; the `stereo` blob is the points given.
    private func measured(
        _ request: VolumeRequest, top: SceneRenderer, shrink: Double = 1, reliability: Double = 0.9, hasReconstruction: Bool = true,
        points: [StereoPoints.Point] = [], order: EstimateOrder = .default
    ) async throws -> VolumeResult {
        let models = FixedModels(
            shape: hasReconstruction ? Reconstruction(depth: top.depthImage(DepthOptions(scale: shrink)), reliability: reliability) : nil,
            filled: top.depthImage()
        )
        let step = StandardVolume(models: models, order: order)
        var oneView = request
        oneView.path = .oneView
        var output = try await step.prepare(oneView)
        output.blobs["stereo"] = try StereoPoints.encoded(points)
        return step.measure(request, output)
    }

    private func volume(_ result: VolumeResult, _ method: MethodName, food: Int = 1) -> Double? {
        result.methods.first { $0.method == method }?.volumes[food]
    }

    private func near(_ value: Double?, _ expected: Double, within share: Double = 0.03) -> Bool {
        guard let value else { return false }
        return abs(value - expected) <= share * expected
    }

    // MARK: the 2-view rows of the method table

    @Test func cardRecoversAKnownFactorFromAShrunkReconstruction() async throws {
        let (top, oblique) = pair([hemisphere], card: SceneCard(x: 150, z: 60))
        let result = try await measured(request(top, oblique), top: top, shrink: 0.8, reliability: 0.1)
        #expect(result.methods.map(\.method) == [.card, .own])
        #expect(near(volume(result, .card), hemisphere.volume))
        // The reconstruction's own scale is 0.8 of the truth: its volume is 0.8³ of it at most,
        // and less, because a shape of the wrong size is carved in the wrong place.
        #expect((volume(result, .own) ?? .infinity) < hemisphere.volume * 0.512 * 1.03)
        #expect(result.chosen == .card)
        #expect(near(result.scaleAtSurface, 1, within: 1e-2))
        #expect(result.stereoPoints == 0)
    }

    @Test func stereoRecoversAKnownFactorFromTwentyPointsAndIsNotWorkedOutFromNineteen() async throws {
        let (top, oblique) = pair([hemisphere])
        let twenty = try await measured(request(top, oblique), top: top, shrink: 0.8, reliability: 0.1, points: points(top, count: 20))
        #expect(twenty.methods.map(\.method) == [.stereo, .own])
        #expect(near(volume(twenty, .stereo), hemisphere.volume))
        #expect(twenty.chosen == .stereo)
        #expect(twenty.stereoPoints == 20)

        let nineteen = try await measured(request(top, oblique), top: top, shrink: 0.8, reliability: 0.1, points: points(top, count: 19))
        #expect(nineteen.methods.map(\.method) == [.own])
        #expect(nineteen.stereoPoints == 19)
        #expect(nineteen.refusal == .noCard)
        #expect(nineteen.chosen == nil)
    }

    @Test func cardIsWorkedOutExactlyWhenTheCornersPassCardPoseWithOrWithoutDepth() async throws {
        let (top, oblique) = pair([hemisphere], card: SceneCard(x: 150, z: 60))
        let with = try await measured(request(top, oblique, depth: true), top: top)
        #expect(with.methods.map(\.method) == [.depth, .fused, .scaled, .card, .own])
        #expect(with.methods.allSatisfy { $0.mayBeChosen })
        #expect(with.chosen == .depth)
        for method in with.methods { #expect(near(method.volumes[1], hemisphere.volume, within: 0.04)) }

        #expect(try await measured(request(top, oblique), top: top).methods.map(\.method) == [.card, .own])
        #expect(try await measured(request(top, oblique, card: false), top: top).methods.map(\.method) == [.own])

        // Corners that are not an ID-1 card.
        var square = request(top, oblique)
        square.card = CardCorners(points: [(300.0, 200.0), (360, 200), (360, 260), (300, 260)].map { PixelPoint(x: $0.0, y: $0.1) })
        #expect(try await measured(square, top: top).methods.map(\.method) == [.own])

        // In 1-view a card is not used, and no points are counted.
        var oneView = request(top, oblique)
        oneView.path = .oneView
        oneView.oblique = nil
        let single = try await measured(oneView, top: top, points: points(top, count: 30))
        #expect(single.methods.map(\.method) == [.own])
        #expect(single.stereoPoints == nil)
    }

    @Test func everyMethodOfTheTableIsWorkedOutInItsOrderWithDepthACardAndPoints() async throws {
        let (top, oblique) = pair([hemisphere], card: SceneCard(x: 150, z: 60))
        let result = try await measured(request(top, oblique, depth: true), top: top, points: points(top, count: 25))
        #expect(result.methods.map(\.method) == [.depth, .fused, .scaled, .card, .stereo, .own])
        #expect(result.stereoPoints == 25)
        #expect(result.foodNotes.isEmpty)
    }

    @Test func neitherCardNorStereoIsWorkedOutWithNoReconstruction() async throws {
        let (top, oblique) = pair([hemisphere], card: SceneCard(x: 150, z: 60))
        let with = try await measured(request(top, oblique, depth: true), top: top, hasReconstruction: false, points: points(top, count: 25))
        #expect(with.methods.map(\.method) == [.depth, .fused])
        #expect(with.stereoPoints == 25)
        let without = try await measured(request(top, oblique), top: top, hasReconstruction: false, points: points(top, count: 25))
        #expect(without.refusal == .noSurface)
    }

    @Test func noCardIsRefusedInTwoViewWhenNoEntryOfTheOrderMayBeChosen() async throws {
        let (top, oblique) = pair([hemisphere])
        let result = try await measured(request(top, oblique), top: top, reliability: 0.1)
        #expect(result.refusal == .noCard)
        #expect(result.chosen == nil)
        #expect(result.methods == [MethodVolumes(method: .own, volumes: result.methods[0].volumes, mayBeChosen: false)])
        #expect(result.stereoPoints == 0)

        // An order that names only what the capture lacks refuses the same way.
        let order = EstimateOrder(version: "test", paths: [.twoView: PathOrder(entries: [.method(.card), .method(.stereo)])])
        #expect(try await measured(request(top, oblique), top: top, order: order).refusal == .noCard)
    }

    // MARK: the carve

    private let box = Solid(shape: .box(width: 60, depth: 40, height: 30), food: 0)

    private func grid(_ scene: SceneRenderer) -> HeightGrid {
        HeightGrid.build(depth: scene.depthImage(), plane: plane(scene), mask: scene.mask())
    }

    private func carve(_ top: SceneRenderer, _ oblique: SceneRenderer, mask: FoodMask? = nil) -> HeightGrid.Carve {
        var view = oblique.view()
        if let mask { view.mask = mask }
        return HeightGrid.Carve(top: top.view(), oblique: view)
    }

    @Test func aFoodSeenWholeInTheObliquePhotoKeepsItsVolume() throws {
        for solid in [box, hemisphere] {
            let (top, oblique) = pair([solid])
            let whole = try #require(grid(top).volumes()[0])
            let carved = try #require(grid(top).volumes(carvedBy: carve(top, oblique))[0])
            #expect(carved <= whole)
            #expect(carved > whole * 0.97)
        }
    }

    @Test func aBoxWiderThanItsObliqueOutlineLosesThePartOutsideIt() throws {
        let (top, _) = pair([box])
        // The oblique photo shows a box 40 mm wide where the top-down one shows 60.
        let narrow = Solid(shape: .box(width: 40, depth: 40, height: 30), food: 0)
        let (_, oblique) = pair([narrow])
        let carved = try #require(grid(top).volumes(carvedBy: carve(top, oblique))[0])
        // What is left is the 40 mm in the middle, 48 cm³, and what of the rest stands behind it from the oblique camera.
        #expect(carved > 48 * 0.98)
        #expect(carved < 48 * 1.08)

        // With another food beside the narrow box, the part that falls on it is kept.
        let beside = [narrow, Solid(shape: .box(width: 10, depth: 40, height: 30), x: 25, food: 1), Solid(shape: .box(width: 10, depth: 40, height: 30), x: -25, food: 1)]
        let (_, crowded) = pair(beside)
        let kept = grid(top).volumes(carvedBy: carve(top, crowded))
        let keptBox = try #require(kept[0])
        #expect(keptBox > 72 * 0.97)
        // A food only in the oblique mask has no row.
        #expect(kept.keys.sorted() == [0])
    }

    @Test func aPartThatFallsOutsideTheObliqueFrameIsKept() throws {
        let (top, _) = pair([box])
        // An oblique camera aimed 240 mm to the side: its frame's edge runs through the box.
        let oblique = SceneRenderer(solids: [box], camera: .looking(atX: 240, from: 350, tilt: 25))
        // The box is shown as background but for one pixel, so only what is out of the frame counts.
        var classes = [UInt8](repeating: UInt8(FoodList.background), count: oblique.camera.lens.size.count)
        classes[classes.count - 1] = 0
        let size = oblique.camera.lens.size
        let carved = try #require(grid(top).volumes(carvedBy: carve(top, oblique, mask: FoodMask(size: size, photo: size, classes: classes)))[0])
        #expect(carved > 72 * 0.45)
        #expect(carved < 72 * 0.75)
    }

    @Test func aFoodAbsentFromTheObliqueMaskKeepsItsOneViewVolumeAndIsNoted() async throws {
        let rice = Solid(shape: .box(width: 40, depth: 40, height: 20), x: -40, food: 0)
        let beans = Solid(shape: .box(width: 40, depth: 40, height: 20), x: 40, food: 1)
        let (top, _) = pair([rice, beans])
        let (_, oblique) = pair([rice])
        let whole = grid(top).volumes()
        let carved = grid(top).volumes(carvedBy: carve(top, oblique))
        #expect(carved[1] == whole[1])
        let (riceCarved, riceWhole) = (try #require(carved[0]), try #require(whole[0]))
        #expect(riceCarved > riceWhole * 0.97)

        let noted = try await measured(request(top, oblique), top: top)
        #expect(noted.foodNotes == [2: .topDownOnly])
        #expect(near(volume(noted, .own, food: 2), 32, within: 0.06))
        let both = try await measured(request(top, pair([rice, beans]).oblique), top: top)
        #expect(both.foodNotes.isEmpty)

        // The view factor is 1.00 with every food in both photos and 0.75 with a food in the top-down photo only.
        func view(_ result: VolumeResult, oblique: SceneRenderer) -> Double? {
            let size = top.camera.lens.size
            let scores = ClassScores(classes: FoodList.classCount, size: size, photo: size, scores: [Float16](repeating: 0, count: FoodList.classCount * size.count))
            let facts = CaptureFacts(path: .twoView, tiltDeviationTop: 0, tiltDeviationOblique: 0)
            return StandardConfidence().factors(scores: scores, top: top.view().mask, oblique: oblique.view().mask, volume: result, capture: facts)
                .first { $0.name == "view" }?.value
        }
        #expect(view(both, oblique: pair([rice, beans]).oblique) == 1.00)
        #expect(view(noted, oblique: oblique) == 0.75)
    }

    private func randomPair(seed: UInt64) -> (top: SceneRenderer, oblique: SceneRenderer) {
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
        let distance = random.between(300, 450)
        return (
            SceneRenderer(solids: solids, camera: .looking(from: distance, tilt: random.between(0, 8), size: size, focal: 175), seed: seed),
            SceneRenderer(solids: solids, camera: .looking(from: distance, tilt: random.between(15, 40), size: size, focal: 175), seed: seed)
        )
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8] as [UInt64])
    func theCarveNeverIncreasesAVolumeAndNoSpaceIsCountedForTwoFoods(seed: UInt64) {
        let (top, oblique) = randomPair(seed: seed)
        let grid = grid(top)
        let whole = grid.volumes()
        // The oblique photo as it is, and with a random half of its food shown as background.
        var random = SeededRandom(seed: seed)
        let cut = oblique.mask().indices.map { random.unit() < 0.5 ? UInt8(FoodList.background) : $0 }
        let size = oblique.camera.lens.size
        for mask in [oblique.mask(), FoodMask(size: size, photo: size, classes: cut)] {
            let carved = grid.volumes(carvedBy: carve(top, oblique, mask: mask))
            #expect(!whole.isEmpty)
            for (food, volume) in carved {
                #expect(volume <= (whole[food] ?? 0))
            }
            #expect(Set(carved.keys).isSubset(of: Set(whole.keys)))
        }
        // A column belongs to one food.
        #expect(Set(grid.cells.map { [$0.column, $0.row] }).count == grid.cells.count)
    }
}
