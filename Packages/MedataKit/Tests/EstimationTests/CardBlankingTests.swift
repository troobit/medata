import CoreGraphics
import Foundation
import Testing
@testable import Estimation

/// Card blanking and the detector's filter (estimation design: The card).
struct CardBlankingTests {
    private let size = PixelSize(width: 480, height: 360)

    private func image() throws -> CGImage {
        try DecodedPhoto(size: size, rgb: TestPhoto.gradient(width: size.width, height: size.height)).image()
    }

    /// The decoded pixels of the photo as it is encoded once, as HEIC, after blanking.
    private func encoded(_ areas: [CardCorners]) throws -> DecodedPhoto {
        try PhotoDecoder.decode(try PhotoEncoder.heic(try CardBlanking.blank(try image(), areas)))
    }

    /// Whether every pixel inside the area is the flat grey, to what a lossy encoding leaves of it.
    /// Pixels within three of the outline are not judged, since the encoding blurs the edge.
    private func isFlat(_ photo: DecodedPhoto, over area: CardCorners) -> Bool {
        let inner = area.grown(by: -0.12)
        var (count, flat) = (0, true)
        for y in 0..<photo.size.height {
            for x in 0..<photo.size.width where inner.contains(PixelPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) {
                count += 1
                for channel in 0..<3 where abs(Int(photo.rgb[(y * photo.size.width + x) * 3 + channel]) - Int(CardBlanking.grey)) > 4 {
                    flat = false
                }
            }
        }
        return flat && count > 500
    }

    private func frames(card: SceneCard) -> (top: CapturedFrame, oblique: CapturedFrame, corners: CardCorners, seen: CardCorners) {
        func frame(_ role: PhotoRole, _ camera: SceneCamera) -> CapturedFrame {
            CapturedFrame(
                role: role, takenAt: Date(timeIntervalSince1970: 1_800_000_000), photo: Data(), size: size, lens: camera.lens, pose: camera.pose,
                depth: nil, sessionGeneration: 1, displayOrientation: .up
            )
        }
        let top = SceneRenderer(card: card, camera: .looking(from: 350))
        let oblique = SceneRenderer(card: card, camera: .looking(from: 350, tilt: 25))
        return (frame(.topDown, top.camera), frame(.oblique, oblique.camera), top.cardCorners ?? CardCorners(points: []), oblique.cardCorners ?? CardCorners(points: []))
    }

    @Test func theEncodedTopDownPhotoHasOneFlatGreyOverTheCardGrownByFivePerCent() throws {
        let (_, _, card, _) = frames(card: SceneCard(x: 120, z: -80, angle: 20))
        let areas = CardBlanking.areas(topDown: card)
        #expect(areas == [card.grown(by: 0.05)])

        // Exactly the pixels whose centres are inside the grown outline are the grey, before encoding.
        let plain = try PhotoDecoder.decode(try image())
        let blanked = CardBlanking.blank(plain, areas)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let pixel = (y * size.width + x) * 3
                let inside = areas[0].contains(PixelPoint(x: Double(x) + 0.5, y: Double(y) + 0.5))
                let expected = inside ? [CardBlanking.grey, CardBlanking.grey, CardBlanking.grey] : Array(plain.rgb[pixel..<pixel + 3])
                if Array(blanked.rgb[pixel..<pixel + 3]) != expected {
                    Issue.record("pixel \(x), \(y) is \(blanked.rgb[pixel..<pixel + 3])")
                    return
                }
            }
        }
        #expect(isFlat(try encoded(areas), over: areas[0]))
        #expect(!isFlat(try encoded([]), over: areas[0]))
    }

    @Test func theObliquePhotoIsBlankedOverTheTopDownCardProjectedThroughBothPosesGrownByFifteenPerCent() throws {
        let (top, oblique, card, seen) = frames(card: SceneCard(x: 100, z: -40, angle: 20))
        let areas = CardBlanking.areas(oblique: oblique, top: top, card: card, found: nil)
        #expect(areas.count == 1)
        // The projected corners are where the oblique camera sees the card, to a pixel.
        let expected = seen.grown(by: 0.15)
        for (point, real) in zip(areas[0].points, expected.points) {
            #expect(abs(point.x - real.x) < 1 && abs(point.y - real.y) < 1)
        }
        #expect(isFlat(try encoded(areas), over: areas[0]))

        // A quadrilateral found in the oblique frame is filled too, grown by 5 %.
        let found = CardCorners(points: [(40.0, 40.0), (120, 40), (120, 90), (40, 90)].map { PixelPoint(x: $0.0, y: $0.1) })
        let both = CardBlanking.areas(oblique: oblique, top: top, card: card, found: found)
        #expect(both == [areas[0], found.grown(by: 0.05)])
        let photo = try encoded(both)
        #expect(isFlat(photo, over: both[0]))
        #expect(isFlat(photo, over: both[1]))

        // Corners that are not a card have no plane to be placed on; what was found in the oblique frame is still filled.
        let square = CardCorners(points: [(300.0, 200.0), (360, 200), (360, 260), (300, 260)].map { PixelPoint(x: $0.0, y: $0.1) })
        #expect(CardBlanking.areas(oblique: oblique, top: top, card: square, found: found) == [found.grown(by: 0.05)])
    }

    @Test func withNoCardFoundThePhotoIsUnchanged() throws {
        let (top, oblique, _, _) = frames(card: SceneCard())
        #expect(CardBlanking.areas(topDown: nil).isEmpty)
        #expect(CardBlanking.areas(oblique: oblique, top: top, card: nil, found: nil).isEmpty)
        let plain = try image()
        #expect(try CardBlanking.blank(plain, []) === plain)
        #expect(try PhotoEncoder.heic(try CardBlanking.blank(plain, [])) == PhotoEncoder.heic(plain))
    }

    // MARK: the detector's filter

    private func quad(width: Double, height: Double = 50, confidence: Double) -> CardCandidate {
        let points = [(100.0, 100.0), (100 + width, 100), (100 + width, 100 + height), (100, 100 + height)].map { PixelPoint(x: $0.0, y: $0.1) }
        return CardCandidate(corners: CardCorners(points: points), confidence: confidence)
    }

    @Test func theFilterKeepsTheQuadrilateralOfHighestConfidenceWhoseLongerSideIsFourToFortyPerCentOfTheWidth() {
        let width = 1000.0
        let (small, card, sure, mat) = (quad(width: 39, height: 20, confidence: 1), quad(width: 200, confidence: 0.6), quad(width: 300, confidence: 0.8), quad(width: 401, confidence: 0.99))
        #expect(CardFilter.best([small, card, sure, mat], frameWidth: width) == sure.corners)
        #expect(CardFilter.best([small, mat], frameWidth: width) == nil)
        #expect(CardFilter.best([], frameWidth: width) == nil)
        // The bounds are included, and the longer side is the longer whichever way the card lies.
        #expect(CardFilter.best([quad(width: 40, height: 20, confidence: 1)], frameWidth: width) != nil)
        #expect(CardFilter.best([quad(width: 400, confidence: 1)], frameWidth: width) != nil)
        #expect(CardFilter.best([quad(width: 30, height: 60, confidence: 1)], frameWidth: width) != nil)
        // The first among equals.
        #expect(CardFilter.best([card, quad(width: 250, confidence: 0.6)], frameWidth: width) == card.corners)
    }
}
