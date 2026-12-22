import Foundation
import Testing
@testable import Dosing

/// Properties of the calculation over seeded random inputs (dosing 1.1, 1.2, 1.5, 7.1, Decision 2).
struct DosePropertyTests {
    static let seeds: [UInt64] = [21, 22, 23, 24]

    /// Two hundred sets of inputs that give a dose.
    static func inputs(seed: UInt64) -> [(inputs: DoseInputs, working: DoseWorking)] {
        var generator = Seeded(seed)
        return (0..<200).compactMap { _ in
            let inputs = DoseInputs.random(using: &generator)
            return DoseCalculator.calculate(inputs).map { (inputs, $0) }
        }
    }

    @Test(arguments: seeds)
    func theFiveTermsAddUpAndAreRoundedOnce(seed: UInt64) {
        for (_, working) in Self.inputs(seed: seed) {
            let terms = (working.coverage?.units.raw ?? 0) - working.reduction.units.raw + working.correction.units.raw
                - working.remaining.units.raw + working.uncovered.units.raw
            #expect(working.sum.raw == terms)
            #expect(working.result == max(working.sum, Tenths(raw: 0)))
            #expect(working.removed.raw == working.result.raw - working.sum.raw)
            #expect(working.suggested == wholeUnits(working.result))
        }
    }

    @Test(arguments: seeds)
    func theSameInputsInAnyOrderGiveTheSameWorking(seed: UInt64) {
        var generator = Seeded(seed &+ 1000)
        for (inputs, working) in Self.inputs(seed: seed) {
            #expect(DoseCalculator.calculate(inputs) == working)
            let shuffled = inputs.with {
                $0.boluses.shuffle(using: &generator)
                $0.carbohydrate.shuffle(using: &generator)
                $0.activities.shuffle(using: &generator)
            }
            #expect(DoseCalculator.calculate(shuffled) == working)
        }
    }

    /// The random inputs reach every part of the rule, so the properties above are about all of it.
    @Test func theRandomInputsReachEveryPart() {
        let workings = Self.seeds.flatMap { Self.inputs(seed: $0) }.map(\.working)
        #expect(workings.contains { $0.coverage == nil })
        #expect(workings.contains { $0.reduction.units.raw > 0 })
        #expect(workings.contains { $0.correction.units.raw < 0 })
        #expect(workings.contains { $0.removed.raw > 0 })
        #expect(workings.contains { !$0.unbolused.isEmpty })
        #expect(workings.contains { $0.uncovered.items.contains { if case .assumed = $0.source { true } else { false } } })
    }

    /// A meal dosed for in full and on time cancels at every minute (Decision 2).
    @Test(arguments: [2, 4, 6, 20])
    func anIntakeWithTheBolusItNeededCancelsExactly(units needed: Int) throws {
        var settings = DoseSettings()
        for band in Band.allCases {
            settings.ratios[band] = units(7.5)
        }
        for minute in 0...360 {
            let time = at(12).adding(minutes: Double(-minute))
            let working = try #require(DoseCalculator.calculate(DoseInputs(
                subject: nil, reference: at(12), settings: settings, boluses: [bolus(needed, at: time)],
                carbohydrate: [intake(needed * 15 / 2, at: time)]
            )))
            #expect(working.uncovered.items.allSatisfy { $0.needed == Tenths(raw: needed * 10) })
            #expect(working.remaining.units == working.uncovered.units, "minute \(minute)")
            #expect(working.sum == Tenths(raw: 0))
        }
    }
}
