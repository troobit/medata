import CoreGraphics
import Foundation
import Testing
@testable import Estimation

/// The card's area blanked before a photo's one encoding, the detector's choice of quadrilateral,
/// and the corners kept with the capture (4.15, 4.16; estimation design, The card).
struct CardBlankingTests {
    /// A dome of rice with a card on the table below it in the top-down photo.
    static let scene = Scene(solids: StandardVolumeTests.dome.solids, card: Card(at: [0, 85], angle: 10))
    static let top = SceneRenderer(scene: scene, camera: .down())
    static let oblique = SceneRenderer(scene: scene, camera: .oblique())

    /// A photo whose card face is printed: stripes across it, so that a face left unblanked shows.
    static func image(_ renderer: SceneRenderer) -> CGImage {
        let grey = renderer.grey()
        return Photos.image(width: grey.size.width, height: grey.size.height) { x, y in
            var value = grey.pixels[y * grey.size.width + x]
            if value == GreyPhoto.card { value = (x / 6).isMultiple(of: 2) ? 20 : 240 }
            return (value, value, value)
        }
    }

    /// The pixels whose centres lie inside an area.
    static func pixels(inside area: [PixelPoint], size: PixelSize) -> [Int] {
        (0..<size.count).filter { RestingSurface.isInside(PixelPoint(x: Double($0 % size.width) + 0.5, y: Double($0 / size.width) + 0.5), area) }
    }

    /// The pixels of a renderer's photo that show the card's face.
    static func cardFace(_ renderer: SceneRenderer) -> [Int] {
        let size = renderer.camera.lens.size
        return (0..<size.count).filter { pixel in
            renderer.trace(ray: renderer.ray(pixel: pixel % size.width, pixel / size.width, lens: renderer.camera.lens))?.onCard == true
        }
    }

    @Test(arguments: ["public.png", "public.heic"])
    func theTopDownPhotoHasOneFlatGreyOverTheCardGrownByFivePercent(type: String) throws {
        let card = try #require(Self.top.cardCorners)
        let areas = CardBlanking.areas(found: card, lens: Self.top.camera.lens, pose: Self.top.camera.pose, top: nil)
        #expect(areas == [card.grown(by: 0.05)])
        let photo = try PhotoDecoder.decode(try #require(CardBlanking.encode(Self.image(Self.top), areas: areas, type: type)))
        let blanked = Self.pixels(inside: areas[0], size: photo.size)
        // HEIC is lossy: away from the area's edge, its flat grey comes back within a few levels.
        let inner = Self.pixels(inside: card.grown(by: -0.05), size: photo.size)
        let tolerance = type == "public.png" ? 0 : 3
        for pixel in type == "public.png" ? blanked : inner {
            #expect(abs(Int(photo.rgb[pixel * 3]) - Int(CardBlanking.grey)) <= tolerance)
        }
        #expect(Set(Self.cardFace(Self.top)).isSubset(of: Set(blanked)))
    }

    @Test func theObliquePhotoIsBlankedWhereTheTopDownCardLandsAndWhereItsOwnDetectorFoundOne() throws {
        var frame = Flows.frame(.topDown)
        (frame.lens, frame.pose) = (Self.top.camera.lens, Self.top.camera.pose)
        let card = try #require(Self.top.cardCorners)
        let top = HeldTop(attempt: Flows.attempt, frame: frame, pairBroken: false, card: card)
        // A quadrilateral the oblique frame's detector found elsewhere.
        let found = CardCorners(
            topLeft: PixelPoint(x: 100, y: 100), topRight: PixelPoint(x: 200, y: 100), bottomRight: PixelPoint(x: 200, y: 160),
            bottomLeft: PixelPoint(x: 100, y: 160)
        )
        let lens = Self.oblique.camera.lens
        let areas = CardBlanking.areas(found: found, lens: lens, pose: Self.oblique.camera.pose, top: top)
        #expect(areas.count == 2)
        #expect(areas[0] == found.grown(by: 0.05))

        // The top-down corners, placed on the card's plane and projected, are the card as the oblique photo sees it.
        let projected = try #require(Self.oblique.cardCorners).grown(by: 0.15)
        for (point, expected) in zip(areas[1], projected) {
            #expect(abs(point.x - expected.x) < 1e-6 && abs(point.y - expected.y) < 1e-6)
        }

        let photo = try PhotoDecoder.decode(try #require(CardBlanking.encode(Self.image(Self.oblique), areas: areas, type: "public.png")))
        for area in areas {
            for pixel in Self.pixels(inside: area, size: photo.size) {
                #expect(photo.rgb[pixel * 3] == CardBlanking.grey)
            }
        }
        #expect(Set(Self.cardFace(Self.oblique)).isSubset(of: Set(Self.pixels(inside: areas[1], size: photo.size))))
    }

    @Test func withNoCardFoundThePhotoIsUnchanged() throws {
        let image = Self.image(Self.top)
        #expect(CardBlanking.areas(found: nil, lens: Self.top.camera.lens, pose: Self.top.camera.pose, top: nil).isEmpty)
        let held = HeldTop(attempt: Flows.attempt, frame: Flows.frame(.topDown), pairBroken: false, card: nil)
        #expect(CardBlanking.areas(found: nil, lens: Self.oblique.camera.lens, pose: Self.oblique.camera.pose, top: held).isEmpty)
        let photo = try PhotoDecoder.decode(try #require(CardBlanking.encode(image, areas: [], type: "public.png")))
        let original = try PhotoDecoder.decode(try #require(Photos.png(image)))
        #expect(photo == original)
    }

    // MARK: The detector's choice

    /// A quadrilateral with its longer side `share` of a 1,000-pixel-wide frame.
    static func found(_ share: Double, confidence: Float, at x: Double = 10) -> FoundQuadrilateral {
        let (long, short) = (share * 1000, share * 1000 * 0.63)
        return FoundQuadrilateral(
            corners: CardCorners(
                topLeft: PixelPoint(x: x, y: 10), topRight: PixelPoint(x: x + long, y: 10), bottomRight: PixelPoint(x: x + long, y: 10 + short),
                bottomLeft: PixelPoint(x: x, y: 10 + short)
            ),
            confidence: confidence
        )
    }

    @Test func theFilterKeepsTheMostConfidentQuadrilateralWhoseLongerSideIsFourToFortyPercentOfTheFrame() {
        let candidates = [
            Self.found(0.039, confidence: 0.99), Self.found(0.401, confidence: 0.98), Self.found(0.2, confidence: 0.8),
            Self.found(0.3, confidence: 0.9, at: 50), Self.found(0.1, confidence: 0.85),
        ]
        #expect(CardFilter.card(among: candidates, frameWidth: 1000) == candidates[3].corners)
        #expect(CardFilter.card(among: [Self.found(0.04, confidence: 0.5)], frameWidth: 1000) != nil)
        #expect(CardFilter.card(among: [Self.found(0.40, confidence: 0.5)], frameWidth: 1000) != nil)
        #expect(CardFilter.card(among: [Self.found(0.039, confidence: 0.5), Self.found(0.401, confidence: 0.5)], frameWidth: 1000) == nil)
        #expect(CardFilter.card(among: [], frameWidth: 1000) == nil)
    }

    // MARK: The corners kept (4.16, 8.3)

    @Test func theTopDownCardOf2ViewGoesIntoTheInputAndAOneViewCaptureUsesNone() throws {
        let card = try #require(Self.top.cardCorners)
        var twoView = CaptureFlow(path: .twoView)
        _ = twoView.handle(.sessionStarted(generation: 1))
        _ = twoView.handle(Flows.tap())
        _ = twoView.handle(.photoTaken(Flows.frame(.topDown), card: card))
        #expect(Flows.held(in: twoView)?.card == card)
        _ = twoView.handle(Flows.tap(Flows.oblique))
        _ = twoView.handle(.photoTaken(Flows.frame(.oblique), card: nil))
        #expect(Flows.input(of: twoView)?.card == card)

        var oneView = CaptureFlow(path: .oneView)
        _ = oneView.handle(.sessionStarted(generation: 1))
        _ = oneView.handle(Flows.tap())
        _ = oneView.handle(.photoTaken(Flows.frame(.topDown), card: card))
        #expect(try #require(Flows.input(of: oneView)).card == nil)
    }
}
