import Foundation
import Testing
@testable import Estimation

/// The file forms of a meal's artefacts (estimation 3.9, 8.3; estimation design, Artefacts).
struct MealArtefactsTests {
    @Test func aMaskIsAnEightBitGreyPNGOfItsClassIndices() throws {
        // Every class of the food list, on rows of an odd width.
        let size = PixelSize(width: 9, height: (FoodList.classCount + 8) / 9)
        let mask = FoodMask(
            size: size, photo: PixelSize(width: 90, height: size.height * 10), classes: (0..<size.count).map { UInt8($0 % FoodList.classCount) }
        )
        let png = try MealArtefacts.png(of: mask)

        #expect([UInt8](png.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        // The header chunk: width and height, then a bit depth of 8 and colour type 0, greyscale.
        #expect([UInt8](png[16..<26]) == [0, 0, 0, 9, 0, 0, 0, UInt8(size.height), 8, 0])
        #expect(try MealArtefacts.mask(png: png, photo: mask.photo) == mask)
    }

    @Test func whatIsNotAnEightBitGreyImageIsNoMask() throws {
        #expect(throws: MealArtefacts.Failure.self) {
            try MealArtefacts.mask(png: Data("not an image".utf8), photo: PixelSize(width: 1, height: 1))
        }
        #expect(throws: MealArtefacts.Failure.self) {
            try MealArtefacts.png(of: FoodMask(size: PixelSize(width: 0, height: 0), photo: PixelSize(width: 1, height: 1), classes: []))
        }
    }

    @Test func aDepthFileIsAHeaderThenMillimetresThenConfidence() throws {
        let depth = try #require(TestMeal.input().top.depth)
        let file = [UInt8](MealArtefacts.depthFile(depth))

        #expect(file.count == 16 + 12 * 4 + 12)
        #expect(Array(file[0..<16]) == [4, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        // 350 mm is 0x43AF0000, least significant byte first.
        #expect(Array(file[16..<20]) == [0x00, 0x00, 0xAF, 0x43])
        let millimetres = (0..<12).map { index in
            Float(bitPattern: file[(16 + index * 4)..<(20 + index * 4)].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        }
        #expect(millimetres[1] == 349.5 && millimetres[2].isNaN && millimetres[6] == 320.25)
        #expect(Array(file[64...]) == [2, 2, 0, 1, 2, 2, 2, 0, 2, 2, 2, 2])
    }

    @Test func theCardFileHoldsItsFourCornersInPhotoPixels() throws {
        let corners = [PixelPoint(x: 10, y: 20.5), PixelPoint(x: 110, y: 21), PixelPoint(x: 109, y: 84), PixelPoint(x: 9, y: 83)]
        let file = try MealArtefacts.json(of: CardCorners(points: corners))
        #expect(try JSONDecoder().decode([PixelPoint].self, from: file) == corners)
    }

    @Test func aDraftsArtefactsAreItsPhotosDepthMasksAndCard() throws {
        let database = try Fixtures.foodDatabase()
        var estimate = TestMeal.fullEstimate(in: database)
        let oneView = MealDraft(estimate: estimate, input: TestMeal.input())
        #expect(oneView.artefacts.map(\.name) == ["top.heic", "top.depth", "top.mask.png"])
        #expect(try oneView.artefacts[0].data() == oneView.input.top.photo)

        #expect(MealDraft(estimate: estimate, input: TestMeal.input(depth: false)).artefacts.map(\.name) == ["top.heic", "top.mask.png"])

        estimate.oblique = estimate.top
        let card = CardCorners(points: [PixelPoint(x: 1, y: 1), PixelPoint(x: 5, y: 1), PixelPoint(x: 5, y: 3), PixelPoint(x: 1, y: 3)])
        let twoView = MealDraft(estimate: estimate, input: TestMeal.input(path: .twoView, card: card))
        // The oblique frame of the fixture has no depth.
        #expect(twoView.artefacts.map(\.name) == ["top.heic", "top.depth", "top.mask.png", "oblique.heic", "oblique.mask.png", "card.json"])
        #expect(try twoView.artefacts[3].data() == twoView.input.oblique?.photo)
    }
}
