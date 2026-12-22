import Foundation
import Records
import Testing
@testable import Dosing

/// What this version of the rule gives for stored inputs (dosing 9.6), one file a case under
/// `Golden/v<version>/`, one value a line so that a change reads in a diff. A snapshot names the version it was made by, so a rule that gives another
/// answer must have another version.
///
/// To add a case, or the files of a new version, add it to `cases` and run
/// `MEDATA_WRITE_GOLDEN=1 swift test --filter GoldenTests`. A file already there is never replaced.
struct GoldenTests {
    private struct Golden: Codable {
        let inputs: DoseInputs
        let working: DoseWorking?
    }

    private static let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Golden/v\(DoseRule.version)")

    private static let cases: [String: DoseInputs] = [
        "worked-table": .workedTable,
        "correction": .workedTable.with { $0.subject = nil },
        "correction-with-nothing-set": .correction(),
        "subject-with-no-total": .workedTable.with { $0.subject?.grams = nil },
        "stacked-boluses-below-zero": .workedTable.with { inputs in
            inputs.subject?.grams = 15
            inputs.boluses = [bolus(6, at: at(6, 45), id: 1), bolus(5, at: at(7, 10), id: 2)]
        },
        "usual-meal-and-an-unbolused-lunch": DoseInputs(
            subject: Subject(id: nil, time: at(12, 50), grams: 35), reference: at(13, 0),
            settings: DoseSettings(
                ratios: [.breakfast: units(6), .lunch: units(8.5)], sensitivities: [.lunch: units(2.2)], target: units(5.5),
                reductions: [.swim: 25, .walk: 5], lookbackHours: 24, usualMeal: UsualMeal(startMinute: 420, endMinute: 510, grams: 40)
            ),
            glucose: reading(12.4, at: at(12, 48), provenance: .bgl), boluses: [bolus(6, at: at(7, 40))],
            carbohydrate: [intake(28, at: at(11, 5))], activities: [activity(.swim, at: at(10)), activity(.walk, at: at(12), id: 202)]
        ),
        "treated-low": DoseInputs(
            subject: nil, reference: at(4, 40, offset: 60),
            settings: DoseSettings(sensitivities: [.overnight: units(3)], target: units(6)), glucose: reading(4.1, at: at(4, 38, offset: 60)),
            boluses: [bolus(5, at: at(23, day: -1, offset: 60))], carbohydrate: [intake(25, at: at(4, 10, offset: 60))]
        ),
    ].merging(
        // Whatever the named cases do not reach.
        (1...4).map { seed in
            var generator = Seeded(UInt64(seed))
            return ("random-\(seed)", DoseInputs.random(using: &generator))
        }
    ) { first, _ in first }

    @Test func theRuleGivesWhatItsVersionGave() throws {
        if ProcessInfo.processInfo.environment["MEDATA_WRITE_GOLDEN"] != nil {
            try write()
        }
        // A case that was renamed or removed leaves no file behind.
        let files = try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
        #expect(Set(files.map(\.lastPathComponent)) == Set(Self.cases.keys.map { "\($0).json" }))
        for name in Self.cases.keys.sorted() {
            let file = Self.folder.appending(path: "\(name).json")
            let text = try #require(try? String(contentsOf: file, encoding: .utf8), "no golden file for \(name) at version \(DoseRule.version)")
            let golden = try DoseJSON.decode(Golden.self, from: text)
            let working = DoseCalculator.calculate(golden.inputs)
            #expect(working == golden.working, "\(name): the rule gives another answer. Raise DoseRule.version and write new golden files.")
            // The stored text holds every field, in a stable order.
            #expect(try Self.text(Golden(inputs: golden.inputs, working: working)) == text, "\(name): the JSON of a calculation has changed")
            // The example of the requirements is held at every version.
            if name == "worked-table" {
                #expect(golden.inputs == .workedTable)
                #expect(working?.suggested == 11)
            }
        }
    }

    private func write() throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        for (name, inputs) in Self.cases {
            let file = Self.folder.appending(path: "\(name).json")
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            let golden = Golden(inputs: inputs, working: DoseCalculator.calculate(inputs))
            try Data(try Self.text(golden).utf8).write(to: file)
        }
    }

    private static func text(_ golden: Golden) throws -> String {
        try DoseJSON.encode(golden, pretty: true) + "\n"
    }
}
