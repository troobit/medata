@testable import Estimation
@testable import Medata
import Testing

/// The gram editor a meal page holds (estimation 9.5, 10.8).
@MainActor
struct GramEditingTests {
    /// One food of 160.4 g, which its row shows as 160 g.
    private let state: MealState
    /// Two rows of white rice, of 160.4 g and 40.1 g, which show as one of 201 g, and an `Unknown food`.
    private let merged: MealState

    init() throws {
        let database = try #require(AppModels.foodDatabase)
        let size = PixelSize(width: 1, height: 1)
        func food(_ number: Int, _ key: String?, _ name: String, mass: Double?) -> EstimatedFood {
            EstimatedFood(
                number: number, origin: .device, food: key, name: name, kind: key == nil ? .unknown : .solid, volume: 200, mass: mass,
                carbohydrate: mass.map { $0 * 0.28 }, protein: nil, fat: nil, fibre: nil, energy: nil, composition: nil, note: nil, methods: [], others: []
            )
        }
        func meal(_ foods: [EstimatedFood]) -> MealState { MealState(estimate: Estimate(
            path: .oneView, foods: foods, chosenMethod: .depth, order: .default, totals: Totals(), confidence: nil, tier: nil, tierBound: nil,
            segmentationFactor: nil, geometryFactor: nil, factors: [], tiltDeviationTop: 0, tiltDeviationOblique: nil, surface: nil,
            depthCoverage: nil, depthScaleFactor: nil, ownScale: nil, ownScaleReliability: nil, stereoPoints: nil, degraded: nil,
            unsupportedLiquid: false, stub: true, models: [], foodListVersion: "", foodDatabaseEdition: "", buildStamp: "",
            segmenterInputSide: 1, photoSize: size, top: FoodMask(size: size, photo: size, classes: [0]), oblique: nil
        ), database: database) }
        let rice = food(1, "white_rice", "White rice", mass: 160.4)
        state = meal([rice])
        merged = meal([rice, food(2, nil, "Unknown food", mass: nil), food(3, "white_rice", "White rice", mass: 40.1)])
    }

    private func editing(typing digits: Int...) throws -> GramEditing {
        try editing(1, of: state, typing: digits)
    }

    private func editing(_ row: Int, of state: MealState, typing digits: [Int]) throws -> GramEditing {
        var editing = try #require(GramEditing(row: row, in: state))
        for digit in digits { editing.entry.type(digit) }
        return editing
    }

    @Test func anUntouchedAnEmptiedAndARetypedFieldGiveNoChange() throws {
        #expect(try editing().entry.text == "160")
        #expect(try editing().changes.isEmpty)
        var emptied = try editing()
        emptied.entry.delete()
        #expect(emptied.entry.text.isEmpty)
        #expect(emptied.changes.isEmpty)
        #expect(try editing(typing: 1, 6, 0).changes.isEmpty)
    }

    @Test func whatIsTypedIsAnAmountForItsRow() throws {
        #expect(try editing(typing: 1, 2, 3).changes == [.amount(row: 1, grams: 123)])
        #expect(try editing(typing: 0).changes == [.amount(row: 1, grams: 0)])
        // A fifth digit is not taken.
        #expect(try editing(typing: 9, 9, 9, 9, 9).changes == [.amount(row: 1, grams: 9999)])
    }

    @Test func closingGivesTheChangeOnceAndLeavesNoEditorOpen() throws {
        var open: GramEditing? = try editing(typing: 4, 5)
        let (first, second) = (open.close(), open.close())
        #expect(first == [.amount(row: 1, grams: 45)])
        #expect(open == nil)
        #expect(second.isEmpty)

        var untouched: GramEditing? = try editing()
        let none = untouched.close()
        #expect(none.isEmpty)
        #expect(untouched == nil)
    }

    // MARK: merged rows (10.18)

    @Test func theEditorOfAMergedRowOpensWithTheSumFromAnyOfItsParts() throws {
        for part in [1, 3] {
            let editing = try editing(part, of: merged, typing: [])
            #expect(editing.row == 1)
            #expect(editing.entry.text == "201")
            #expect(editing.changes.isEmpty)
        }
        #expect(try editing(1, of: merged, typing: [2, 0, 1]).changes.isEmpty)
        #expect(GramEditing(row: 9, in: merged) == nil)
    }

    @Test func whatIsTypedIsSharedInTheProportionsTheEditorOpenedWith() throws {
        let shared = try #require(merged.shown(holding: 1)).parts.map(\.number)
        #expect(shared == [1, 3])
        // 160.4 to 40.1 is 4 to 1, whatever was typed on the way.
        #expect(try shares(typing: [1, 0, 0]) == [1: 80, 3: 20])
        #expect(try shares(typing: [0, 1, 0, 0]) == [1: 80, 3: 20])
        #expect(try shares(typing: [0]) == [1: 0, 3: 0])
        #expect(try shares(typing: [1, 5, 0]) == [1: 120, 3: 30])
    }

    /// The whole grams of each part once the page has shown the meal after every digit, as it does.
    private func shares(typing digits: [Int]) throws -> [Int: Int] {
        let editor = MealEditor(estimate: merged.estimate, database: try #require(AppModels.foodDatabase))
        var editing = try #require(GramEditing(row: 1, in: editor.state))
        for digit in digits {
            editing.entry.type(digit)
            #expect(editor.state(with: editing.changes).shown(holding: 1)?.parts.count == 2)
        }
        try editor.apply(editing.changes.map { Correction(change: $0) })
        return Dictionary(uniqueKeysWithValues: editor.state.rows.compactMap { row in
            editor.state.amount(of: row).map { (row.number, MealText.whole($0)) }
        })
    }
}
