import Foundation
import Records
import Testing
import Voice

/// The script said to Siri (voice 7.1): one case for each example of the description, naming the tool that should
/// be called, the values it should be given, the values that should stay empty, and what the response should hold.
struct SiriScriptTests {
    private static let cases = ScriptCase.all(from: .bundled)

    private func scriptCase(_ say: String) throws -> ScriptCase {
        try #require(Self.cases.first { $0.say == say }, "no case says \(say)")
    }

    @Test func thereIsACaseForEachExampleOfOneRecord() {
        let examples = RequestCatalogue.bundled.requests.flatMap { request in request.examples.filter { $0.also == nil }.map(\.say) }
        #expect(Self.cases.map(\.say) == examples)
        #expect(Self.cases.count >= 30)
        #expect(!Self.cases.contains { $0.say == "a muffin and 4 units bolus" }, "only the entry sheet takes two records in a sentence")
    }

    /// A tool named here that the app does not have would be a case Siri can never pass.
    @Test func everyToolIsOneTheAppHas() throws {
        struct Metadata: Decodable { var actions: [String: Action]; struct Action: Decodable { var systemProtocols: [String] } }
        let file = try #require(Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents"))
        let actions = try JSONDecoder().decode(Metadata.self, from: Data(contentsOf: file)).actions
        #expect(Set(ScriptCase.tools.keys) == Set(RequestCatalogue.bundled.requests.map(\.request)))
        for scriptCase in Self.cases {
            let action = try #require(actions[scriptCase.tool], "\(scriptCase.tool)")
            #expect(action.systemProtocols.contains { $0.contains("ToolIntent") }, "\(scriptCase.tool) is a tool")
        }
    }

    @Test func aDoseHoldsItsUnitsAndKindAndExpectsTheTimeEmpty() throws {
        let dose = try scriptCase("add 4 units bolus")
        #expect(dose.request == "dose")
        #expect(dose.tool == "AddInsulinDoseIntent")
        #expect(dose.values == ["units": .equals(.number(4)), "kind": .equals(.string("bolus"))])
        #expect(dose.empty == ["time"])
        #expect(dose.response == "4 units bolus")
    }

    /// The failure that matters most: a kind nobody said.
    @Test func aDoseWithNoKindExpectsKindAndTimeEmpty() throws {
        let dose = try scriptCase("add 4 units")
        #expect(dose.values == ["units": .equals(.number(4))])
        #expect(dose.empty == ["kind", "time"])
        #expect(dose.response == "Bolus or basal?")
    }

    @Test func aFractionOfAUnitExpectsTheUnitsEmpty() throws {
        let dose = try scriptCase("four and a half units bolus")
        #expect(dose.values == ["kind": .equals(.string("bolus"))])
        #expect(dose.empty == ["units", "time"])
        #expect(dose.response == "How many units?")
    }

    @Test func aTimeSaidIsExpectedPresentAndAKindHeardWrongIsExpectedRight() throws {
        let basal = try scriptCase("12 units basal twenty minutes ago")
        #expect(basal.values == ["units": .equals(.number(12)), "kind": .equals(.string("basal")), "time": .present])
        #expect(basal.empty.isEmpty)
        #expect(basal.response == "12 units basal")
        #expect(try scriptCase("6 units bose").values["kind"] == .equals(.string("bolus")))
    }

    @Test func aFoodIsItsWordsWithNoPlaceOrTimeMadeUp() throws {
        let muffins = try scriptCase("two muffins")
        #expect(muffins.tool == "RecordFoodIntent")
        #expect(muffins.values == ["food": .contains("muffins")], "the amount travels in the food's own words")
        #expect(muffins.empty == ["place", "time"])
        #expect(muffins.response == "muffins")
        #expect(try scriptCase("record a sausage roll from the bakery").values["place"] == .equals(.string("the bakery")))
    }

    @Test func theOtherRecordsHoldTheirValuesAndTheirLines() throws {
        let carbs = try scriptCase("add 40 grams of carbs")
        #expect(carbs.tool == "AddCarbohydrateIntent")
        #expect(carbs.values == ["grams": .equals(.number(40))])
        #expect(carbs.empty == ["name", "time"])
        #expect(carbs.response == "40 g carbohydrate")

        let glucose = try scriptCase("glucose 6.4")
        #expect(glucose.values == ["value": .equals(.number(6.4))])
        #expect(glucose.response == "6.4 mmol/L")
        #expect(try scriptCase("glucose 45").response == "What was the reading?")

        let walk = try scriptCase("walked for 2 hours")
        #expect(walk.values == ["kind": .equals(.string("walk")), "minutes": .equals(.number(120))])
        #expect(walk.response == "Walk, 120 min")
        #expect(try scriptCase("record a swim").response == "Swim")
        #expect(try scriptCase("record a swim").empty == ["minutes", "time"])
    }

    @Test func undoSaveAndTheLaunchersTakeNoValues() throws {
        #expect(try scriptCase("undo that") == ScriptCase(request: "undo", say: "undo that", tool: "UndoLastRecordIntent", values: [:], empty: [], response: "Removed"))
        #expect(try scriptCase("save that as a quick add").response == "What should it be called?")
        let named = try scriptCase("save that as a quick add called porridge")
        #expect(named.values == ["name": .equals(.string("porridge"))])
        #expect(named.response == "Saved")
        for (say, tool) in [("capture a meal", "CaptureIntent"), ("log a dose", "LogDoseIntent"), ("speak a record", "SpeakIntent")] {
            #expect(try scriptCase(say) == ScriptCase(request: try scriptCase(say).request, say: say, tool: tool, values: [:], empty: [], response: nil))
        }
    }

    @Test func aCasePrintsAsOneLine() throws {
        #expect(try scriptCase("add 4 units").description == #""add 4 units" → AddInsulinDoseIntent(units: 4; empty: kind, time) says "Bolus or basal?""#)
        #expect(try scriptCase("capture").description == #""capture" → CaptureIntent()"#)
    }
}
