import Foundation
import Testing
@testable import Dosing

/// The working as lines of text (dosing section 7).
struct WorkingLinesTests {
    private let zone = TimeZone(identifier: "GMT")!

    private func lines(_ inputs: DoseInputs, zone: TimeZone? = nil, tier: String? = nil, markers: [String] = []) throws -> [WorkingLine] {
        WorkingLines.make(try #require(DoseCalculator.calculate(inputs)), zone: zone ?? self.zone, tier: tier, markers: markers)
    }

    private func line(_ kind: WorkingLine.Kind, _ inputs: DoseInputs) throws -> WorkingLine? {
        try lines(inputs).first { $0.kind == kind }
    }

    private func result(_ inputs: DoseInputs) throws -> String {
        try #require(try line(.result, inputs)).text
    }

    // MARK: The whole

    @Test func theWorkedTableAsLines() throws {
        #expect(try lines(.workedTable) == [
            WorkingLine(.coverage, "Meal coverage", units: "12.0", ["60 g · 5.0 g/U default · breakfast"]),
            WorkingLine(.reduction, "Activity reduction", units: "−1.2", ["10 %", "Run 06:30"]),
            WorkingLine(.correction, "Glucose correction", units: "+1.4", [
                "9.5 mmol/L cgm at 07:25", "target 6.0 mmol/L", "2.5 mmol/L per U · breakfast",
            ]),
            WorkingLine(.remaining, "Insulin remaining", units: "−1.8", ["4 U at 05:30 · × 0.450"]),
            WorkingLine(.uncovered, "Carbohydrate not yet covered", units: "+0.9", ["20 g at 05:30 · 10.0 g/U default · × 0.450"]),
            WorkingLine(.result, "12.0 − 1.2 + 1.4 − 1.8 + 0.9 = 11.3 → 11 U"),
        ])
    }

    // MARK: Coverage (7.1, 7.2)

    @Test func aRatioTheUserHasSetIsNotMarkedDefault() throws {
        let line = try line(.coverage, .workedTable.with { $0.settings.ratios[.breakfast] = units(5) })
        #expect(line?.details == ["60 g · 5.0 g/U · breakfast"])
    }

    @Test func aCorrectionHasNoCoverageLine() throws {
        #expect(try line(.coverage, .workedTable.with { $0.subject = nil }) == nil)
        #expect(try result(.workedTable.with { $0.subject = nil }) == "−0.1 + 1.4 − 1.8 + 0.9 = 0.4 → 0 U")
    }

    @Test func aSubjectOfNothingStillShowsItsCoverage() throws {
        #expect(try line(.coverage, .workedTable.with { $0.subject?.grams = 0 })?.units == "0.0")
    }

    // MARK: Reduction (7.4)

    @Test func theReductionNamesEachActivityWithItsPercentage() throws {
        let line = try line(.reduction, .workedTable.with {
            $0.settings.reductions = [.run: 10, .waterPolo: 30, .walk: 5]
            $0.activities = [
                activity(.waterPolo, at: at(18, 30, day: -1), id: 201), activity(.run, at: at(6), id: 202), activity(.waterPolo, at: at(6, 45), id: 203),
            ]
        })
        #expect(line?.units == "−3.6")
        // One that ended on another day has its date.
        #expect(line?.details == ["30 %", "Water polo 14 Jan 2027, 18:30", "Water polo 06:45"])
    }

    @Test func aReductionOfNothingHasNoLine() throws {
        #expect(try line(.reduction, .workedTable.with { $0.activities = [] }) == nil)
        // The percentage applies, to a correction that is negative.
        #expect(try line(.reduction, .workedTable.with {
            $0.subject = nil
            $0.glucose = reading(4, at: at(7, 25))
        }) == nil)
    }

    // MARK: Correction and what is absent (7.3, 7.6)

    @Test func theCorrectionNamesTheReadingTheTargetAndTheSensitivity() throws {
        let line = try line(.correction, .workedTable.with { $0.glucose = reading(4.6, at: at(7, 20), provenance: .bgl) })
        #expect(line?.units == "−0.6")
        #expect(line?.details == ["4.6 mmol/L bgl at 07:20", "target 6.0 mmol/L", "2.5 mmol/L per U · breakfast"])
    }

    @Test func aCorrectionOfNothingHasNoLine() throws {
        #expect(try line(.correction, .workedTable.with { $0.glucose = reading(6, at: at(7, 25)) }) == nil)
    }

    @Test func eachAbsentInputIsNamed() throws {
        #expect(try lines(.correction()).map(\.text) == ["no target", "no sensitivity", "no reading in 30 min", "0.0 → 0 U"])
        #expect(try lines(.workedTable.with { $0.glucose = nil }).filter { $0.kind == .absent }.map(\.text) == ["no reading in 30 min"])
        #expect(try line(.absent, .workedTable) == nil)
    }

    // MARK: The two sums (7.10, 7.13)

    @Test func insulinRemainingHasALineForEachBolus() throws {
        let line = try line(.remaining, .workedTable.with { $0.boluses = [bolus(6, at: at(7), id: 2), bolus(4, at: at(5, 30), id: 1)] })
        #expect(line?.units == "−7.4")
        #expect(line?.details == ["4 U at 05:30 · × 0.450", "6 U at 07:00 · × 0.930"])
    }

    @Test func carbohydrateNotYetCoveredHasALineForEachItem() throws {
        let line = try line(.uncovered, .workedTable.with {
            $0.settings.ratios[.breakfast] = units(7.5)
            $0.carbohydrate = [intake(20, at: at(5, 30)), intake(30, at: at(7), id: 102)]
        })
        // The snack 0.9 and the 30 g after the run, 4.0 less its 10 per cent, at 0.930.
        #expect(line?.units == "+4.2")
        #expect(line?.details == ["20 g at 05:30 · 10.0 g/U default · × 0.450", "30 g at 07:00 · 7.5 g/U · −10 % · × 0.930"])
    }

    @Test func anAssumedUsualMealSaysSo() throws {
        let line = try line(.uncovered, DoseInputs(
            subject: nil, reference: at(9, 40), settings: DoseSettings(usualMeal: UsualMeal(startMinute: 420, endMinute: 510, grams: 40)),
            boluses: [bolus(6, at: at(7, 40))]
        ))
        #expect(line?.details == ["assumed usual meal 40 g · 6 U at 07:40 · 5.0 g/U default · × 0.450"])
    }

    @Test func aSumOfNothingHasNoLine() throws {
        let inputs = DoseInputs.workedTable.with {
            $0.boluses = []
            $0.carbohydrate = []
        }
        #expect(try line(.remaining, inputs) == nil)
        #expect(try line(.uncovered, inputs) == nil)
    }

    // MARK: No bolus recorded (7.11, 7.12)

    @Test func eachMealWithNoBolusHasALineThatNamesIt() throws {
        let inputs = DoseInputs.correction(at: at(15)).with { $0.carbohydrate = [intake(60, at: at(13, 5)), intake(12, at: at(14), id: 102)] }
        let named = try lines(inputs).filter { if case .unbolused = $0.kind { true } else { false } }
        #expect(named == [
            WorkingLine(.unbolused(DoseWorking.Unbolused(id: id(101), grams: 60, time: at(13, 5))), "no bolus recorded for 60 g at 13:05"),
            WorkingLine(.unbolused(DoseWorking.Unbolused(id: id(102), grams: 12, time: at(14))), "no bolus recorded for 12 g at 14:00"),
        ])
    }

    // MARK: The result (7.1, 7.5, 7.8)

    @Test func theResultLineIsTheArithmeticAndTheRounding() throws {
        #expect(try result(DoseInputs(
            subject: Subject(id: nil, time: at(13), grams: 120), reference: at(13), settings: DoseSettings(reductions: [.run: 12]),
            activities: [activity(.run, at: at(9))]
        )) == "12.0 − 1.4 = 10.6 → 11 U")
    }

    @Test func aTermAloneIsTheResult() throws {
        #expect(try result(DoseInputs(subject: Subject(id: nil, time: at(13), grams: 35), reference: at(13), settings: DoseSettings())) == "3.5 → 4 U")
    }

    @Test func whatTheFloorRemovedIsShownOnlyWhereItApplied() throws {
        let below = DoseInputs(
            subject: Subject(id: nil, time: at(13), grams: 20), reference: at(13), settings: DoseSettings(), boluses: [bolus(5, at: at(13))]
        )
        #expect(try line(.removed, below) == WorkingLine(.removed, "Raised to 0 U", units: "+3.0"))
        #expect(try result(below) == "2.0 − 5.0 + 3.0 = 0.0 → 0 U")
        #expect(try line(.removed, .workedTable) == nil)
    }

    @Test func aResultAboveSixtyIsShownExactly() throws {
        let inputs = DoseInputs(subject: Subject(id: nil, time: at(13), grams: 612), reference: at(13), settings: DoseSettings())
        #expect(try result(inputs) == "61.2 → 61 U")
    }

    /// Each line's figure, and each term of the result line, add up to the result (7.1).
    @Test(arguments: DosePropertyTests.seeds)
    func theLinesAddUpToTheResult(seed: UInt64) throws {
        for (_, working) in DosePropertyTests.inputs(seed: seed) {
            let lines = WorkingLines.make(working, zone: zone, tier: nil, markers: [])
            #expect(try lines.compactMap(\.units).reduce(0) { try $0 + raw($1) } == working.result.raw)
            #expect(!lines.contains { ["+0.0", "−0.0"].contains($0.units) })

            let text = try #require(lines.last { $0.kind == .result }).text
            let parts = text.replacing(" + ", with: " +").replacing(" − ", with: " −").split(separator: " → ").map(String.init)
            #expect(parts.count == 2)
            #expect(parts.last == "\(working.suggested) U")
            let sides = try #require(parts.first).split(separator: " = ").map(String.init)
            #expect(try raw(try #require(sides.last)) == working.result.raw)
            #expect(try sides[0].split(separator: " ").reduce(0) { try $0 + raw(String($1)) } == working.result.raw)
        }
    }

    /// The tenths a figure shows, with its sign.
    private func raw(_ figure: String) throws -> Int {
        let match = try #require(figure.wholeMatch(of: /([+−]?)(\d+)\.(\d)/), "\(figure)")
        let count = try #require(Int(match.2)) * 10 + (try #require(Int(match.3)))
        return match.1 == "−" ? -count : count
    }

    // MARK: Tier, markers and times (7.7)

    @Test func theTierAndTheMarkersAreShownOnlyWhenPassedIn() throws {
        let plain = try lines(.workedTable)
        #expect(!plain.contains { $0.kind == .tier || $0.kind == .marker })
        #expect(try lines(.workedTable, tier: "Moderate", markers: ["corrected", "sonnet5.5"]) == plain + [
            WorkingLine(.tier, "Moderate"), WorkingLine(.marker, "corrected"), WorkingLine(.marker, "sonnet5.5"),
        ])
    }

    @Test func timesAreInTheZonePassedIn() throws {
        let lines = try lines(.workedTable, zone: TimeZone(identifier: "Asia/Kolkata"))
        #expect(lines.flatMap(\.details).contains("9.5 mmol/L cgm at 12:55"))
        #expect(lines.flatMap(\.details).contains("4 U at 11:00 · × 0.450"))
        #expect(lines.flatMap(\.details).contains("Run 12:00"))
    }
}
