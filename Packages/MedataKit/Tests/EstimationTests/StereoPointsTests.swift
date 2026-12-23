import Foundation
import Testing
@testable import Estimation

/// `StereoPoints` (estimation design: Points placed from two photos).
struct StereoPointsTests {
    static let size = PixelSize(width: 640, height: 480)

    /// A scene seen from above and from 25° to the side, each from `distance` mm from the same point
    /// of the plane, or with the second camera moved only `move` mm along the line to that place.
    struct Pair {
        var top: SceneRenderer
        var oblique: SceneRenderer
        /// Rendered once: a photo takes a second or two.
        var topImage: GreyImage
        var obliqueImage: GreyImage

        init(solids: [Solid] = [], seed: UInt64 = 1, distance: Double = 350, move: Double? = nil) {
            func camera(tilt: Double) -> SceneCamera { .looking(from: distance, tilt: tilt, size: StereoPointsTests.size, focal: 467) }
            let above = camera(tilt: 0)
            var side = camera(tilt: 25)
            if let move {
                let start = above.pose.worldFromCamera.translation
                side.pose.worldFromCamera.translation = start + (side.pose.worldFromCamera.translation - start).normalised * move
            }
            top = SceneRenderer(solids: solids, camera: above, seed: seed)
            oblique = SceneRenderer(solids: solids, camera: side, seed: seed)
            topImage = GreyImage(size: StereoPointsTests.size, pixels: top.photo())
            obliqueImage = GreyImage(size: StereoPointsTests.size, pixels: oblique.photo())
        }

        /// Every pixel round the food that is background, standing in for the surface pixels.
        var surface: [Int] {
            top.mask().indices.enumerated().filter { Int($0.element) == FoodList.background }.map(\.offset)
        }

        func place(card: CardCorners? = nil, obliqueGeneration: Int = 1) -> [StereoPoints.Point] {
            StereoPoints.place(
                top: top.view(sessionGeneration: 1), image: topImage, oblique: oblique.view(sessionGeneration: obliqueGeneration),
                image: obliqueImage, surface: surface, card: card
            )
        }

        /// Each point's depth ÷ the scene's at its pixel, and the food there.
        func judged(_ points: [StereoPoints.Point]) -> [(point: StereoPoints.Point, ratio: Double, food: Int?)] {
            let truth = top.cast(StereoPointsTests.size)
            return points.map { point in
                let hit = truth[Int(point.pixel.y) * StereoPointsTests.size.width + Int(point.pixel.x)]
                return (point, point.depth / hit.depth, hit.food)
            }
        }

        /// Whether the oblique photo holds the whole patch about a top-down pixel, were it at `depth`.
        /// The top-down camera looks straight down, so a horizontal plane is at one depth in it.
        func showsPatch(at pixel: PixelPoint, depth: Double) -> Bool {
            let between = RigidTransform.between(top.camera.pose, oblique.camera.pose)
            let (lens, reach, size) = (oblique.camera.lens, StereoPoints.patchReach, StereoPointsTests.size)
            return (-reach...reach).allSatisfy { dy in
                (-reach...reach).allSatisfy { dx in
                    let point = between.apply(top.camera.lens.ray(x: pixel.x + Double(dx), y: pixel.y + Double(dy)) * depth)
                    let (x, y) = (lens.fx * point.x / point.z + lens.cx, lens.fy * point.y / point.z + lens.cy)
                    return point.z > 0 && x >= 0.5 && y >= 0.5 && x <= Double(size.width) - 0.5 && y <= Double(size.height) - 0.5
                }
            }
        }

        /// Paints the plane about a top-down pixel flat in the oblique photo, and puts a copy of it
        /// `offset` pixels down the top-down photo, where both photos show it.
        mutating func hide(_ pixel: PixelPoint, copiedDown offset: Int) {
            let (size, reach) = (StereoPointsTests.size, 9)
            let original = topImage
            let (column, row) = (Int(pixel.x), Int(pixel.y))
            for dy in -reach...reach {
                for dx in -reach...reach {
                    topImage.pixels[(row + offset + dy) * size.width + column + dx] = original.pixels[(row + dy) * size.width + column + dx]
                }
            }
            let (lens, toTop) = (top.camera.lens, top.camera.pose.worldFromCamera.inverse())
            for (index, hit) in oblique.cast(size).enumerated() {
                // Where the top-down photo shows what this oblique pixel sees, from the hidden pixel.
                let point = toTop.apply(hit.point)
                let (dx, dy) = (lens.fx * point.x / point.z + lens.cx - pixel.x, lens.fy * point.y / point.z + lens.cy - pixel.y)
                guard abs(dx) <= Double(reach) else { continue }
                if abs(dy) <= Double(reach) {
                    obliqueImage.pixels[index] = 128
                } else if abs(dy - Double(offset)) <= Double(reach) {
                    obliqueImage.pixels[index] = original.value(x: pixel.x + dx, y: pixel.y + dy - Double(offset))
                }
            }
        }
    }

    static let box = Solid(shape: .box(width: 60, depth: 40, height: 30), food: 0)
    static let boxPair = Pair(solids: [box])
    static let planePair = Pair()

    @Test func aTexturedPlaneAndBoxGiveTheTwentyPointsAndTheMedianDepthThatStereoNeeds() throws {
        let judged = Self.boxPair.judged(Self.boxPair.place())
        #expect(judged.count >= StereoPoints.pointsNeeded)
        // Points of the food and of the resting surface (4.21).
        #expect(judged.contains { $0.food != nil })
        #expect(judged.contains { $0.food == nil })
        #expect(abs(try #require(judged.map(\.ratio).median) - 1) <= 0.001)
        // A corner whose own match is out of view can take a false one, which a median does not feel.
        #expect(judged.count { abs($0.ratio - 1) > 0.02 } * 100 <= judged.count)
    }

    @Test func aCornerWhosePatchIsOutOfViewAtSomeDepthsIsPlacedAtItsOwn() {
        let pair = Pair(solids: [Self.box], distance: 500)
        let partly = pair.judged(pair.place()).filter { !pair.showsPatch(at: $0.point.pixel, depth: StereoPoints.nearest) }
        #expect(!partly.isEmpty)
        for (point, ratio, _) in partly { #expect(abs(ratio - 1) <= 0.02, "\(point)") }
    }

    @Test func aCornerWhoseOwnMatchIsHiddenIsNotPlacedAtALookalikeOnItsLine() throws {
        var pair = Self.planePair
        // Near the middle column, where the line of a corner's matches runs straight down the oblique photo.
        let placed: [PixelPoint] = pair.place().map(\.pixel)
        let central = placed.filter { point in point.y > 180 && point.y < 300 }
        let corner: PixelPoint = try #require(central.min { a, b in abs(a.x - 320) < abs(b.x - 320) })
        pair.hide(corner, copiedDown: 24)
        // It is still a corner, and the search from it takes the lookalike.
        let view = pair.top.view(sessionGeneration: 1)
        let (x, y) = (Int(corner.x), Int(corner.y))
        #expect(StereoPoints.corners(in: pair.topImage, view: view, surface: pair.surface, card: nil).contains { $0.x == x && $0.y == y })
        let search = StereoPoints.Search(from: view, pair.topImage, to: pair.oblique.view(sessionGeneration: 1), pair.obliqueImage)
        #expect(abs(try #require(search.depth(x: x, y: y)).depth / 350 - 1) > 0.02)

        #expect(!pair.place().contains { $0.pixel == corner })
    }

    @Test(arguments: [(0.0, false), (49, false), (51, true)])
    func pointsArePlacedOnlyWhereTheCameraMovedFiftyMillimetres(move: Double, isPair: Bool) throws {
        let pair = Pair(solids: [Self.box], move: move)
        let judged = pair.judged(pair.place())
        guard isPair else {
            #expect(judged.isEmpty)
            return
        }
        #expect(judged.count >= StereoPoints.pointsNeeded)
        #expect(abs(try #require(judged.map(\.ratio).median) - 1) <= 0.001)
    }

    @Test func aBlankSceneGivesNoPoints() {
        let pair = Self.planePair
        let blank = GreyImage(size: Self.size, pixels: [UInt8](repeating: 128, count: Self.size.count))
        let points = StereoPoints.place(
            top: pair.top.view(sessionGeneration: 1), image: blank, oblique: pair.oblique.view(sessionGeneration: 1), image: blank,
            surface: pair.surface, card: nil
        )
        #expect(points.isEmpty)
    }

    @Test func framesOfDifferentSessionGenerationsGiveNoPoints() {
        let pair = Self.planePair
        #expect(!pair.place().isEmpty)
        #expect(pair.place(obliqueGeneration: 2).isEmpty)
    }

    @Test func cornersInsideTheCardsAreaGrownByFifteenPerCentAreLeftOut() throws {
        // No card is in the photo, so the plane under the corners given is textured like the rest.
        let pair = Self.planePair
        var withCard = pair.top
        withCard.card = SceneCard(x: 40, z: -30)
        let card = try #require(withCard.cardCorners)
        let grown = card.grown(by: StereoPoints.cardMargin)
        #expect(pair.place().contains { grown.contains($0.pixel) })
        let outside = pair.place(card: card)
        #expect(!outside.isEmpty)
        #expect(!outside.contains { grown.contains($0.pixel) })
        // A corner just outside the card itself, inside the margin, is left out too.
        #expect(pair.place().contains { grown.contains($0.pixel) && !card.contains($0.pixel) })
    }

    @Test func theSameInputGivesByteEqualOutput() throws {
        let pair = Self.boxPair
        let (first, second) = (pair.place(), pair.place())
        #expect(first == second)
        #expect(try StereoPoints.encoded(first) == StereoPoints.encoded(second))
        // The same points encoded again and again are the same bytes: the keys are in one order.
        let bytes = try StereoPoints.encoded(first)
        for _ in 0..<50 { #expect(try StereoPoints.encoded(first) == bytes) }
        #expect(!first.isEmpty)
    }

    @Test func noPointsAreAnEmptyBlobAndPointsComeBackFromTheirs() throws {
        #expect(try StereoPoints.encoded([]) == Data())
        #expect(StereoPoints.decoded(Data()).isEmpty)
        let points = [StereoPoints.Point(pixel: PixelPoint(x: 10.5, y: 20.5), depth: 312.25)]
        #expect(StereoPoints.decoded(try StereoPoints.encoded(points)) == points)
    }

    @Test func aPhotoBecomesGreySixHundredAndFortyPixelsWide() throws {
        // A wider photo is averaged down: each grey pixel is the mean of the pixels it covers.
        let wide = GreyImage(size: PixelSize(width: 1280, height: 4), pixels: (0..<(1280 * 4)).map { UInt8(($0 % 1280) % 2 == 0 ? 100 : 200) })
        let down = wide.resized(toWidth: 640)
        #expect(down.size == PixelSize(width: 640, height: 2))
        #expect(down.pixels.allSatisfy { $0 == 150 })
        // A narrower one is spread, and one already that wide is not touched.
        let narrow = GreyImage(size: PixelSize(width: 320, height: 240), pixels: [UInt8](repeating: 77, count: 320 * 240))
        #expect(narrow.resized(toWidth: 640).size == PixelSize(width: 640, height: 480))
        #expect(narrow.resized(toWidth: 640).pixels.allSatisfy { $0 == 77 })
        let same = Self.planePair.topImage
        #expect(same.resized(toWidth: 640) == same)

        let rgb = [UInt8](repeating: 255, count: 4 * 2 * 3)
        #expect(GreyImage(DecodedPhoto(size: PixelSize(width: 4, height: 2), rgb: rgb)).pixels == [UInt8](repeating: 255, count: 8))
    }

    @Test func prepareRecordsThePointsInTwoViewAndNothingWhenTheSessionsDiffer() async throws {
        let pair = Self.boxPair
        func photo(_ image: GreyImage) throws -> Data {
            try TestPhoto.encode(image.pixels.flatMap { [$0, $0, $0] }, width: Self.size.width, height: Self.size.height, type: "public.png")
        }
        func request(obliqueGeneration: Int) throws -> VolumeRequest {
            var top = pair.top.view(sessionGeneration: 1)
            top.photo = try photo(pair.topImage)
            var oblique = pair.oblique.view(sessionGeneration: obliqueGeneration)
            oblique.photo = try photo(pair.obliqueImage)
            return VolumeRequest(path: .twoView, top: top, oblique: oblique, foods: pair.top.foods, hasDepthSensor: false)
        }
        let step = StandardVolume(models: StubModels(), order: .default)

        let paired = try await step.prepare(try request(obliqueGeneration: 1))
        let points = StereoPoints.decoded(try #require(paired.blobs["stereo"]))
        #expect(points.count >= 20)

        let unpaired = try await step.prepare(try request(obliqueGeneration: 2))
        #expect(unpaired.blobs["stereo"] == Data())

        var oneView = try request(obliqueGeneration: 1)
        oneView.path = .oneView
        oneView.oblique = nil
        #expect(try await step.prepare(oneView).blobs["stereo"] == nil)
    }
}

private extension GreyImage {
    /// Bilinear between pixel centres, inside the image.
    func value(x: Double, y: Double) -> UInt8 {
        let (x0, y0) = (Int(x - 0.5), Int(y - 0.5))
        let (fx, fy) = (x - 0.5 - Double(x0), y - 0.5 - Double(y0))
        func at(_ dx: Int, _ dy: Int) -> Double { Double(pixels[(y0 + dy) * size.width + x0 + dx]) }
        return UInt8(((at(0, 0) * (1 - fx) + at(1, 0) * fx) * (1 - fy) + (at(0, 1) * (1 - fx) + at(1, 1) * fx) * fy).rounded())
    }
}
