import Foundation
import Records
import Testing
@testable import Dosing

/// The dose rule, one test for each part of it (dosing sections 1 to 5, 7.11).
struct DoseCalculatorTests {
    private func calculate(_ inputs: DoseInputs) throws -> DoseWorking {
        try #require(DoseCalculator.calculate(inputs))
    }

    // MARK: The worked table (section 1)

    @Test func theWorkedTableGivesItsSevenRows() throws {
        let working = try calculate(.workedTable)

        #expect(working.coverage == DoseWorking.Coverage(grams: 60, band: .breakfast, ratio: units(5), ratioIsDefault: true, units: Tenths(raw: 120)))
        #expect(working.reduction.units == Tenths(raw: 12))
        #expect(working.reduction.percent == 10)
        #expect(working.reduction.lookbackHours == 36)
        #expect(working.reduction.activities == DoseInputs.workedTable.activities)
        #expect(working.correction.units == Tenths(raw: 14))
        #expect(working.correction.absent.isEmpty)
        #expect(working.remaining.units == Tenths(raw: 18))
        #expect(working.uncovered.units == Tenths(raw: 9))
        #expect(working.sum == Tenths(raw: 113))
        #expect(working.removed == Tenths(raw: 0))
        #expect(working.result == Tenths(raw: 113))
        #expect(working.suggested == 11)
        #expect(working.unbolused.isEmpty)
        #expect(working.ruleVersion == DoseRule.version)
        #expect(working.subject == DoseInputs.workedTable.subject)
        #expect(working.reference == at(7, 30))
    }

    /// The items behind the two sums (5.4, 9.2). The run ended after the snack, so the snack's own
    /// reduction is 0.
    @Test func theWorkedTableHoldsTheItemsBehindBothSums() throws {
        let working = try calculate(.workedTable)
        let fraction = InsulinCurve.fractionRemaining(minutes: 120)

        #expect(working.remaining.items == [DoseWorking.RemainingItem(id: id(1), units: 4, time: at(5, 30), fraction: fraction)])
        #expect(working.uncovered.items == [DoseWorking.UncoveredItem(
            source: .stored(id: id(101)), grams: 20, time: at(5, 30), band: .overnight, ratio: units(10), ratioIsDefault: true,
            reductionPercent: 0, needed: units(2), fraction: fraction
        )])
    }

    // MARK: Subject and coverage (1.3, 2.2–2.4)

    @Test func aSubjectWithNoTotalGivesNoDose() {
        #expect(DoseCalculator.calculate(DoseInputs.workedTable.with { $0.subject?.grams = nil }) == nil)
    }

    @Test func aCorrectionHasNoCoverage() throws {
        let working = try calculate(.workedTable.with { $0.subject = nil })
        #expect(working.coverage == nil)
        #expect(working.subject == nil)
        // 0 − 0.1 + 1.4 − 1.8 + 0.9
        #expect(working.sum == Tenths(raw: 4))
    }

    /// The ratio is that of the subject's time and the sensitivity that of the reference (2.2, 4.2).
    @Test func theRatioFollowsTheSubjectsTimeAndTheSensitivityTheReference() throws {
        let working = try calculate(DoseInputs(
            subject: Subject(id: nil, time: at(10, 30), grams: 50), reference: at(11, 15),
            settings: DoseSettings(ratios: [.breakfast: units(8), .lunch: units(20)], sensitivities: [.breakfast: units(1), .lunch: units(2)], target: units(6)),
            glucose: reading(10, at: at(11, 10))
        ))
        #expect(working.coverage == DoseWorking.Coverage(grams: 50, band: .breakfast, ratio: units(8), ratioIsDefault: false, units: units(6.3)))
        #expect(working.correction.band == .lunch)
        #expect(working.correction.sensitivity == units(2))
        #expect(working.correction.units == units(2))
    }

    /// A record keeps its band wherever the phone is (2.2).
    @Test func oneInstantWithAnotherStoredOffsetTakesAnotherRatio() throws {
        func ratio(offset: Int) throws -> Tenths? {
            let time = LocalInstant(at(10, 30).instant, utcOffsetMinutes: offset)
            return try calculate(DoseInputs(subject: Subject(id: nil, time: time, grams: 50), reference: at(10, 30), settings: DoseSettings())).coverage?.ratio
        }
        #expect(try ratio(offset: 0) == units(5))
        #expect(try ratio(offset: 60) == units(10))

        func needed(offset: Int) throws -> Tenths? {
            let time = LocalInstant(at(10).instant, utcOffsetMinutes: offset)
            return try calculate(.correction(at: at(12)).with { $0.carbohydrate = [intake(50, at: time)] }).uncovered.items.first?.needed
        }
        #expect(try needed(offset: 0) == units(10))
        #expect(try needed(offset: 60) == units(5))
    }

    // MARK: Absent inputs (1.4, 4.1, 4.4)

    @Test(arguments: [AbsentInput.target, .sensitivity, .reading])
    func anAbsentInputGivesNoCorrectionAndLeavesTheOtherTerms(input: AbsentInput) throws {
        let whole = try calculate(.workedTable)
        let working = try calculate(.workedTable.with { inputs in
            switch input {
            case .target: inputs.settings.target = nil
            case .sensitivity: inputs.settings.sensitivities[.breakfast] = nil
            case .reading: inputs.glucose = nil
            }
        })
        #expect(working.correction.absent == [input])
        #expect(working.correction.units == Tenths(raw: 0))
        #expect(working.coverage == whole.coverage)
        #expect(working.reduction == whole.reduction)
        #expect(working.remaining == whole.remaining)
        #expect(working.uncovered == whole.uncovered)
        #expect(working.sum == Tenths(raw: 99))
    }

    @Test func everyAbsentInputIsListed() throws {
        let working = try calculate(.correction())
        #expect(working.correction.absent == [.target, .sensitivity, .reading])
        #expect(working.suggested == 0)
    }

    @Test func aReadingIsUsedForThirtyMinutes() throws {
        func used(_ time: LocalInstant) throws -> Bool {
            let working = try calculate(.workedTable.with { $0.glucose = reading(9.5, at: time) })
            #expect((working.correction.reading == nil) == working.correction.absent.contains(.reading))
            return working.correction.reading != nil
        }
        #expect(try used(at(7, 30)))
        #expect(try used(at(7, 0)))
        #expect(try !used(at(7, 0).adding(milliseconds: -1)))
        #expect(try !used(at(6, 59)))
        #expect(try !used(at(7, 30).adding(milliseconds: 1)))
    }

    // MARK: Signs and the floor (1.2, 5.6, 7.5, 7.8)

    /// A low treated with the right amount suggests nothing.
    @Test func aNegativeCorrectionCountsInFullAgainstUncoveredCarbohydrate() throws {
        let working = try calculate(.correction().with {
            $0.settings.target = units(6)
            $0.settings.sensitivities[.lunch] = units(3)
            $0.glucose = reading(3, at: at(13))
            $0.carbohydrate = [intake(15, at: at(13))]
        })
        #expect(working.correction.units == units(-1))
        #expect(working.uncovered.units == units(1.5))
        #expect(working.sum == units(0.5))
        #expect(working.removed == units(0))
    }

    @Test func aNegativeSumGivesZeroAndSaysWhatWasRemoved() throws {
        let working = try calculate(DoseInputs(
            subject: Subject(id: nil, time: at(13), grams: 20), reference: at(13),
            settings: DoseSettings(sensitivities: [.lunch: units(1)], target: units(8)), glucose: reading(3.5, at: at(13)),
            boluses: [bolus(3, at: at(13))]
        ))
        // 2.0 − 4.5 − 3.0, no term limited before they are added.
        #expect(working.coverage?.units == units(2))
        #expect(working.correction.units == units(-4.5))
        #expect(working.remaining.units == units(3))
        #expect(working.sum == units(-5.5))
        #expect(working.result == units(0))
        #expect(working.removed == units(5.5))
        #expect(working.suggested == 0)
    }

    @Test func aResultAboveSixtyIsNotCapped() throws {
        let working = try calculate(DoseInputs(
            subject: Subject(id: nil, time: at(13), grams: 999), reference: at(13), settings: DoseSettings(ratios: [.lunch: units(10)])
        ))
        #expect(working.result == units(99.9))
        #expect(working.suggested == 100)
    }

    // MARK: Activity reduction (3.2, 3.4)

    @Test func aPositiveCorrectionIsReducedByTheSamePercentage() throws {
        func reduction(_ mmol: Double?) throws -> DoseWorking.Reduction {
            try calculate(.correction().with {
                $0.settings = DoseSettings(sensitivities: [.lunch: units(1)], target: units(6), reductions: [.swim: 25])
                $0.glucose = mmol.map { reading($0, at: at(13)) }
                $0.activities = [activity(.swim, at: at(9))]
            }).reduction
        }
        #expect(try reduction(10).units == units(1))
        for none in [6, 4, nil] as [Double?] {
            #expect(try reduction(none).units == units(0))
            #expect(try reduction(none).percent == 25)
        }
    }

    @Test func theGreatestReductionOfSeveralIsAppliedOnce() throws {
        let working = try calculate(.workedTable.with {
            $0.settings.reductions = [.run: 10, .swim: 30, .walk: 0]
            $0.activities = [
                activity(.run, at: at(6), id: 201), activity(.swim, at: at(5), id: 202), activity(.swim, at: at(6), id: 203),
                activity(.walk, at: at(7), id: 204), activity(.gym, at: at(7), id: 205),
            ]
        })
        #expect(working.reduction.percent == 30)
        #expect(working.reduction.units == units(3.6))
        #expect(working.reduction.activities.map(\.id) == [id(202), id(203)])
    }

    /// Nothing is behind a reduction of 0, so no activity is held.
    @Test func anActivityWithNoReductionIsNotKept() throws {
        let working = try calculate(.workedTable.with { $0.settings.reductions = [:] })
        #expect(working.reduction == DoseWorking.Reduction(percent: 0, lookbackHours: 36, activities: [], units: units(0)))
    }

    @Test func theLookbackIncludesBothItsEnds() throws {
        func percent(_ time: LocalInstant) throws -> Int {
            try calculate(.workedTable.with {
                $0.settings.lookbackHours = 24
                $0.activities = [activity(.run, at: time)]
            }).reduction.percent
        }
        #expect(try percent(at(7, 30, day: -1)) == 10)
        #expect(try percent(at(7, 30, day: -1).adding(milliseconds: -1)) == 0)
        #expect(try percent(at(7, 30)) == 10)
        #expect(try percent(at(7, 30).adding(milliseconds: 1)) == 0)
    }

    // MARK: Insulin remaining (5.3, 5.4)

    @Test func aBolusCountsFromItsTimeUntil360Minutes() throws {
        func fraction(_ minutes: Double) throws -> Double? {
            try calculate(.correction().with { $0.boluses = [bolus(20, at: at(13).adding(minutes: -minutes))] }).remaining.items.first?.fraction
        }
        #expect(try fraction(0) == 1)
        #expect(try fraction(359) == InsulinCurve.fractionRemaining(minutes: 359))
        #expect(try fraction(360) == nil)
        #expect(try fraction(-1) == nil)
    }

    @Test func aStoredBasalDoseIsNotABolus() throws {
        let database = try DosingDatabase()
        let basal = try database.insert(.insulin, at: at(12).instant, value: 15, kind: "basal")
        let stored = try database.insert(.insulin, at: at(12).instant, value: 4, kind: "bolus")
        let meal = try database.insert(.meal, at: at(12).instant, value: 40)

        #expect(Bolus(basal) == nil)
        #expect(Bolus(meal) == nil)
        #expect(Bolus(stored) == Bolus(id: stored.id, time: LocalInstant(stored.time, utcOffsetMinutes: stored.zoneOffset), units: 4))
        let inputs = DoseInputs.correction().with { $0.boluses = [basal, stored].compactMap(Bolus.init) }
        #expect(try calculate(inputs) == calculate(inputs.with { $0.boluses = [stored].compactMap(Bolus.init) }))
        #expect(try calculate(inputs).remaining.items.map(\.units) == [4])
    }

    /// Both sums are added up unrounded and rounded once (5.4).
    @Test func eachSumIsRoundedOnce() throws {
        let working = try calculate(.correction().with { inputs in
            inputs.boluses = (1...3).map { bolus(1, at: at(11), id: $0) }
            inputs.carbohydrate = (1...3).map { intake(10, at: at(11), id: 100 + $0) }
        })
        // 3 × 0.4498 is 1.349; each rounded on its own would give 3 × 0.4.
        #expect(working.remaining.units == units(1.3))
        #expect(working.uncovered.units == units(1.3))
        #expect(working.sum == units(0))
    }

    // MARK: Carbohydrate not yet covered (5.4)

    @Test func theSubjectIsLeftOutOfTheUncoveredSumByIdentity() throws {
        let stored = intake(60, at: at(7, 30), id: 100)
        let other = intake(60, at: at(7, 30), id: 102)
        let working = try calculate(.workedTable.with { $0.carbohydrate = [stored, other] })
        #expect(working.uncovered.items.map(\.source) == [.stored(id: id(102))])
        #expect(working.uncovered.units == units(10.8), "12.0 less its own 10 per cent")

        // A subject that is not stored yet leaves out nothing.
        let new = try calculate(.workedTable.with {
            $0.subject?.id = nil
            $0.carbohydrate = [stored]
        })
        #expect(new.uncovered.items.count == 1)
    }

    @Test func anEarlierIntakeTakesItsOwnBandsRatioAndItsOwnReduction() throws {
        let working = try calculate(DoseInputs(
            subject: Subject(id: nil, time: at(12), grams: 50), reference: at(12),
            settings: DoseSettings(ratios: [.breakfast: units(4), .lunch: units(10)], reductions: [.run: 20, .swim: 50], lookbackHours: 2),
            carbohydrate: [intake(40, at: at(9))],
            activities: [activity(.run, at: at(8), id: 201), activity(.swim, at: at(11), id: 202)]
        ))
        let item = try #require(working.uncovered.items.first)
        #expect(item.band == .breakfast)
        #expect(item.ratio == units(4))
        #expect(!item.ratioIsDefault)
        #expect(item.reductionPercent == 20, "the run before it, not the swim after it")
        #expect(item.needed == units(8))
        #expect(working.reduction.percent == 50)
    }

    @Test func anIntakeCountsFromItsTimeUntil360MinutesAndNotWithoutATotal() throws {
        func count(_ grams: Int?, _ minutes: Double) throws -> Int {
            try calculate(.correction().with { $0.carbohydrate = [intake(grams, at: at(13).adding(minutes: -minutes))] }).uncovered.items.count
        }
        #expect(try count(50, 0) == 1)
        #expect(try count(50, 359) == 1)
        #expect(try count(50, 360) == 0)
        #expect(try count(50, -1) == 0)
        #expect(try count(nil, 60) == 0)
    }

    // MARK: No bolus recorded (7.11)

    @Test func anIntakeOfNothingAddsNothing() throws {
        let inputs = DoseInputs.workedTable
        #expect(try calculate(inputs.with { $0.carbohydrate.append(intake(0, at: at(6, 30), id: 102)) }) == calculate(inputs))
    }

    @Test(arguments: [-46, -45, 0, 45, 46] as [Double])
    func anIntakeWithNoBolusWithin45MinutesIsNamed(minutes: Double) throws {
        let time = at(11)
        let working = try calculate(.correction().with {
            $0.carbohydrate = [intake(60, at: time)]
            $0.boluses = [bolus(6, at: time.adding(minutes: minutes))]
        })
        let named = [DoseWorking.Unbolused(id: id(101), grams: 60, time: time)]
        #expect(working.unbolused == (abs(minutes) > 45 ? named : []))
        #expect(working.uncovered.items.count == 1, "counted as not yet covered either way")
    }

    @Test func aBolusAfterTheReferenceOrPast360MinutesStillCoversAnIntakeBesideIt() throws {
        let after = try calculate(.correction().with {
            $0.carbohydrate = [intake(60, at: at(12, 45))]
            $0.boluses = [bolus(6, at: at(13, 15))]
        })
        #expect(after.unbolused.isEmpty)
        #expect(after.remaining.items.isEmpty)

        let before = try calculate(.correction().with {
            $0.carbohydrate = [intake(60, at: at(7, 10))]
            $0.boluses = [bolus(6, at: at(6, 40))]
        })
        #expect(before.unbolused.isEmpty)
        #expect(before.remaining.items.isEmpty)
        #expect(before.uncovered.items.count == 1)
    }
}
