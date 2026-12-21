import Foundation
import GRDB
import Records
import Testing
@testable import Dosing

/// What the insulin sheet opens with (requirements section 8): one test per row of the opening
/// table, the conditions of 8.3, and `shouldOfferBolus` (8.6). `now` is 13:30 local, in the lunch
/// band, whose ratio is 10.0 g/U until a test sets it.
struct InsulinSheetTests {
    private let database: DoseDatabase
    private let now = LocalInstant(DoseDatabase.reference, utcOffsetMinutes: DoseDatabase.offset)

    init() throws {
        database = try DoseDatabase()
    }

    private func context(_ prefill: InsulinPrefill? = nil, schedules: [ScheduledDose] = []) throws -> InsulinSheetContext {
        let loader = database.loader
        return try database.storage.database.read {
            try loadInsulinSheetContext($0, loader: loader, prefill: prefill, schedules: schedules, now: now)
        }
    }

    private func offers(_ subject: UUID) throws -> Bool {
        let loader = database.loader
        return try database.storage.database.read { try shouldOfferBolus($0, loader: loader, subject: subject, now: now) }
    }

    /// A reading five minutes old with a target of 6.0 and a lunch sensitivity of 2.0.
    private func setCorrection(reading raw: Int) throws {
        try database.settings.set(\.target, to: Tenths(raw: 60))
        try database.settings.set(\.sensitivities[.lunch], to: Tenths(raw: 20))
        database.glucose.reading = GlucoseReading(seq: 7, value: Tenths(raw: raw), time: now.instant - 300, provenance: .cgm)
    }

    // MARK: Row 1, Adjust

    @Test(arguments: [InsulinKind.basal, .bolus])
    func openedByAdjustItHoldsTheSchedulesUnitsAndNamesTheSchedule(kind: InsulinKind) throws {
        let dose = schedule(units: 15, kind: kind)
        let occurrence = Occurrence(schedule: dose.id, due: now.instant - 600)
        // A source lower in the table also applies and is not chosen.
        try database.insert(.intake, minutes: -10, value: 60)

        let context = try context(.adjust(occurrence), schedules: [dose])
        #expect(context.adjust == occurrence)
        #expect(context.initialKind == kind)
        #expect(context.opening(for: kind) == Opening(units: 15, sourceLine: "scheduled \(kind.rawValue)", working: nil))
    }

    @Test func underAdjustTheOtherKindChoosesAgainFromTheTable() throws {
        let dose = schedule(units: 15, kind: .basal)
        try database.insert(.insulin, minutes: -400, value: 7)

        let context = try context(.adjust(Occurrence(schedule: dose.id, due: now.instant)), schedules: [dose])
        #expect(context.opening(for: .bolus) == Opening(units: 7, sourceLine: "last bolus", working: nil))
    }

    @Test func adjustForAScheduleThatIsGoneIsNoAdjust() throws {
        let context = try context(.adjust(Occurrence(schedule: id(9), due: now.instant)), schedules: [schedule(1)])
        #expect(context.adjust == nil)
        #expect(context.initialKind == .bolus)
        #expect(context.opening(for: .basal).sourceLine == "U")
    }

    // MARK: Row 2, a `no bolus recorded` line

    @Test func openedFromANoBolusLineItHoldsThatSubjectsDoseAtItsOwnTime() throws {
        let subject = try database.insert(.intake, minutes: -25, value: 60)

        let context = try context(.unbolused(subject: subject, time: now.instant - 25 * 60))
        let opening = context.opening(for: .bolus)
        #expect(context.initialKind == .bolus)
        #expect(opening.units == 6)
        #expect(opening.sourceLine == "for 60 g at 13:05")
        let working = try #require(opening.working)
        #expect(working == context.line)
        #expect(working.subject?.id == subject)
        #expect(working.reference == LocalInstant(now.instant - 25 * 60, utcOffsetMinutes: DoseDatabase.offset))
    }

    @Test func theLinesReferenceCarriesTheOffsetStoredOnTheSubject() throws {
        let elsewhere = EventLog(storage: database.storage) { DoseDatabase.zone(-300) }
        let subject = try database.insert(.intake, minutes: -200, value: 60, log: elsewhere)

        let line = try #require(try context(.unbolused(subject: subject, time: now.instant - 200 * 60)).line)
        #expect(line.reference == LocalInstant(now.instant - 200 * 60, utcOffsetMinutes: -300))
        // 23:40 there is the dinner band.
        #expect(line.coverage?.band == .dinner)
    }

    @Test func aNoBolusLineAbove60UnitsGives60AndKeepsItsWorking() throws {
        try database.settings.set(\.ratios[.lunch], to: Tenths(raw: 10))
        let subject = try database.insert(.intake, minutes: -25, value: 700)

        let opening = try context(.unbolused(subject: subject, time: now.instant - 25 * 60)).opening(for: .bolus)
        #expect(opening.units == 60)
        #expect(opening.working?.suggested == 700)
    }

    @Test func aNoBolusLineBelow1UnitOrForADeletedSubjectDoesNotApply() throws {
        let small = try database.insert(.intake, minutes: -100, value: 4)
        #expect(try context(.unbolused(subject: small, time: now.instant - 6000)).opening(for: .bolus).sourceLine == "U")

        let gone = try context(.unbolused(subject: id(9), time: now.instant - 6000))
        #expect(gone.line == nil)
        #expect(gone.opening(for: .bolus).sourceLine == "U")
    }

    // MARK: Row 3, carbohydrate (8.3)

    @Test func theLatestIntakeGivesItsDoseAndNamesItsGramsAndRatio() throws {
        try database.settings.set(\.ratios[.lunch], to: Tenths(raw: 50))
        try database.insert(.intake, minutes: -30, value: 20)
        let latest = try database.insert(.intake, minutes: -10, value: 60)
        try database.insert(.insulin, minutes: -30, value: 4)

        let context = try context()
        let opening = context.opening(for: .bolus)
        let working = try #require(opening.working)
        #expect(working == context.carbohydrate)
        #expect(working.subject?.id == latest)
        #expect(working.reference == now)
        #expect(opening.units == working.suggested)
        #expect(opening.sourceLine == "from 60 g at 5 g/U")
    }

    @Test func theCarbohydrateLineIsFollowedByTheMarkersPassedIn() throws {
        try database.settings.set(\.ratios[.lunch], to: Tenths(raw: 75))
        try database.insert(.meal, minutes: -10, value: 60)

        let opening = try context().opening(for: .bolus, markers: ["no reference object", "sauce not seen"])
        #expect(opening.units == 8)
        #expect(opening.sourceLine == "from 60 g at 7.5 g/U · no reference object · sauce not seen")
    }

    @Test func aCarbohydrateDoseAbove60UnitsGives60AndKeepsItsWorking() throws {
        try database.settings.set(\.ratios[.lunch], to: Tenths(raw: 10))
        try database.insert(.intake, minutes: -10, value: 700)

        let opening = try context().opening(for: .bolus)
        #expect(opening.units == 60)
        #expect(opening.working?.suggested == 700)
    }

    @Test func theLatestIntakeAppliesAt45MinutesOldAndNotAt46() throws {
        let at45 = try database.insert(.intake, minutes: -45, value: 60)
        #expect(try context().carbohydrate?.subject?.id == at45)

        try database.delete(at45)
        try database.insert(.intake, minutes: -46, value: 60)
        #expect(try context().carbohydrate == nil)
    }

    @Test func onlyTheLatestMealOrIntakeIsJudged() throws {
        try database.insert(.intake, minutes: -10, value: 60)
        // The latest is too small to suggest a unit on its own, and the one before it is not taken in its place.
        let latest = try database.insert(.intake, minutes: -5, value: 1)
        let carbohydrate = try #require(try context().carbohydrate)
        #expect(carbohydrate.subject?.id == latest)

        try database.insert(.intake, minutes: 1, value: 60)
        #expect(try context().carbohydrate == nil)
    }

    @Test func aBolusTimedAfterTheLatestIntakeEndsTheCarbohydrateSource() throws {
        try database.insert(.intake, minutes: -20, value: 200)
        try database.insert(.insulin, minutes: -20, value: 2)
        #expect(try context().carbohydrate != nil)

        try database.insert(.insulin, minutes: -19, value: 2)
        let context = try context()
        #expect(context.carbohydrate == nil)
        #expect(!context.opening(for: .bolus).sourceLine.hasPrefix("from"))
    }

    @Test func aBasalDoseAfterTheLatestIntakeChangesNothing() throws {
        try database.insert(.intake, minutes: -20, value: 60)
        try database.insert(.insulin, minutes: -5, value: 15, kind: "basal")
        #expect(try context().carbohydrate != nil)
    }

    @Test func aSuggestedDoseOf0UnitsIsNoCarbohydrateSource() throws {
        try database.insert(.intake, minutes: -10, value: 4)
        let context = try context()
        #expect(context.carbohydrate == nil)
        #expect(context.opening(for: .bolus) == Opening(units: 5, sourceLine: "U", working: nil))
    }

    @Test func theCarbohydrateSourceIsNotForBasal() throws {
        try database.insert(.intake, minutes: -10, value: 60)
        let context = try context()
        #expect(context.carbohydrate != nil)
        #expect(context.opening(for: .basal) == Opening(units: 5, sourceLine: "U", working: nil))
    }

    // MARK: Row 4, correction

    @Test func aCorrectionOf1UnitOrMoreGivesItsDoseAndNamesTheReading() throws {
        try setCorrection(reading: 124)

        let context = try context()
        let opening = context.opening(for: .bolus)
        #expect(opening.units == 3)
        #expect(opening.sourceLine == "correction from 12.4")
        let working = try #require(opening.working)
        #expect(working == context.correction)
        #expect(working.subject == nil)
        #expect(working.reference == now)
        #expect(context.opening(for: .basal).sourceLine == "U")
    }

    @Test func aCorrectionAbove60UnitsGives60AndKeepsItsWorking() throws {
        try setCorrection(reading: 300)
        try database.settings.set(\.sensitivities[.lunch], to: Tenths(raw: 1))

        let opening = try context().opening(for: .bolus)
        #expect(opening.units == 60)
        #expect(opening.working?.suggested == 240)
    }

    @Test func aCorrectionBelow1UnitDoesNotApplyAndIsStillHeld() throws {
        try setCorrection(reading: 65)

        let context = try context()
        #expect(context.correction?.suggested == 0)
        #expect(context.correction?.correction.absent == [])
        #expect(context.opening(for: .bolus) == Opening(units: 5, sourceLine: "U", working: nil))
    }

    @Test func aCorrectionWithNoReadingNamesNone() throws {
        // Carbohydrate 46 minutes old with no bolus is not yet covered, which is a correction of its own.
        try database.insert(.intake, minutes: -46, value: 60)

        let opening = try context().opening(for: .bolus)
        #expect(opening.sourceLine == "correction")
        #expect(opening.units == opening.working?.suggested)
        #expect(opening.working?.subject == nil)
    }

    // MARK: Rows 5 and 6

    @Test func theStoredDoseWithTheLatestTimeOfEachKindIsTheLastDose() throws {
        try database.insert(.insulin, minutes: -500, value: 3)
        try database.insert(.insulin, minutes: -400, value: 7)
        try database.insert(.insulin, minutes: -3000, value: 14, kind: "basal")
        try database.insert(.insulin, minutes: -4000, value: 12, kind: "basal")

        let context = try context()
        #expect(context.lastUnits == [.bolus: 7, .basal: 14])
        #expect(context.opening(for: .bolus) == Opening(units: 7, sourceLine: "last bolus", working: nil))
        #expect(context.opening(for: .basal) == Opening(units: 14, sourceLine: "last basal", working: nil))
    }

    @Test func withNothingStoredItOpensOn5Units() throws {
        let context = try context()
        #expect(context.initialKind == .bolus)
        #expect(context.lastUnits.isEmpty)
        #expect(context.opening(for: .bolus) == Opening(units: 5, sourceLine: "U", working: nil))
        #expect(context.opening(for: .basal) == Opening(units: 5, sourceLine: "U", working: nil))
    }

    // MARK: shouldOfferBolus (8.6)

    @Test func aBolusIsOfferedForASubject45MinutesOldAndNotFor46() throws {
        #expect(try offers(try database.insert(.intake, minutes: -45, value: 60)))
        #expect(try !offers(try database.insert(.intake, minutes: -46, value: 60)))
    }

    @Test func aBolusIsNotOfferedBelow1Unit() throws {
        #expect(try !offers(try database.insert(.intake, minutes: -5, value: 4)))
        #expect(try offers(try database.insert(.intake, minutes: -5, value: 5)))
    }

    @Test func aBolusIsNotOfferedForASubjectTimedAfterNowOrNotStored() throws {
        #expect(try !offers(try database.insert(.intake, minutes: 1, value: 60)))
        #expect(try !offers(id(9)))
    }

    @Test func aBolusIsNotOfferedForAMealWithNoTotal() throws {
        #expect(try !offers(try database.insert(.meal, minutes: -5, value: nil)))
    }
}
