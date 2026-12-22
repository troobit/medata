import Estimation
@testable import Medata
import Testing

/// Vision's rectangle detector with the design's settings, on the fixed frame (estimation design,
/// The card): it finds the card drawn by the plate at its corners, and nothing where there is none.
@MainActor
struct CardDetectorTests {
    @Test func findsTheCardByThePlateAtItsCorners() throws {
        let image = try #require(FixedFrameSource(options: FixedFrameSource.Options(hasCard: true)).image)
        let card = try #require(CardDetector.card(in: image))
        for (found, drawn) in zip(card.points, FixedFrameSource.card.points) {
            #expect(abs(found.x - drawn.x) <= 3 && abs(found.y - drawn.y) <= 3, "\(found) for \(drawn)")
        }
    }

    @Test func findsNoCardWhereThereIsNone() throws {
        let image = try #require(FixedFrameSource().image)
        #expect(CardDetector.card(in: image) == nil)
    }
}
