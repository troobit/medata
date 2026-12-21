import Foundation
import Testing
@testable import Dosing

/// The working as lines of text (dosing section 7): one test per row of the design's working table.
struct WorkingLinesTests {
    private static let utc = TimeZone(identifier: "UTC") ?? .gmt

    private func lines(_ inputs: DoseInputs, zone: TimeZone = utc, tier: String? = nil, markers: [String] = []) throws -> [WorkingLine] {
        WorkingLines.make(try #require(DoseCalculator.calculate(inputs)), zone: zone, tier: tier, markers: markers)
    }

    private func texts(_ lines: [WorkingLine], _ kind: WorkingLine.Kind) -> [String] {
        lines.filter { $0.kind == kind }.map(\.text)
    }

    // MARK: The worked table, whole

    @Test func theWorkedTableReadsLineByLine() throws {
        #expect(try lines(DoseFixture.worked) == [
            WorkingLine(.coverage, "60 g · breakfast 5.0 g/U default", units: Tenths(raw: 120)),
            WorkingLine(.reduction, "10 % · run at 06:30", units: Tenths(raw: 12)),
            WorkingLine(.correction, "9.5 cgm at 07:25 · target 6.0 · breakfast 2.5 mmol/L per U", units: Tenths(raw: 14)),
            WorkingLine(.remaining, "insulin remaining", units: Tenths(raw: 18)),
            WorkingLine(.item, "4 U at 05:30 × 0.450"),
            WorkingLine(.uncovered, "carbohydrate not yet covered", units: Tenths(raw: 9)),
            WorkingLine(.item, "20 g ÷ 10.0 g/U × 0.450"),
            WorkingLine(.result, "12.0 − 1.2 + 1.4 − 1.8 + 0.9 = 11.3 → 11 U"),
        ])
    }

    // MARK: Meal coverage (7.1, 7.2)

    @Test func mealCoverageIsShownForASubjectWithItsGramsBandAndRatio() throws {
        var inputs = DoseFixture.plain
        inputs.settings.ratios = [.lunch: Tenths(raw: 85)]
        #expect(try lines(inputs).first == WorkingLine(.coverage, "60 g · lunch 8.5 g/U", units: Tenths(raw: 71)))
    }

    @Test func aRatioTheUserHasNotSetIsMarkedDefault() throws {
        #expect(try texts(lines(DoseFixture.plain), .coverage) == ["60 g · lunch 10.0 g/U default"])
    }

    @Test func aCorrectionHasNoCoverageLine() throws {
        #expect(try texts(lines(DoseFixture.correction()), .coverage).isEmpty)
    }

    @Test func aSubjectOfZeroGramsStillHasItsCoverageLine() throws {
        var inputs = DoseFixture.plain
        inputs.subject?.grams = 0
        #expect(try lines(inputs) == [
            WorkingLine(.coverage, "0 g · lunch 10.0 g/U default", units: .zero),
            WorkingLine(.absent, "no target"), WorkingLine(.absent, "no sensitivity"), WorkingLine(.absent, "no reading in 30 min"),
            WorkingLine(.result, "0.0 → 0 U"),
        ])
    }

    // MARK: Activity reduction (7.4)

    @Test func theReductionLineHoldsThePercentageAndEachKeptActivitysKindAndTime() throws {
        var inputs = DoseFixture.plain
        inputs.settings.reductions = ["water polo": 20, "swim": 20, "walk": 5]
        inputs.activities = [activity(1, "water polo", at(9, 5)), activity(2, "swim", at(19, 30).adding(minutes: -1440)), activity(3, "walk", at(12, 0))]
        let reduction = try #require(try lines(inputs).first { $0.kind == .reduction })
        #expect(reduction == WorkingLine(.reduction, "20 % · swim at 19:30 · water polo at 09:05", units: Tenths(raw: 12)))
    }

    @Test func aReductionOfZeroHasNoLine() throws {
        var inputs = DoseFixture.plain
        inputs.activities = [activity(1, "walk", at(12, 0))]
        #expect(try texts(lines(inputs), .reduction).isEmpty)
    }

    // MARK: Glucose correction and absent inputs (7.3, 7.6)

    @Test func theCorrectionLineHoldsTheReadingItsTimeAndProvenanceTheTargetTheBandAndItsSensitivity() throws {
        var inputs = DoseFixture.correction(glucose: 124)
        inputs.glucose?.provenance = .bgl
        #expect(try lines(inputs) == [
            WorkingLine(.correction, "12.4 bgl at 12:55 · target 6.0 · lunch 2.0 mmol/L per U", units: Tenths(raw: 32)),
            WorkingLine(.result, "3.2 → 3 U"),
        ])
    }

    @Test func aNegativeCorrectionIsShownWithItsSign() throws {
        var inputs = DoseFixture.correction(glucose: 40)
        inputs.subject = Subject(time: inputs.reference, grams: 60)
        let lines = try lines(inputs)
        #expect(lines.first { $0.kind == .correction }?.units == Tenths(raw: -10))
        #expect(texts(lines, .result) == ["6.0 − 1.0 = 5.0 → 5 U"])
    }

    @Test func aCorrectionOfZeroHasNoLine() throws {
        #expect(try lines(DoseFixture.correction(glucose: 60)) == [WorkingLine(.result, "0.0 → 0 U")])
    }

    @Test(arguments: [(AbsentInput.target, "no target"), (.sensitivity, "no sensitivity"), (.reading, "no reading in 30 min")])
    func eachAbsentInputIsNamedVerbatim(absent: AbsentInput, text: String) throws {
        var inputs = DoseFixture.correction()
        switch absent {
        case .target: inputs.settings.target = nil
        case .sensitivity: inputs.settings.sensitivities = [:]
        case .reading: inputs.glucose = nil
        }
        let lines = try lines(inputs)
        #expect(texts(lines, .absent) == [text])
        #expect(texts(lines, .correction).isEmpty)
    }

    // MARK: Net insulin on board (7.13, 7.10)

    @Test func insulinRemainingHasOneSubLinePerBolusWithItsUnitsTimeAndFractionToThreePlaces() throws {
        var inputs = DoseFixture.plain
        inputs.boluses = [bolus(1, 4, at(11, 0)), bolus(2, 12, at(12, 30)), bolus(3, 2, at(6, 0))]
        let lines = try lines(inputs)
        let start = try #require(lines.firstIndex { $0.kind == .remaining })
        #expect(Array(lines[start...(start + 2)]) == [
            WorkingLine(.remaining, "insulin remaining", units: Tenths(raw: 130)),
            WorkingLine(.item, "4 U at 11:00 × 0.450"),
            WorkingLine(.item, "12 U at 12:30 × 0.930"),
        ])
        #expect(texts(lines, .item).count == 2)
    }

    @Test func carbohydrateNotYetCoveredHasOneSubLinePerItemWithItsGramsRatioReductionAndFraction() throws {
        var inputs = DoseFixture.plain
        inputs.settings.ratios = [.lunch: Tenths(raw: 80)]
        inputs.settings.reductions = ["run": 25]
        inputs.carbohydrate = [intake(1, 40, at(11, 0)), intake(2, 30, at(10, 0))]
        inputs.activities = [activity(3, "run", at(10, 30))]
        let lines = try lines(inputs)
        #expect(texts(lines, .item) == ["30 g ÷ 5.0 g/U × 0.208", "40 g ÷ 8.0 g/U − 25 % × 0.450"])
        #expect(lines.first { $0.kind == .uncovered }?.text == "carbohydrate not yet covered")
    }

    @Test func anAssumedItemReadsVerbatim() throws {
        var inputs = DoseFixture.correction()
        inputs.reference = at(9, 0)
        inputs.settings.usualMeal = UsualMeal(startMinute: 420, endMinute: 540, grams: 40)
        inputs.boluses = [bolus(1, 6, at(7, 40))]
        let fraction = String(format: "%.3f", InsulinCurve.fractionRemaining(minutes: 80))
        #expect(try texts(lines(inputs), .item) == ["6 U at 07:40 × \(fraction)", "assumed usual meal 40 g · 6 U at 07:40"])
    }

    @Test func aTermOfZeroHasNoLine() throws {
        var inputs = DoseFixture.plain
        // 1 U at 359 minutes rounds to 0.0, and 0 g adds nothing.
        inputs.boluses = [bolus(1, 1, at(7, 1))]
        inputs.carbohydrate = [intake(2, 0, at(12, 0))]
        #expect(try lines(inputs).map(\.kind) == [.coverage, .absent, .absent, .absent, .result])
    }

    // MARK: No bolus recorded (7.11, 7.12)

    @Test func anUnbolusedLineReadsVerbatimAndCarriesTheSubjectsIdentityAndTime() throws {
        var inputs = DoseFixture.correction()
        inputs.reference = at(15, 0)
        inputs.glucose = nil
        inputs.carbohydrate = [intake(1, 60, at(13, 5))]
        let lines = try lines(inputs)
        #expect(lines.contains(WorkingLine(.unbolused(subject: id(1), time: at(13, 5).instant), "no bolus recorded for 60 g at 13:05")))
    }

    // MARK: Removed and result (7.5, 7.1, 7.8)

    @Test func theResultLineReadsVerbatim() throws {
        var inputs = DoseFixture.plain
        inputs.subject?.grams = 120
        // (4.6 − 6.0) ÷ 1.0 = −1.4
        inputs.settings.sensitivities = [.lunch: Tenths(raw: 10)]
        inputs.settings.target = Tenths(raw: 60)
        inputs.glucose = reading(46, at(12, 50))
        #expect(try texts(lines(inputs), .result) == ["12.0 − 1.4 = 10.6 → 11 U"])
    }

    @Test func aRemovedAmountShowsOnlyWhereTheFloorApplied() throws {
        var inputs = DoseFixture.correction(glucose: 40)
        inputs.boluses = [bolus(1, 3, inputs.reference)]
        #expect(try lines(inputs) == [
            WorkingLine(.correction, "4.0 cgm at 12:55 · target 6.0 · lunch 2.0 mmol/L per U", units: Tenths(raw: -10)),
            WorkingLine(.remaining, "insulin remaining", units: Tenths(raw: 30)),
            WorkingLine(.item, "3 U at 13:00 × 1.000"),
            WorkingLine(.removed, "removed", units: Tenths(raw: 40)),
            WorkingLine(.result, "−1.0 − 3.0 + 4.0 = 0.0 → 0 U"),
        ])
        #expect(try texts(lines(DoseFixture.worked), .removed).isEmpty)
    }

    @Test func aResultAbove60UnitsShowsTheExactFigure() throws {
        var inputs = DoseFixture.plain
        inputs.subject?.grams = 999
        #expect(try texts(lines(inputs), .result) == ["99.9 → 100 U"])
    }

    @Test(arguments: 0..<200)
    func theResultLinesTermsSumToItsFigure(seed: Int) throws {
        var random = SeededRandom(seed: UInt64(seed))
        let working = try #require(DoseCalculator.calculate(DoseInputs.random(&random)))
        let lines = WorkingLines.make(working, zone: Self.utc)
        let result = try #require(texts(lines, .result).first)

        // `a − b + c = figure → N U`, or `figure → N U` with one term or none.
        let sides = result.components(separatedBy: " → ")
        let parts = sides[0].components(separatedBy: " = ")
        let figure = try #require(tenths(parts[parts.count - 1]))
        var sum = 0, sign = 1
        for token in parts[0].split(separator: " ") {
            switch token {
            case "+": sign = 1
            case "−": sign = -1
            default:
                sum += sign * (try #require(tenths(String(token))))
                sign = 1
            }
        }
        #expect(sum == figure)
        #expect(figure == working.result.raw)
        #expect(sides[1] == "\(working.suggested) U")
        // The lines shown with a figure are the same terms.
        let shown = lines.compactMap { line -> Int? in
            guard let units = line.units?.raw else { return nil }
            return line.kind == .reduction || line.kind == .remaining ? -units : units
        }
        #expect(shown.reduce(0, +) == figure)
    }

    /// `12.0` or `−1.4` as tenths.
    private func tenths(_ text: String) -> Int? {
        let digits = text.replacingOccurrences(of: "−", with: "").replacingOccurrences(of: ".", with: "")
        return Int(digits).map { text.hasPrefix("−") ? -$0 : $0 }
    }

    // MARK: Tier, markers and the zone (7.7)

    @Test func theTierAndMarkersAppearOnlyWhenPassedIn() throws {
        let plain = try lines(DoseFixture.plain)
        #expect(texts(plain, .tier).isEmpty && texts(plain, .marker).isEmpty)

        let passed = try lines(DoseFixture.plain, tier: "medium", markers: ["sauce", "mixed dish"])
        #expect(Array(passed.suffix(3)) == [WorkingLine(.tier, "medium"), WorkingLine(.marker, "sauce"), WorkingLine(.marker, "mixed dish")])
        #expect(Array(passed.dropLast(3)) == plain)
    }

    @Test func timesAreInTheZonePassedInWhateverOffsetTheRecordHolds() throws {
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let lines = try lines(DoseFixture.worked, zone: kolkata)
        #expect(texts(lines, .reduction) == ["10 % · run at 12:00"])
        #expect(texts(lines, .correction) == ["9.5 cgm at 12:55 · target 6.0 · breakfast 2.5 mmol/L per U"])
        #expect(texts(lines, .item).first == "4 U at 11:00 × 0.450")
    }
}
