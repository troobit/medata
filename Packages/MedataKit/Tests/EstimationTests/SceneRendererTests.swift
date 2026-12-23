import Foundation
import Testing
@testable import Estimation

/// The scene renderer the volume tests stand on: its depths and masks are checked against arithmetic.
struct SceneRendererTests {
    private let size = PixelSize(width: 480, height: 360)

    @Test func aPlaneSeenStraightDownIsAtItsDistanceAtEveryPixel() {
        let scene = SceneRenderer(camera: .looking(from: 350))
        let image = scene.depthImage()
        #expect(image.size == size)
        #expect(image.lens == scene.camera.lens)
        // Depth is distance along +z, so a plane square to the lens is at one depth everywhere.
        #expect(image.distances.allSatisfy { abs($0 - 350) < 1e-3 })
        #expect(Tilt.degrees(scene.camera.pose) < 1e-9)
    }

    @Test func aTiltedCameraGivesTheDistancesItsPoseImplies() {
        let scene = SceneRenderer(camera: .looking(from: 350, tilt: 25))
        #expect(abs(Tilt.degrees(scene.camera.pose) - 25) < 1e-9)
        let distances = scene.depthImage().distances
        let (sine, cosine) = (sin(25 * Double.pi / 180), cos(25 * Double.pi / 180))
        for y in [0, 90, 179, 180, 300, 359] {
            // The camera is 350 · cos 25° above the plane; a ray b down the image falls cos 25° + b · sin 25° for each mm along +z.
            let b = (Double(y) + 0.5 - 180) / 350
            let expected = 350 * cosine / (cosine + b * sine)
            for x in [0, 240, 479] {
                #expect(abs(Double(distances[y * 480 + x]) - expected) < 1e-2)
            }
        }
    }

    @Test(arguments: [
        Solid.Shape.box(width: 60, depth: 40, height: 30), .hemisphere(radius: 40), .cone(radius: 40, height: 40),
        .cylinder(radius: 40, height: 20),
    ])
    func aSolidRendersTheDepthOfItsSurfaceAndAMaskOverItsFootprint(shape: Solid.Shape) {
        let solid = Solid(shape: shape, food: 0)
        let scene = SceneRenderer(solids: [solid], camera: .looking(from: 350))
        let distances = scene.depthImage().distances
        let classes = scene.mask().indices
        let pose = scene.camera.pose.worldFromCamera
        var (onSolid, onPlane) = (0, 0)
        for y in 0..<360 {
            for x in 0..<480 {
                let ray = scene.camera.lens.ray(x: Double(x) + 0.5, y: Double(y) + 0.5)
                let point = pose.apply(ray * Double(distances[y * 480 + x]))
                let radial = (point.x * point.x + point.z * point.z).squareRoot()
                let floor = pose.apply(ray * 350)
                if classes[y * 480 + x] == 0 {
                    onSolid += 1
                    // The point seen lies on the solid's own surface.
                    let miss = switch shape {
                    case .box(_, _, let height): point.y - height
                    case .hemisphere(let radius): (radial * radial + point.y * point.y).squareRoot() - radius
                    case .cone(let radius, let height): radial - radius * (height - point.y) / height
                    case .cylinder(_, let height): point.y - height
                    }
                    #expect(abs(miss) < 1e-2)
                } else {
                    onPlane += 1
                    #expect(classes[y * 480 + x] == UInt8(FoodList.background))
                    #expect(abs(point.y) < 1e-2)
                    // The mask covers the footprint: no pixel that looks at the plane under the solid is background.
                    #expect(!solid.covers(x: floor.x, z: floor.z))
                }
            }
        }
        // The middle of the image looks at the top of the solid.
        let centre = Double(distances[180 * 480 + 240])
        let top = switch shape {
        case .box(_, _, let height), .cone(_, let height), .cylinder(_, let height): height
        case .hemisphere(let radius): radius
        }
        // Half a pixel off the axis, which costs a cone most.
        #expect(abs(centre - (350 - top)) < 1)
        #expect(onSolid > 2000)
        #expect(onPlane > 100_000)
    }

    @Test func theNearerSolidIsTheOneSeen() {
        // A hemisphere on a plate: the plate is background, the hemisphere food, both above the plane.
        let scene = SceneRenderer(
            solids: [Solid(shape: .cylinder(radius: 100, height: 15)), Solid(shape: .hemisphere(radius: 30), base: 15, food: 3)],
            camera: .looking(from: 350)
        )
        let distances = scene.depthImage().distances
        #expect(abs(distances[180 * 480 + 240] - 305) < 0.6)
        #expect(abs(distances[180 * 480 + 240 + 60] - 335) < 1e-3)
        #expect(abs(distances[180 * 480 + 240 + 200] - 350) < 1e-3)
        #expect(scene.foods == [VolumeFood(number: 1, index: 3, kind: .solid)])
    }

    @Test func theSameSceneRendersToEqualBytesTwice() {
        func scene() -> SceneRenderer {
            SceneRenderer(
                solids: [Solid(shape: .cone(radius: 30, height: 25), x: 10, z: -5, food: 2)], card: SceneCard(x: 90, z: 40, angle: 20),
                camera: .looking(from: 300, tilt: 10), seed: 7
            )
        }
        let options = DepthOptions(scale: 0.9, offset: 3, outlierShare: 0.1)
        let small = PixelSize(width: 64, height: 48)
        #expect(scene().depthImage(options).millimetres == scene().depthImage(options).millimetres)
        #expect(scene().depthMap(size: small, options) == scene().depthMap(size: small, options))
        #expect(scene().mask().classes == scene().mask().classes)
        #expect(scene().photo() == scene().photo())
        #expect(Set(scene().photo()).count > 50)
    }

    @Test func theDepthOptionsScaleOffsetRemoveAndDisturb() {
        let scene = SceneRenderer(camera: .looking(from: 400))
        let small = PixelSize(width: 64, height: 48)
        #expect(scene.depthImage(size: small, DepthOptions(scale: 0.5, offset: 5)).distances.allSatisfy { abs($0 - 205) < 1e-3 })

        let map = scene.depthMap(size: small, DepthOptions(removed: { x, _ in x < 8 }, lowConfidence: { _, y in y < 6 }))
        #expect(map.lens == scene.camera.lens.scaled(to: small))
        #expect(map.distances.filter(\.isNaN).count == 8 * 48)
        #expect(map.confidences.filter { $0 == 0 }.count == 6 * 64)
        #expect(map.confidences.filter { $0 == 2 }.count == 42 * 64)

        let disturbed = scene.depthImage(DepthOptions(outlierShare: 0.2)).distances
        let moved = disturbed.filter { abs($0 - 400) > 39 }.count
        #expect(disturbed.filter { abs($0 - 400) > 1e-3 }.count == moved)
        #expect(abs(Double(moved) / Double(disturbed.count) - 0.2) < 0.01)
    }

    @Test func theCardIsBackgroundAndItsCornersAreWhereTheCameraSeesThem() throws {
        let scene = SceneRenderer(card: SceneCard(x: 50, z: 0), camera: .looking(from: 350))
        #expect(scene.mask().indices.allSatisfy { $0 == UInt8(FoodList.background) })
        let corners = try #require(scene.cardCorners).points
        // Straight down from 350 mm with a focal length of 350, a millimetre is a pixel.
        #expect(abs(corners[0].x - (240 + 50 - 42.8)) < 1e-9)
        #expect(abs(corners[0].y - (180 - 26.99)) < 1e-9)
        #expect(abs(corners[2].x - (240 + 50 + 42.8)) < 1e-9)
        #expect(abs(corners[2].y - (180 + 26.99)) < 1e-9)
        // The card is one flat grey in the photo.
        #expect(scene.photo()[180 * 480 + 290] == 128)
    }
}
