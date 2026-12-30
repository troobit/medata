import CoreGraphics
@testable import Estimation
@testable import Medata
import SwiftUI
import Testing

/// What the photo draws and selects of a meal's rows (estimation 9.2, 9.3, 9.10).
@MainActor
struct OutlinedPhotoTests {
    /// Rice and chicken touch, a second piece of chicken lies apart, and pasta is by itself.
    private static let plate = [
        "..........",
        ".1122.....",
        ".1122..33.",
        ".......33.",
        ".22.......",
        "..........",
    ]
    private static let chickenIsRice = Change.food(row: 2, to: .listed("white_rice"), from: .allFoods)
    private let database: FoodDatabase

    init() throws {
        database = try #require(AppModels.foodDatabase)
    }

    /// The outlines of a meal of rice, chicken and pasta after these changes.
    private func outlines(_ changes: [Change] = [], rows: [String] = plate) -> ShownOutlines {
        let estimate = Estimate.fixture(["white_rice", "chicken", "pasta"], rows: rows, database: database)
        let state = MealState(estimate: estimate, corrections: changes.map { Correction(change: $0) }, database: database)
        return PhotoOutlines(estimate: estimate).of(state.shown)
    }

    /// White rice a remote model added, outlined in the photo's unit square.
    private func added(_ outline: [(Double, Double)]) -> Change {
        .remote(RemoteApplication(way: .whole, tag: "opus", foods: [], added: [
            RemoteFood(number: nil, name: "White rice", closest: "white_rice", grams: 50, carbohydrate: 14, outline: outline.map { PixelPoint(x: $0.0, y: $0.1) }),
        ]))
    }

    private func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    // MARK: areas

    @Test func aMergedRowHasTheAreasOfAllItsPartsAndASingleRowItsOwn() {
        let merged = outlines([Self.chickenIsRice])
        #expect(merged.rows.map(\.number) == [1, 3])
        #expect(merged.rows[0].areas.map(\.path.boundingRect) == [box(10, 10, 40, 20), box(10, 40, 20, 10)])
        #expect(merged.rows[0].badges.count == 2)
        #expect(merged.rows[1].areas.map(\.path.boundingRect) == [box(70, 20, 20, 20)])

        let split = outlines([Self.chickenIsRice, .split(rows: [1, 2])])
        #expect(split.rows.map(\.number) == [1, 2, 3])
        #expect(split.rows[0].areas.map(\.path.boundingRect) == [box(10, 10, 20, 20)])
        #expect(split.rows[1].areas.map(\.path.boundingRect) == [box(30, 10, 20, 20), box(10, 40, 20, 10)])
    }

    @Test func aPartARemoteModelOutlinedIsOneAreaWithWhatItTouchesAndKeepsItsBadge() {
        // Over the right half of the rice, and clear of it.
        let over = outlines([added([(0.2, 0.2), (0.6, 0.2), (0.6, 0.4), (0.2, 0.4)])])
        #expect(over.rows[0].parts == [1, 4])
        #expect(over.rows[0].areas.map(\.path.boundingRect) == [box(10, 10, 50, 20)])
        #expect(over.rows[0].badges.count == 2)

        let apart = outlines([added([(0.5, 0.7), (0.7, 0.7), (0.7, 0.9), (0.5, 0.9)])])
        #expect(apart.rows[0].areas.count == 2 && apart.rows[0].badges.count == 2)
    }

    // MARK: the tap

    @Test func aPointGivesThePartUnderIt() {
        let merged = outlines([Self.chickenIsRice, added([(0.5, 0.7), (0.7, 0.7), (0.7, 0.9), (0.5, 0.9)])])
        #expect(merged.part(at: CGPoint(x: 15, y: 15)) == 1)
        #expect(merged.part(at: CGPoint(x: 45, y: 15)) == 2)
        #expect(merged.part(at: CGPoint(x: 15, y: 45)) == 2)
        #expect(merged.part(at: CGPoint(x: 75, y: 25)) == 3)
        #expect(merged.part(at: CGPoint(x: 60, y: 48)) == 4)
        #expect(merged.part(at: CGPoint(x: 5, y: 5)) == nil)
        #expect(merged.part(at: CGPoint(x: -5, y: 500)) == nil)
    }

    @Test func aSelectedPartGivesItsShownRowMergedAndSplit() {
        #expect(outlines([Self.chickenIsRice]).row(holding: 2)?.number == 1)
        #expect(outlines([Self.chickenIsRice, .split(rows: [1, 2])]).row(holding: 2)?.number == 2)
        #expect(outlines().row(holding: nil) == nil)
    }

    // MARK: what is shown of it

    @Test func theValueNamesEachShownRowOnceAndCountsTheSelectedRowsParts() {
        let merged = outlines([Self.chickenIsRice])
        #expect(merged.value(selecting: nil) == "outlined 1 3, selected none")
        #expect(merged.value(selecting: 2) == "outlined 1 3, selected 1, 2 parts")
        #expect(merged.value(selecting: 3) == "outlined 1 3, selected 3")
        #expect(outlines().value(selecting: 2) == "outlined 1 2 3, selected 2")
        #expect(outlines(rows: ["."]).value(selecting: nil) == "outlined none, selected none")
    }

    @Test func theLinesBetweenPartsAreDrawnForTheSelectedMergedRowAlone() {
        let merged = outlines([Self.chickenIsRice])
        #expect(merged.partLines(selecting: 1).map(\.boundingRect) == [box(10, 10, 20, 20), box(30, 10, 20, 20), box(10, 40, 20, 10)])
        #expect(merged.partLines(selecting: 3).isEmpty)
        #expect(merged.partLines(selecting: nil).isEmpty)
        #expect(outlines().partLines(selecting: 1).isEmpty)
    }

    @Test func everyAreaOfTheSelectedRowIsClearAndTheRestIsDimmed() {
        let merged = outlines([Self.chickenIsRice])
        #expect(dimmed(merged, selecting: 2) == [
            "##########",
            "#    #####",
            "#    #####",
            "##########",
            "#  #######",
            "##########",
        ])
        #expect(merged.dimming(selecting: nil).isEmpty)
    }

    /// Pasta round chicken round rice: what is enclosed is dimmed, however deep, and a selected area within it is clear.
    @Test func aFoodEnclosedByTheSelectedRowIsDimmed() {
        let rings = [
            "33333333",
            "32222223",
            "32111123",
            "32111123",
            "32222223",
            "33333333",
        ]
        #expect(dimmed(outlines(rows: rings), selecting: 3) == [
            "        ",
            " ###### ",
            " ###### ",
            " ###### ",
            " ###### ",
            "        ",
        ])
        let riceIsPasta = Change.food(row: 1, to: .listed("pasta"), from: .allFoods)
        #expect(dimmed(outlines([riceIsPasta], rows: rings), selecting: 3) == [
            "        ",
            " ###### ",
            " #    # ",
            " #    # ",
            " ###### ",
            "        ",
        ])
    }

    /// The dimming layer read at the middle of each of the mask's pixels.
    private func dimmed(_ outlines: ShownOutlines, selecting part: Int) -> [String] {
        let (path, photo) = (outlines.dimming(selecting: part), outlines.photo)
        return stride(from: 5, to: photo.height, by: 10).map { y in
            String(stride(from: 5, to: photo.width, by: 10).map { x in
                path.contains(CGPoint(x: x, y: y), eoFill: true) ? "#" : " " as Character
            })
        }
    }
}
