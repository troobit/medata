import Foundation
import Testing
@testable import Estimation

/// `StereoPoints` (estimation design: Points placed from two photos).
struct StereoPointsTests {
    static let size = PixelSize(width: 640, height: 480)

    /// A scene seen from above and from 25° to the side, 350 mm from the same point of the plane.
    struct Pair {
        var top: SceneRenderer
        var oblique: SceneRenderer
        /// Rendered once: a photo takes a second or two.
        var topImage: GreyImage
        var obliqueImage: GreyImage

        init(solids: [Solid] = [], seed: UInt64 = 1) {
            func camera(tilt: Double) -> SceneCamera { .looking(from: 350, tilt: tilt, size: StereoPointsTests.size, focal: 467) }
            top = SceneRenderer(solids: solids, camera: camera(tilt: 0), seed: seed)
            oblique = SceneRenderer(solids: solids, camera: camera(tilt: 25), seed: seed)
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
    }

    static let box = Solid(shape: .box(width: 60, depth: 40, height: 30), food: 0)
    static let boxPair = Pair(solids: [box])
    static let planePair = Pair()

    @Test func aTexturedPlaneAndBoxGiveAtLeastTwentyPointsEachWithinTwoMillimetresOfItsDepth() {
        let pair = Self.boxPair
        let points = pair.place()
        #expect(points.count >= 20)
        let truth = pair.top.cast(Self.size)
        var (onBox, onPlane) = (0, 0)
        for point in points {
            let hit = truth[Int(point.pixel.y) * Self.size.width + Int(point.pixel.x)]
            #expect(abs(point.depth - hit.depth) <= 2, "\(point) against \(hit.depth)")
            if hit.food == nil { onPlane += 1 } else { onBox += 1 }
        }
        // Points of the food and of the resting surface (4.21).
        #expect(onBox > 0)
        #expect(onPlane > 0)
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
