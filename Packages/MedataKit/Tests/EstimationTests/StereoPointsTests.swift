import Foundation
import Testing
@testable import Estimation

/// Points placed from two photos (4.21; estimation design, Points placed from two photos).
struct StereoPointsTests {
    /// A textured table with a box of rice on it; in `carded`, a card lies beside the box.
    static let box = Scene(solids: [Solid(.box(width: 80, length: 60, height: 30), classIndex: Scores.rice)])
    static let carded = Scene(solids: box.solids, card: Card(at: [0, 75]))

    /// A scene's two photos as the volume step takes them, 25° apart and looking at the same point,
    /// with the capture's surface pixels.
    struct Pair {
        var renderer: SceneRenderer
        var top: ViewInput
        var oblique: ViewInput
        var surface: [Int]

        init(_ scene: Scene) {
            renderer = SceneRenderer(scene: scene, camera: .down())
            let obliqueRenderer = SceneRenderer(scene: scene, camera: .oblique())
            top = renderer.view()
            top.photo = renderer.photo
            oblique = obliqueRenderer.view(depth: nil)
            oblique.photo = obliqueRenderer.photo
            surface = RestingSurface.find(top: top, depthUsable: true, reconstruction: nil, card: renderer.cardCorners)?.pixels ?? []
        }

        func place(card: CardCorners? = nil) throws -> [PlacedPoint] {
            try StereoPoints.place(top: top, oblique: oblique, surface: surface, card: card)
        }

        /// The capture as `StandardVolume` takes it in 2-view.
        var capture: VolumeCapture {
            var capture = VolumeCapture(renderer.scene)
            capture.request.path = .twoView
            capture.request.top = top
            capture.request.oblique = oblique
            capture.request.card = renderer.cardCorners
            return capture
        }
    }

    static let plain = Pair(box)
    static let withCard = Pair(carded)

    @Test func twoViewsOfATexturedPlaneAndBoxPlaceTwentyPointsEachWithinTwoMillimetresOfItsDepth() throws {
        let renderer = Self.plain.renderer
        let points = try Self.plain.place()
        #expect(points.count >= 20)
        var onBox = 0
        for point in points {
            let truth = try #require(renderer.trace(ray: renderer.ray(photo: point.pixel)))
            #expect(abs(point.depth - truth.distance) <= 2, "\(point) is at \(truth.distance) mm")
            if truth.classIndex != nil { onBox += 1 }
        }
        // Points of the food and of the resting surface.
        #expect(onBox > 0 && onBox < points.count)
    }

    @Test func aBlankScenePlacesNone() throws {
        var blank = Self.plain
        let grey = Photos.encoded(width: 960, height: 720) { _, _ in (128, 128, 128) }
        blank.top.photo = grey
        blank.oblique.photo = grey
        #expect(try blank.place().isEmpty)
    }

    @Test func framesFromDifferentSessionsPlaceNoneAndGiveAnEmptyBlob() async throws {
        var parted = Self.plain
        parted.oblique.sessionGeneration = parted.top.sessionGeneration + 1
        #expect(try parted.place().isEmpty)

        let capture = parted.capture
        let output = try await capture.volume().prepare(capture.request)
        let blob = try JSONDecoder().decode(StereoBlob.self, from: try #require(output.blobs["stereo"]))
        #expect(blob.points.isEmpty)
    }

    @Test func cornersInsideTheCardsAreaGrownByFifteenPercentAreLeftOut() throws {
        let corners = try #require(Self.withCard.renderer.cardCorners)
        let grown = corners.grown(by: 0.15)
        let inside = { (points: [PlacedPoint]) in points.filter { RestingSurface.isInside($0.pixel, grown) } }
        // Without the card, its edges against the table give corners that are placed.
        #expect(!inside(try Self.withCard.place()).isEmpty)
        let points = try Self.withCard.place(card: corners)
        #expect(points.count >= 20)
        #expect(inside(points).isEmpty)
    }

    @Test func theSameInputGivesByteEqualOutputAndPrepareRecordsIt() async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first = try encoder.encode(StereoBlob(points: Self.withCard.place(card: Self.withCard.renderer.cardCorners)))
        let second = try encoder.encode(StereoBlob(points: Self.withCard.place(card: Self.withCard.renderer.cardCorners)))
        #expect(first == second)

        let capture = Self.withCard.capture
        let output = try await capture.volume().prepare(capture.request)
        #expect(output.blobs["stereo"] == first)
        #expect(output.blobs.keys.sorted() == ["completion", "reconstruction", "stereo"])
    }
}
