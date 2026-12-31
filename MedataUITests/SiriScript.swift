// The script (voice 7.1): every example of `Voice/Requests.json` said to Siri on the phone, against the trial copy
// of the app. `make test-siri` runs it; Siri evaluations do not run in the simulator, where this file is empty.
#if canImport(SiriEvaluations)
import AppIntentsTesting
import Evaluations
import Foundation
import Records
import SiriEvaluations
import Testing
import Voice
import XCTest

/// One scenario for each case of the script, in the description's order, so `undo` and `save` find the records
/// the cases before them wrote. Each expects the request's tool to be called with the example's values, the values
/// not said left empty, and a response holding the record's line.
@Suite(.serialized)
@MainActor
struct SiriScript {
    /// The app the script speaks to: the trial copy, as `make test-siri` names it.
    private static let app = ProcessInfo.processInfo.environment["MEDATA_BUNDLE_ID"] ?? "rtob.MeData"
    private static let definitions = IntentDefinitions(bundleIdentifier: app)

    init() {
        // On screen, Siri offers the app's tools without its name (10.1).
        XCUIApplication(bundleIdentifier: Self.app).activate()
    }

    @Test(arguments: ScriptCase.all())
    func siriTakesTheRequest(_ scriptCase: ScriptCase) async throws {
        let scenario = SiriScenario {
            UserTurn(scriptCase.say) {
                Calls { Self.call(of: scriptCase) }
                if let response = scriptCase.response {
                    SiriResponse(.contains(response, caseSensitive: false))
                }
            }
        }
        let subject = try await SiriService.run(scenario: scenario)
        let metrics = try await SiriExpectationEvaluator().metrics(subject: subject, input: scenario)
        func passes(_ metric: Metric) -> Bool {
            metrics.first { $0.name == metric.name }.map { $0.value == .passing || $0.value == .ignore } ?? true
        }
        let (calledRight, saidRight) = (passes(.intentsAllPass), passes(.siriResponseAllPass))
        guard !calledRight || !saidRight else { return }

        let turn = subject.siriTranscript.turns.first
        let calls = turn?.intentInvocations.map(\.value) ?? []
        let failure: String =
            if calls.isEmpty {
                "no tool was called"
            } else if !calls.contains(where: { $0.intent.identifier == scriptCase.tool }) {
                "another tool was called: \(calls.map(\.intent.identifier).joined(separator: ", "))"
            } else if !calledRight {
                "other values were given: \(calls.map { "\($0.intent.identifier) \($0.arguments.sorted { $0.key < $1.key })" }.joined(separator: "; "))"
            } else {
                "the response lacked the line: \(turn?.response.value ?? "")"
            }
        print("SIRI SCRIPT FAILED: \(scriptCase): \(failure)")
        Issue.record("\(scriptCase): \(failure)")
    }

    /// The tool called with each value the example gives and nothing in the values it does not.
    private static func call(of scriptCase: ScriptCase) -> AppIntentExpectation {
        var pairs: [(String, (any ResolvableIntentValueExpectation)?)] = scriptCase.values.sorted { $0.key < $1.key }.map { name, expected in
            (name, expectation(of: expected, named: name, in: scriptCase))
        }
        pairs += scriptCase.empty.map { ($0, PrimitiveExpectation.isNil) }
        let expect = definitions.intents[scriptCase.tool].expect
        // A tool has at most three values, and the call takes them as a literal.
        switch pairs.count {
        case 0: return expect.dynamicallyCall(withKeywordArguments: [:])
        case 1: return expect.dynamicallyCall(withKeywordArguments: [pairs[0].0: pairs[0].1])
        case 2: return expect.dynamicallyCall(withKeywordArguments: [pairs[0].0: pairs[0].1, pairs[1].0: pairs[1].1])
        default: return expect.dynamicallyCall(withKeywordArguments: [pairs[0].0: pairs[0].1, pairs[1].0: pairs[1].1, pairs[2].0: pairs[2].1])
        }
    }

    private static func expectation(of expected: ScriptCase.Expected, named name: String, in scriptCase: ScriptCase) -> any ResolvableIntentValueExpectation {
        switch expected {
        case .present:
            return PrimitiveExpectation.notNil
        case .contains(let words):
            return PrimitiveExpectation.contains(regex: "(?i)\(NSRegularExpression.escapedPattern(for: words))")
        case .equals(.number(let number)) where name == "value":
            return PredicateExpectation.matches(#Predicate<Double> { $0 == number })
        case .equals(.number(let number)):
            let whole = Int(number)
            return PredicateExpectation.matches(#Predicate<Int> { $0 == whole })
        case .equals(.string(let text)) where name == "kind":
            return AnyAppEnum(typeIdentifier: scriptCase.request == "dose" ? "InsulinKindSpoken" : "ActivityKindSpoken", rawValue: text)
        case .equals(.string(let text)):
            return PrimitiveExpectation.contains(regex: "(?i)\(NSRegularExpression.escapedPattern(for: text))")
        case .equals:
            return PrimitiveExpectation.notNil
        }
    }
}
#endif
