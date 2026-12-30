// Siri's evaluations are only for a phone, so in the simulator this file is empty.
#if canImport(SiriEvaluations)
import AppIntentsTesting
import Evaluations
import SiriEvaluations
import Testing
import Voice
import XCTest

/// The script said to Siri (voice 7.1), by `make test-siri` and by nothing else. It is said to the trial copy of
/// the app, whose records are not the user's, with the app in front. Each failure says which of the three
/// it was: not taken to Medata, misunderstood, or recorded wrongly.
@Suite(.serialized)
@MainActor
struct SiriScript {
    private static let trial = "rtob.MeData.Trial"
    private let definitions = IntentDefinitions(bundleIdentifier: trial)

    @Test(arguments: ScriptCase.all(from: .bundled))
    func siriTakesItAsSaid(_ line: ScriptCase) async throws {
        XCUIApplication(bundleIdentifier: Self.trial).launch()
        let scenario = scenario(line)
        let subject = try await SiriService.run(scenario: scenario)
        let metrics = try await SiriExpectationEvaluator().metrics(subject: subject, input: scenario)
        let turn = try #require(subject.siriTranscript.turns.first, "Siri gave no answer to: \(line.words)")

        let called = turn.intentInvocations.map(\.value)
        let calls = called.map { "\($0.intent.identifier) \($0.arguments)" }.joined(separator: ", ")
        if metrics[.intentsAllPass]?.value != .passing {
            let fault = called.isEmpty ? "not taken to Medata" : "misunderstood, as \(calls)"
            Issue.record("\(line.words): \(fault)")
        }
        if line.calls.contains(where: { $0.response != nil }), metrics[.siriResponseAllPass]?.value != .passing {
            let expected = line.calls.compactMap(\.response).joined(separator: "`, `")
            Issue.record("\(line.words): recorded wrongly, as the response was `\(turn.response.value)` and not `\(expected)`")
        }
    }

    private func scenario(_ line: ScriptCase) -> SiriScenario {
        SiriScenario {
            UserTurn(line.words) {
                Calls {
                    for call in line.calls { expectation(call) }
                }
                for response in line.calls.compactMap(\.response) {
                    SiriResponse(.contains(response, caseSensitive: false))
                }
            }
        }
    }

    private func expectation(_ call: ScriptCase.Call) -> AppIntentExpectation {
        var values: [(String, any ResolvableIntentValueExpectation)] = call.empty.map { ($0, .isNil) }
        values += call.expected.map { ($0.key, expectation($0.value, of: call.tool)) }
        // Values are given as the call is written, so there is one form for each number of them.
        let expect = definitions.intents[call.tool].expect
        switch values.count {
        case 0: return expect()
        case 1: return expect.dynamicallyCall(withKeywordArguments: [values[0].0: values[0].1])
        case 2: return expect.dynamicallyCall(withKeywordArguments: [values[0].0: values[0].1, values[1].0: values[1].1])
        case 3:
            return expect.dynamicallyCall(withKeywordArguments: [
                values[0].0: values[0].1, values[1].0: values[1].1, values[2].0: values[2].1,
            ])
        default: fatalError("\(call.tool) has more values than the script can expect")
        }
    }

    private func expectation(_ value: ScriptCase.Expected, of tool: String) -> any ResolvableIntentValueExpectation {
        switch value {
        case .whole(let number): return .matches(#Predicate<Int> { $0 == number })
        case .decimal(let number): return .matches(#Predicate<Double> { $0 == number })
        case .option(let option):
            return definitions.enums[tool == "AddInsulinDoseIntent" ? "InsulinKindSpoken" : "ActivityKindSpoken"].makeCase(option)
        case .words(let words):
            // `a muffin` may be handed over as `muffin`; an amount may not be left out or put in.
            let food = words.hasPrefix("a ") ? "(a )?\(words.dropFirst(2))" : words
            return .contains(regex: "(?i)^\(food)$")
        case .time: return .notNil
        }
    }
}
#endif
