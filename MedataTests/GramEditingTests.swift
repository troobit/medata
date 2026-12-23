@testable import Estimation
@testable import Medata
import Testing

/// The gram editor a meal page holds (estimation 9.5, 10.8).
@MainActor
struct GramEditingTests {
    /// One food of 160.4 g, which its row shows as 160 g.
    private let state: MealState

    init() throws {
        let database = try #require(AppModels.foodDatabase)
        let size = PixelSize(width: 1, height: 1)
        let rice = EstimatedFood(
            number: 1, origin: .device, food: "white_rice", name: "White rice", kind: .solid, volume: 200, mass: 160.4, carbohydrate: 45,
            protein: nil, fat: nil, fibre: nil, energy: nil, composition: nil, note: nil, methods: [], others: []
        )
        state = MealState(estimate: Estimate(
            path: .oneView, foods: [rice], chosenMethod: .depth, order: .default, totals: Totals(), confidence: nil, tier: nil, tierBound: nil,
            segmentationFactor: nil, geometryFactor: nil, factors: [], tiltDeviationTop: 0, tiltDeviationOblique: nil, surface: nil,
            depthCoverage: nil, depthScaleFactor: nil, ownScale: nil, ownScaleReliability: nil, stereoPoints: nil, degraded: nil,
            unsupportedLiquid: false, stub: true, models: [], foodListVersion: "", foodDatabaseEdition: "", buildStamp: "",
            segmenterInputSide: 1, photoSize: size, top: FoodMask(size: size, photo: size, classes: [0]), oblique: nil
        ), database: database)
    }

    private func editing(typing digits: Int...) -> GramEditing {
        var editing = GramEditing(row: 1, in: state)
        for digit in digits { editing.entry.type(digit) }
        return editing
    }

    @Test func anUntouchedAnEmptiedAndARetypedFieldGiveNoChange() {
        #expect(editing().entry.text == "160")
        #expect(editing().change == nil)
        var emptied = editing()
        emptied.entry.delete()
        #expect(emptied.entry.text.isEmpty)
        #expect(emptied.change == nil)
        #expect(editing(typing: 1, 6, 0).change == nil)
    }

    @Test func whatIsTypedIsAnAmountForItsRow() {
        #expect(editing(typing: 1, 2, 3).change == .amount(row: 1, grams: 123))
        #expect(editing(typing: 0).change == .amount(row: 1, grams: 0))
        // A fifth digit is not taken.
        #expect(editing(typing: 9, 9, 9, 9, 9).change == .amount(row: 1, grams: 9999))
    }

    @Test func closingGivesTheChangeOnceAndLeavesNoEditorOpen() {
        var open: GramEditing? = editing(typing: 4, 5)
        #expect(open.close() == .amount(row: 1, grams: 45))
        #expect(open == nil)
        #expect(open.close() == nil)

        var untouched: GramEditing? = editing()
        #expect(untouched.close() == nil)
        #expect(untouched == nil)
    }
}
