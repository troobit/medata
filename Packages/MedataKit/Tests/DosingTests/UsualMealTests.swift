import Foundation
import Testing
@testable import Dosing

/// The assumed usual meal (dosing 5.5, section 14).
struct UsualMealTests {
    /// A 6 U bolus at 07:40 in a usual breakfast of 40 g from 07:00 to 08:30, seen from 10:00.
    private static let inputs = DoseInputs(
        subject: nil, reference: at(10), settings: DoseSettings(usualMeal: UsualMeal(startMinute: 420, endMinute: 510, grams: 40)),
        boluses: [bolus(6, at: at(7, 40))]
    )

    private func calculate(_ inputs: DoseInputs) throws -> DoseWorking {
        try #require(DoseCalculator.calculate(inputs))
    }

    private func isAssumed(_ change: (inout DoseInputs) -> Void = { _ in }) throws -> Bool {
        try calculate(Self.inputs.with(change)).uncovered.items.contains {
            if case .assumed = $0.source { true } else { false }
        }
    }

    @Test func aBolusInTheWindowWithNoFoodIsCovered() throws {
        let working = try calculate(Self.inputs)
        let fraction = InsulinCurve.fractionRemaining(minutes: 140)

        #expect(working.uncovered.items == [DoseWorking.UncoveredItem(
            source: .assumed(bolus: id(1), units: 6, time: at(7, 40)), grams: 40, time: at(7, 40), band: .breakfast, ratio: units(5),
            ratioIsDefault: true, reductionPercent: 0, needed: units(8), fraction: fraction
        )])
        #expect(working.uncovered.units == tenths(8 * fraction))
        #expect(working.remaining.units == tenths(6 * fraction))
        #expect(working.unbolused.isEmpty, "nothing was recorded, so nothing is named")
    }

    @Test func withNoUsualMealNothingIsAssumed() throws {
        #expect(try !isAssumed { $0.settings.usualMeal = nil })
    }

    @Test func aBolusOutsideTheWindowIsNotCovered() throws {
        for (time, covered) in [(at(7), true), (at(6, 59), false), (at(8, 30), true), (at(8, 31), false)] {
            #expect(try isAssumed { $0.boluses = [bolus(6, at: time)] } == covered, "\(time)")
        }
    }

    @Test(arguments: [(-46, true), (-45, false), (0, false), (45, false), (46, true)] as [(Double, Bool)])
    func aCarbohydrateEventWithin45MinutesPreventsIt(minutes: Double, assumed: Bool) throws {
        let time = at(7, 40).adding(minutes: minutes)
        #expect(try isAssumed { $0.carbohydrate = [intake(30, at: time)] } == assumed)
        #expect(try isAssumed { $0.carbohydrate = [intake(nil, at: time)] } == assumed, "a meal with no total is recorded all the same")
    }

    @Test(arguments: [(-46, true), (-45, false), (0, false), (45, false), (46, true)] as [(Double, Bool)])
    func aSubjectWithin45MinutesPreventsIt(minutes: Double, assumed: Bool) throws {
        #expect(try isAssumed { $0.subject = Subject(id: nil, time: at(7, 40).adding(minutes: minutes), grams: 30) } == assumed)
    }

    /// Nothing is remembered from one calculation to the next (14.5).
    @Test func aLaterIntakeRemovesItAtTheNextCalculation() throws {
        let before = try calculate(Self.inputs)
        let after = try calculate(Self.inputs.with { $0.carbohydrate = [intake(50, at: at(7, 50))] })
        #expect(before.uncovered.items.map(\.grams) == [40])
        #expect(after.uncovered.items.map(\.grams) == [50])
        #expect(after.uncovered.items.map(\.source) == [.stored(id: id(101))])
    }

    @Test func theWindowIsJudgedOnTheBolussOwnOffset() throws {
        // 07:40 UTC is 08:40 where it was taken, and 08:40 UTC is 07:40.
        #expect(try !isAssumed { $0.boluses = [bolus(6, at: LocalInstant(at(7, 40).instant, utcOffsetMinutes: 60))] })
        #expect(try isAssumed { $0.boluses = [bolus(6, at: LocalInstant(at(8, 40).instant, utcOffsetMinutes: -60))] })
    }

    @Test func aWindowThatEndsBeforeItStartsRunsThroughMidnight() throws {
        func covered(_ time: LocalInstant) throws -> Bool {
            try isAssumed {
                $0.settings.usualMeal = UsualMeal(startMinute: 23 * 60, endMinute: 60, grams: 40)
                $0.reference = at(2, day: 1)
                $0.boluses = [bolus(6, at: time)]
            }
        }
        #expect(try covered(at(23)))
        #expect(try covered(at(0, 30, day: 1)))
        #expect(try covered(at(1, day: 1)))
        #expect(try !covered(at(22, 59)))
        #expect(try !covered(at(1, 1, day: 1)))
    }

    /// It is carbohydrate for the earlier bolus and none for this dose (14.3).
    @Test func coverageIsUnchangedByTheAssumption() throws {
        let with = try calculate(Self.inputs.with { $0.subject = Subject(id: nil, time: at(10), grams: 25) })
        let without = try calculate(Self.inputs.with {
            $0.subject = Subject(id: nil, time: at(10), grams: 25)
            $0.settings.usualMeal = nil
        })
        #expect(with.coverage == without.coverage)
        #expect(with.remaining == without.remaining)
        #expect(with.uncovered.units > without.uncovered.units)
    }

    @Test func anAssumedMealTakesItsOwnReductionAndItsPlaceAmongTheStored() throws {
        let working = try calculate(Self.inputs.with {
            $0.settings.reductions = [.run: 50]
            $0.activities = [activity(.run, at: at(7))]
            $0.carbohydrate = [intake(10, at: at(9), id: 102), intake(10, at: at(6), id: 101)]
        })
        #expect(working.uncovered.items.map(\.time) == [at(6), at(7, 40), at(9)])
        #expect(working.uncovered.items.map(\.reductionPercent) == [0, 50, 50])
        #expect(working.uncovered.items[1].needed == units(4))
    }

    /// A bolus that no longer counts leaves nothing to cover (5.3).
    @Test func aBolusPast360MinutesIsNotCovered() throws {
        #expect(try !isAssumed { $0.reference = at(13, 40) })
        #expect(try isAssumed { $0.reference = at(13, 39) })
    }
}
