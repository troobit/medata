import Foundation
import Testing
@testable import Dosing

/// The dose rule, one test per rule (dosing sections 1 to 5; 7.5, 7.8, 7.11). The usual meal, the
/// properties and the golden files are in `DoseRuleTests`.
struct DoseCalculatorTests {
    private func calculate(_ inputs: DoseInputs) throws -> DoseWorking {
        try #require(DoseCalculator.calculate(inputs))
    }

    // MARK: The worked table

    @Test func theWorkedTableGivesItsSevenRows() throws {
        let working = try calculate(DoseFixture.worked)

        #expect(working.coverage == .init(grams: 60, band: .breakfast, ratio: Tenths(raw: 50), ratioIsDefault: true, units: Tenths(raw: 120)))
        #expect(working.reduction.units == Tenths(raw: 12))
        #expect(working.reduction.percent == 10)
        #expect(working.reduction.activities == DoseFixture.worked.activities)
        #expect(working.correction.units == Tenths(raw: 14))
        #expect(working.correction.reading?.seq == 1)
        #expect(working.correction.absent.isEmpty)
        #expect(working.remaining.units == Tenths(raw: 18))
        #expect(working.remaining.items.map(\.units) == [4])
        #expect(abs(working.remaining.items[0].fraction - 0.4498) < 0.0001)
        #expect(working.uncovered.units == Tenths(raw: 9))
        // The run ended after the intake, so the intake's own reduction is 0 and it needed 2.0 U
        // at the overnight ratio.
        let item = try #require(working.uncovered.items.first)
        #expect(item.source == .stored(id(2)))
        #expect((item.band, item.ratio, item.ratioIsDefault, item.reductionPercent, item.needed) == (.overnight, Tenths(raw: 100), true, 0, Tenths(raw: 20)))
        #expect(working.unbolused.isEmpty)
        #expect(working.sum == Tenths(raw: 113))
        #expect(working.removed == .zero)
        #expect(working.result == Tenths(raw: 113))
        #expect(working.suggested == 11)
        #expect(working.ruleVersion == DoseRule.version)
        #expect(working.subject == DoseFixture.worked.subject)
        #expect(working.reference == DoseFixture.worked.reference)
    }

    // MARK: Subject and correction (1.3)

    @Test func aSubjectWithAnAbsentTotalGivesNoSuggestedDose() {
        var inputs = DoseFixture.worked
        inputs.subject?.grams = nil
        #expect(DoseCalculator.calculate(inputs) == nil)
    }

    @Test func aCorrectionHasNoCoverage() throws {
        let working = try calculate(DoseFixture.correction())
        #expect(working.coverage == nil)
        #expect(terms(working) == [0, 0, 20, 0, 0])
        #expect(working.suggested == 2)
    }

    // MARK: Absent inputs (1.4, 4.4)

    @Test(arguments: [AbsentInput.target, .sensitivity, .reading])
    func eachAbsentInputAloneGivesNoCorrectionIsNamedAndLeavesTheOtherTerms(absent: AbsentInput) throws {
        var inputs = DoseFixture.worked
        switch absent {
        case .target: inputs.settings.target = nil
        case .sensitivity: inputs.settings.sensitivities[.breakfast] = nil
        case .reading: inputs.glucose = nil
        }

        let working = try calculate(inputs)

        #expect(working.correction.absent == [absent])
        #expect(terms(working) == [120, 12, 0, 18, 9])
        #expect(working.sum == Tenths(raw: 99))
    }

    @Test func withNothingSetAllThreeAreNamedInOrder() throws {
        #expect(try calculate(DoseFixture.plain).correction.absent == [.target, .sensitivity, .reading])
    }

    /// The sensitivity is the reference instant's band's, not the subject's.
    @Test func theSensitivityIsThatOfTheBandOfTheReferenceInstant() throws {
        var inputs = DoseFixture.correction()
        inputs.subject = Subject(time: at(10, 0), grams: 50)
        let working = try calculate(inputs)
        #expect(working.coverage?.band == .breakfast)
        #expect(working.correction.band == .lunch)
        #expect(working.correction.units == Tenths(raw: 20))
    }

    // MARK: The reading (4.1)

    @Test(arguments: [(30.0, true), (31, false), (0, true), (-1, false), (30.0 + 1.0 / 60, false)])
    func aReadingIsUsedFromTheReferenceInstantBackTo30Minutes(age: Double, used: Bool) throws {
        var inputs = DoseFixture.correction()
        inputs.glucose = reading(100, inputs.reference.adding(minutes: -age), seq: 7)

        let working = try calculate(inputs)

        #expect(working.correction.reading?.seq == (used ? 7 : nil))
        #expect(working.correction.units == Tenths(raw: used ? 20 : 0))
        #expect(working.correction.absent == (used ? [] : [.reading]))
    }

    // MARK: Negative terms and the floor (5.6, 7.5, 1.2)

    @Test func aNegativeCorrectionCountsInFullAgainstUncoveredCarbohydrate() throws {
        var inputs = DoseFixture.correction(glucose: 40)   // (4.0 − 6.0) ÷ 2.0 = −1.0
        inputs.carbohydrate = [intake(1, 30, inputs.reference)]   // 3.0 U, all of it still to cover

        let working = try calculate(inputs)

        #expect(terms(working) == [0, 0, -10, 0, 30])
        #expect(working.sum == Tenths(raw: 20))
        #expect(working.suggested == 2)
    }

    @Test func aNegativeSumGivesZeroWithTheAmountRemovedAndNoTermIsLimitedBeforeTheSum() throws {
        var inputs = DoseFixture.correction(glucose: 40)
        inputs.subject = Subject(time: inputs.reference, grams: 5)   // 0.5 U
        inputs.boluses = [bolus(1, 3, inputs.reference)]

        let working = try calculate(inputs)

        #expect(terms(working) == [5, 0, -10, 30, 0])
        #expect(working.sum == Tenths(raw: -35))
        #expect(working.removed == Tenths(raw: 35))
        #expect(working.result == .zero)
        #expect(working.suggested == 0)
    }

    @Test func aResultAbove60UnitsIsNotCapped() throws {
        var inputs = DoseFixture.plain
        inputs.subject?.grams = 999
        let working = try calculate(inputs)
        #expect(working.result == Tenths(raw: 999))
        #expect(working.suggested == 100)
    }

    // MARK: Activity reduction (3.2 to 3.4)

    @Test(arguments: [(100, 4), (60, 0), (40, 0)])
    func aCorrectionIsReducedByThePercentageOnlyWherePositive(glucose: Int, reduction: Int) throws {
        var inputs = DoseFixture.correction(glucose: glucose)
        inputs.settings.reductions = ["swim": 20]
        inputs.activities = [activity(1, "swim", at(9, 0))]

        let working = try calculate(inputs)

        #expect(working.reduction.units == Tenths(raw: reduction))
        #expect(working.reduction.percent == 20)
    }

    @Test func aCorrectionWithAnAbsentGlucoseTermHasNoReduction() throws {
        var inputs = DoseFixture.correction()
        inputs.settings.reductions = ["swim": 20]
        inputs.activities = [activity(1, "swim", at(9, 0))]
        inputs.glucose = nil
        #expect(try calculate(inputs).reduction.units == .zero)
    }

    @Test func twoKindsInTheLookbackApplyTheGreaterPercentageOnce() throws {
        var inputs = DoseFixture.plain
        inputs.settings.reductions = ["swim": 20, "run": 10, "walk": 20]
        inputs.activities = [
            activity(1, "run", at(9, 0)), activity(2, "swim", at(8, 0)), activity(3, "swim", at(7, 0)),
            activity(4, "walk", at(6, 0)), activity(5, "gym", at(5, 0)),
        ]

        let working = try calculate(inputs)

        #expect(working.reduction.percent == 20)
        #expect(working.reduction.units == Tenths(raw: 12))
        // The kept activities are those whose kind has that percentage, oldest first.
        #expect(working.reduction.activities.map(\.id) == [id(4), id(3), id(2)])
        #expect(working.reduction.lookbackHours == 36)
    }

    @Test(arguments: [(0.0, true), (-0.001, false), (0.001, true)])
    func anActivityAtTheStartOfTheLookbackCountsAndOneAMillisecondEarlierDoesNot(seconds: Double, counts: Bool) throws {
        var inputs = DoseFixture.plain
        inputs.settings.reductions = ["run": 50]
        inputs.settings.lookbackHours = 2
        let start = LocalInstant(inputs.reference.instant - 2 * 3600 + seconds, utcOffsetMinutes: 0)
        inputs.activities = [activity(1, "run", start)]
        #expect(try calculate(inputs).reduction.units == Tenths(raw: counts ? 30 : 0))
    }

    @Test(arguments: [(0.0, true), (0.001, false)])
    func anActivityAtTheReferenceInstantCountsAndOneAfterItDoesNot(seconds: Double, counts: Bool) throws {
        var inputs = DoseFixture.plain
        inputs.settings.reductions = ["run": 50]
        inputs.activities = [activity(1, "run", LocalInstant(inputs.reference.instant + seconds, utcOffsetMinutes: 0))]
        #expect(try calculate(inputs).reduction.units == Tenths(raw: counts ? 30 : 0))
    }

    @Test func anActivityOfAKindWithNoReductionKeepsNothing() throws {
        var inputs = DoseFixture.plain
        inputs.activities = [activity(1, "walk", at(12, 0))]
        let working = try calculate(inputs)
        #expect(working.reduction.percent == 0)
        #expect(working.reduction.activities.isEmpty)
    }

    // MARK: Insulin remaining (5.3)

    @Test(arguments: [(0.0, 100), (359, 0), (360, nil), (-1, nil), (120, 45)])
    func aBolusCountsFromTheReferenceInstantBackToJustUnder360Minutes(age: Double, tenths: Int?) throws {
        var inputs = DoseFixture.plain
        inputs.boluses = [bolus(1, 10, inputs.reference.adding(minutes: -age))]

        let working = try calculate(inputs)

        #expect(working.remaining.items.count == (tenths == nil ? 0 : 1))
        #expect(working.remaining.units == Tenths(raw: tenths ?? 0))
    }

    @Test func theSumOverTheBolusesIsAddedUnroundedAndRoundedOnce() throws {
        var inputs = DoseFixture.plain
        // 1 U at 300 minutes is 0.014 each: three round to 0.0 one at a time and to 0.04 together.
        inputs.boluses = (1...4).map { bolus($0, 1, inputs.reference.adding(minutes: -300)) }
        #expect(try calculate(inputs).remaining.units == Tenths(raw: 1))
    }

    // MARK: Carbohydrate not yet covered (5.4)

    @Test func theSubjectIsLeftOutOfTheUncoveredSumByIdentity() throws {
        var inputs = DoseFixture.plain
        inputs.reference = at(13, 30)
        inputs.subject = Subject(id: id(1), time: at(13, 0), grams: 60)
        inputs.carbohydrate = [intake(1, 60, at(13, 0)), intake(2, 60, at(13, 0))]

        let working = try calculate(inputs)

        #expect(working.uncovered.items.map(\.source) == [.stored(id(2))])
        #expect(working.unbolused.map(\.id) == [id(2)])
    }

    @Test func anEarlierIntakeTakesItsOwnBandsRatioAndItsOwnReductionAtItsOwnTime() throws {
        var inputs = DoseFixture.plain   // lunch at 13:00
        inputs.settings.ratios = [.breakfast: Tenths(raw: 40), .lunch: Tenths(raw: 80)]
        inputs.settings.reductions = ["run": 25, "swim": 50]
        inputs.settings.lookbackHours = 3
        inputs.carbohydrate = [intake(1, 40, at(10, 0))]   // breakfast: 10.0 U
        inputs.activities = [
            activity(2, "run", at(8, 0)),     // in the intake's lookback, not the subject's
            activity(3, "swim", at(12, 0)),   // after the intake: in the subject's only
        ]

        let working = try calculate(inputs)

        #expect(working.coverage?.units == Tenths(raw: 75))
        #expect(working.reduction.percent == 50)
        let item = try #require(working.uncovered.items.first)
        #expect((item.band, item.ratio, item.ratioIsDefault, item.reductionPercent) == (.breakfast, Tenths(raw: 40), false, 25))
        #expect(item.needed == Tenths(raw: 75))   // 10.0 − 2.5
        #expect(item.fraction == InsulinCurve.fractionRemaining(minutes: 180))
        #expect(working.uncovered.units == tenths(7.5 * InsulinCurve.fractionRemaining(minutes: 180)))
    }

    @Test(arguments: [(0.0, true), (359, true), (360, false), (-1, false)])
    func anIntakeCountsFromTheReferenceInstantBackToJustUnder360Minutes(age: Double, counts: Bool) throws {
        var inputs = DoseFixture.plain
        inputs.carbohydrate = [intake(1, 30, inputs.reference.adding(minutes: -age))]
        #expect(try calculate(inputs).uncovered.items.count == (counts ? 1 : 0))
    }

    @Test func aMealWithNoTotalIsNotCounted() throws {
        var inputs = DoseFixture.plain
        inputs.carbohydrate = [CarbohydrateEvent(id: id(1), kind: .meal, time: at(12, 0), grams: nil)]
        let working = try calculate(inputs)
        #expect(working.uncovered.items.isEmpty)
        #expect(working.unbolused.isEmpty)
    }

    /// The same instant in a zone four hours east is 12:00, in the lunch band (2.2).
    @Test func aStoredRecordsBandComesFromItsStoredOffset() throws {
        var inputs = DoseFixture.plain
        inputs.settings.ratios = [.breakfast: Tenths(raw: 50), .lunch: Tenths(raw: 100)]
        inputs.carbohydrate = [intake(1, 40, at(8, 0))]
        let here = try #require(try calculate(inputs).uncovered.items.first)

        inputs.carbohydrate = [intake(1, 40, LocalInstant(at(8, 0).instant, utcOffsetMinutes: 240))]
        let there = try #require(try calculate(inputs).uncovered.items.first)

        #expect((here.band, here.needed) == (.breakfast, Tenths(raw: 80)))
        #expect((there.band, there.needed) == (.lunch, Tenths(raw: 40)))
    }

    // MARK: No bolus recorded (7.11)

    @Test func anIntakeOfZeroGramsAddsNothingAndGetsNoEntry() throws {
        var inputs = DoseFixture.plain
        inputs.carbohydrate = [intake(1, 0, at(12, 0))]
        let working = try calculate(inputs)
        #expect(working.uncovered.items.isEmpty)
        #expect(working.uncovered.units == .zero)
        #expect(working.unbolused.isEmpty)
    }

    @Test(arguments: [(45.0, false), (46, true), (-45, false), (-46, true), (0, false)])
    func anIntakeGetsAnEntryWhereNoBolusIsWithin45MinutesEitherSide(away: Double, named: Bool) throws {
        var inputs = DoseFixture.plain
        inputs.reference = at(13, 30)
        inputs.carbohydrate = [intake(1, 60, at(12, 0))]
        inputs.boluses = [bolus(2, 6, at(12, 0).adding(minutes: away))]

        let working = try calculate(inputs)

        #expect(working.unbolused == (named ? [.init(id: id(1), grams: 60, time: at(12, 0))] : []))
        // Named or not, its carbohydrate is counted (5.4).
        #expect(working.uncovered.items.count == 1)
    }

    /// The loader passes boluses to 45 minutes after the reference instant and 405 before it.
    @Test func aBolusOutsideTheCurveStillAnswersForAnIntake() throws {
        var inputs = DoseFixture.plain
        inputs.carbohydrate = [intake(1, 60, at(13, 0)), intake(2, 30, at(7, 30))]
        inputs.boluses = [bolus(3, 6, at(13, 40)), bolus(4, 3, at(6, 50))]

        let working = try calculate(inputs)

        #expect(working.unbolused.isEmpty)
        #expect(working.remaining.items.isEmpty)
    }
}
