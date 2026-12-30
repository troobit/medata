import Foundation
@testable import Medata
import Records
import Testing
@testable import Voice

/// The script said to Siri (voice 7.1), as far as it can be tested with no Siri: what each line expects, and
/// that the tools give what it expects back. `MedataUITests/SiriScript.swift` runs it.
@MainActor
struct SiriScriptTests {
    nonisolated private static let script = ScriptCase.all(from: .bundled)

    private func calls(_ words: String) throws -> [ScriptCase.Call] {
        try #require(Self.script.first { $0.words == words }, "\(words)").calls
    }

    @Test func eachExampleIsALine() {
        #expect(Self.script.map(\.words) == RequestCatalogue.bundled.requests.flatMap(\.examples).map(\.say))
        #expect(Self.script.count >= 30)
    }

    @Test func eachToolIsTheAppsAndEachOfItsValuesIsExpectedOrEmpty() throws {
        let extracted = try ExtractedIntents()
        for line in Self.script {
            for call in line.calls {
                let action = try #require(extracted.actions[call.tool], "\(call.tool)")
                #expect(action.isTool)
                #expect(Set(action.parameters.map(\.name)) == Set(call.expected.keys).union(call.empty), "\(line.words)")
                #expect(Set(call.expected.keys).isDisjoint(with: call.empty), "\(line.words)")
            }
        }
    }

    @Test func whatIsNotSaidIsExpectedEmpty() throws {
        #expect(try calls("add 4 units") == [
            .init(tool: "AddInsulinDoseIntent", expected: ["units": .whole(4)], empty: ["kind", "time"], response: "Bolus or basal?"),
        ])
        #expect(try calls("add four and a half units bolus") == [
            .init(tool: "AddInsulinDoseIntent", expected: ["kind": .option("bolus")], empty: ["units", "time"], response: "How many units?"),
        ])
        #expect(try calls("record a muffin") == [
            .init(tool: "RecordFoodIntent", expected: ["food": .words("a muffin")], empty: ["place", "time"], response: "carbohydrate"),
        ])
    }

    @Test func whatIsSaidIsExpected() throws {
        #expect(try calls("12 units basal twenty minutes ago") == [
            .init(
                tool: "AddInsulinDoseIntent", expected: ["units": .whole(12), "kind": .option("basal"), "time": .time],
                empty: [], response: "12 units basal"
            ),
        ])
        #expect(try calls("add a reading of 5 ten minutes ago").map(\.expected) == [["value": .decimal(5), "time": .time]])
        #expect(try calls("a muffin and 4 units bolus").map(\.tool) == ["RecordFoodIntent", "AddInsulinDoseIntent"])
        #expect(try calls("open the camera") == [.init(tool: "CaptureIntent", expected: [:], empty: [], response: nil)])
    }

    /// Said in order to an empty copy of the app, each line gets the response it expects.
    @Test func theToolsRespondAsTheScriptExpects() async throws {
        let fixture = try EntryFixture()
        fixture.schedules.all().map(\.id).forEach(fixture.schedules.delete)
        let voice = fixture.voice()
        let parser = SentenceParser()
        for line in Self.script {
            fixture.clock.now += 60
            let requests = parser.parse(line.words).compactMap(\.request)
            for (index, call) in line.calls.enumerated() {
                guard let response = call.response else { continue }
                let said: String
                switch call.tool {
                case "UndoLastRecordIntent": said = await UndoLastRecordIntent.run(through: voice)
                case "SaveQuickAddIntent":
                    let name: String? = if case .words(let name) = call.expected["name"] { name } else { nil }
                    said = Self.words(await SaveQuickAddIntent.run(name, through: voice))
                default:
                    said = try Self.words(await AddInsulinDoseIntent.run(#require(requests.indices.contains(index) ? requests[index] : nil), through: voice))
                }
                #expect(said.contains(response), "\(line.words): \(said)")
            }
        }
    }

    private static func words(_ outcome: QuickAddOutcome) -> String {
        switch outcome {
        case .said(let words): words
        case .needsName: question("name", of: "save quick add")
        }
    }

    private static func words(_ outcome: ToolOutcome) -> String {
        switch outcome {
        case .recorded(let recorded): recorded.line
        case .failed(let words): words
        case .needs(.kind): question("kind", of: "dose")
        case .needs(.units): question("units", of: "dose")
        case .needs(.carbohydrate): question("grams", of: "carbohydrate")
        case .needs(let missing): "\(missing)"
        }
    }

    private static func question(_ value: String, of request: String) -> String {
        RequestCatalogue.bundled.described(request)?.values.first { $0.name == value }?.ask ?? ""
    }
}
