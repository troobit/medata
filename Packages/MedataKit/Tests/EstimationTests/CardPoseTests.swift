import Foundation
import simd
import Testing
@testable import Estimation

/// The card's plane from its four corners, and the checks that reject what is not a whole ID-1 card
/// lying flat (4.15; estimation design, Scale).
struct CardPoseTests {
    static func solve(_ renderer: SceneRenderer) throws(CardPose.Rejection) -> CardPose {
        try CardPose.solve(renderer.cardCorners!, lens: renderer.camera.lens, pose: renderer.camera.pose)
    }

    @Test(arguments: [250.0, 350, 500], [0.0, 20])
    func aRenderedCardsPlaneIsRecoveredToOneMillimetre(distance: Double, tilt: Double) throws {
        let scene = Scene(card: Card(at: [10, -5], angle: 30))
        let camera = SceneCamera(lens: SceneCamera.standardLens, pose: Poses.oblique(tilt, looking: [10, 0, -5], from: distance))
        let renderer = SceneRenderer(scene: scene, camera: camera)
        let pose = try Self.solve(renderer)
        for (solved, truth) in zip(pose.corners, renderer.cardCornersInCamera) {
            #expect(simd_distance(solved, truth) <= 1, "\(solved) against \(truth)")
            #expect(abs(pose.plane.height(of: truth)) <= 1)
        }
        #expect(pose.corners.count == 4)
    }

    @Test func aCardWhoseLongSideRunsDownThePhotoIsTheSameCard() throws {
        let renderer = SceneRenderer(scene: Scene(card: Card(at: [0, 0], angle: 90)), camera: .down())
        let pose = try Self.solve(renderer)
        for (solved, truth) in zip(pose.corners, renderer.cardCornersInCamera) {
            #expect(simd_distance(solved, truth) <= 1)
        }
    }

    /// The corners of a rectangle lying on the table, `long` by `short` millimetres, seen from 350 mm.
    static func rectangle(long: Double, short: Double) -> CardCorners {
        let renderer = SceneRenderer(scene: Scene(), camera: .down())
        let corners = [(-long / 2, -short / 2), (long / 2, -short / 2), (long / 2, short / 2), (-long / 2, short / 2)]
            .map { renderer.pixel(of: SIMD3($0.0, 0, $0.1)) }
        return CardCorners(topLeft: corners[0], topRight: corners[1], bottomRight: corners[2], bottomLeft: corners[3])
    }

    @Test(arguments: [(1.0, true), (1.05, true), (0.95, true), (1.07, false), (0.93, false), (85.60 / 53.98, false)])
    func aRectangleIsACardOnlyWithinSixPercentOfTheCardsSideRatio(stretch: Double, isCard: Bool) {
        // A stretch of 85.60 ÷ 53.98 along the short side makes a square.
        let corners = Self.rectangle(long: 85.60, short: 53.98 * stretch)
        let lens = SceneCamera.standardLens
        if isCard {
            #expect(throws: Never.self) { try CardPose.solve(corners, lens: lens, pose: SceneCamera.down().pose) }
        } else {
            #expect(throws: CardPose.Rejection.shape) { try CardPose.solve(corners, lens: lens, pose: SceneCamera.down().pose) }
        }
    }

    @Test(arguments: [(8.0, true), (12, false)])
    func aCardOnASurfaceTiltedMoreThanTenDegreesIsRejected(degrees: Double, isFlat: Bool) {
        let plane = ScenePlane(normal: Poses.rotation(about: [1, 0, 0], degrees: degrees) * World.up)
        let renderer = SceneRenderer(scene: Scene(plane: plane, card: Card(at: [0, 0])), camera: .down())
        if isFlat {
            #expect(throws: Never.self) { try Self.solve(renderer) }
        } else {
            #expect(throws: CardPose.Rejection.tilted) { try Self.solve(renderer) }
        }
    }

    @Test(arguments: [(7.9, false), (8.1, true), (960 - 7.9, false), (960 - 8.1, true)])
    func aCardWithACornerWithinEightPixelsOfThePhotosEdgeIsRejected(edge: Double, isWhole: Bool) {
        // From 350 mm a millimetre on the table is 720 ÷ 350 pixels; the card's corner is placed at `edge`.
        let half = Card.width / 2 * (edge < 480 ? 1 : -1)
        let at = (edge - 480) * 350 / 720 + half
        let renderer = SceneRenderer(scene: Scene(card: Card(at: [at, 0])), camera: .down())
        if isWhole {
            #expect(throws: Never.self) { try Self.solve(renderer) }
        } else {
            #expect(throws: CardPose.Rejection.cut) { try Self.solve(renderer) }
        }
    }
}
