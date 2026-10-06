import Foundation
import Testing
@testable import Dosing

@Suite("Contextual dosing")
struct ContextualDosingTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    private func instant(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 6, hour: hour, minute: minute))!
    }

    private func dose(
        carbs: Double = 60, glucose: Double = 10, readingAge: TimeInterval = 0,
        activity: Double = 0, iob: Double = 0
    ) throws -> SuggestedDose {
        let time = instant(13)
        let correction = GlucoseCorrection(
            mmolL: glucose, readingInstant: time.addingTimeInterval(-readingAge),
            targetMmolL: 6, sensitivityMmolLPerUnit: 2)!
        let outcome = DoseSuggester.suggest(DoseInputs(
            carbsG: carbs, mealInstant: time, calendar: calendar, ratios: CarbRatioTable(),
            unoffsetIOBUnits: iob, glucoseCorrection: correction,
            activityReductionFraction: activity))
        guard case .suggested(let dose) = outcome else {
            throw Failure.noSuggestion
        }
        return dose
    }

    private enum Failure: Error { case noSuggestion }

    @Test("Meal, glucose, activity and IOB combine before a single rounding")
    func combinedTerms() throws {
        let value = try dose(activity: 0.25, iob: 1.2)
        #expect(value.baseUnits == 6)
        #expect(value.activityReductionUnits == 1.5)
        #expect(value.correctionUnits == 2)
        #expect(value.reductionUnits == 1.2)
        #expect(abs(value.exactUnits - 5.3) < 1e-12)
        #expect(value.roundedUnits == 5)
    }

    @Test("Glucose below target reduces food coverage and exposes the zero floor")
    func negativeCorrection() throws {
        let value = try dose(carbs: 10, glucose: 2, iob: 5)
        #expect(value.correctionUnits == -2)
        #expect(value.floorAdjustmentUnits == 1)
        #expect(value.reductionUnits == 0)
        #expect(value.exactUnits == 0)
        #expect(value.seedUnits == 0)
    }

    @Test("The working sums for positive and negative corrections, activity and IOB")
    func workingSums() throws {
        for glucose in [2.0, 6, 10, 20] {
            for activity in [0.0, 0.25, 1] {
                for iob in [0.0, 1.2, 20] {
                    let value = try dose(carbs: 13, glucose: glucose, activity: activity, iob: iob)
                    let sum = value.baseUnits - value.activityReductionUnits + value.correctionUnits
                        + value.floorAdjustmentUnits - value.reductionUnits
                    #expect(abs(sum - value.exactUnits) < 1e-12)
                    #expect(value.exactUnits >= 0)
                }
            }
        }
    }

    @Test("Exactly 30 minutes is usable; older/far-future glucose leaves meal coverage available")
    func readingAge() throws {
        #expect(try dose(readingAge: 1800).correctionUnits == 2)
        for age in [1800.001, -150.001] {
            let value = try dose(readingAge: age)
            #expect(value.glucoseCorrection == nil)
            #expect(value.exactUnits == 6)
        }
        #expect(try dose(readingAge: -150).correctionUnits == 2)
    }

    @Test("Correction rejects missing, non-finite and non-positive parameters")
    func invalidSettings() {
        for sensitivity in [0.0, -1, .nan, .infinity] {
            #expect(GlucoseCorrection(mmolL: 10, readingInstant: instant(13),
                                     targetMmolL: 6, sensitivityMmolLPerUnit: sensitivity) == nil)
        }
        #expect(GlucoseCorrection(mmolL: 10, readingInstant: instant(13),
                                 targetMmolL: 0, sensitivityMmolLPerUnit: 2) == nil)
    }

    @Test("Live dosing uses the current reading while the carbohydrate band stays with the meal")
    func liveClock() throws {
        let meal = instant(10, 55)
        let now = instant(11, 5)
        let correction = GlucoseCorrection(mmolL: 10, readingInstant: now,
                                          targetMmolL: 6, sensitivityMmolLPerUnit: 2)!
        let outcome = DoseSuggester.suggest(DoseInputs(
            carbsG: 60, mealInstant: meal, calendar: calendar, ratios: CarbRatioTable(),
            unoffsetIOBUnits: 0, glucoseCorrection: correction, calculationInstant: now))
        guard case .suggested(let value) = outcome else { throw Failure.noSuggestion }
        #expect(value.context.band == .breakfast)
        #expect(value.baseUnits == 12)
        #expect(value.correctionUnits == 2)
        #expect(value.roundedUnits == 14)
    }

    @Test("An assumed breakfast is past its window and never replaces recorded food")
    func assumptionBoundaries() {
        let meal = UsualMeal(hour: 8, minute: 0, carbsG: 40)!
        #expect(meal.assumption(before: instant(7), recordedFoodInstants: [], calendar: calendar) == nil)
        #expect(meal.assumption(before: instant(8, 45), recordedFoodInstants: [], calendar: calendar) == nil)
        #expect(meal.assumption(before: instant(9), recordedFoodInstants: [], calendar: calendar)?.carbsG == 40)
        #expect(meal.assumption(before: instant(13), recordedFoodInstants: [instant(8, 45)],
                               calendar: calendar) == nil)
    }

    @Test("Assumed breakfast cannot explain the current meal's pre-bolus")
    func currentPrebolus() {
        let meal = UsualMeal(hour: 8, minute: 0, carbsG: 40)!
        let assumption = meal.assumption(before: instant(9), recordedFoodInstants: [], calendar: calendar)!
        #expect(assumption.explains(DatedBolus(instant: instant(8), units: 8), before: instant(9)))
        #expect(!assumption.explains(DatedBolus(instant: instant(8, 30), units: 8), before: instant(9)))
    }
}
