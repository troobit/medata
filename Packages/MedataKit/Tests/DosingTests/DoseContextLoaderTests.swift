import Foundation
import GRDB
import Records
import Testing
@testable import Dosing

/// The one read that fills `DoseInputs` (dosing design, Loading and showing a suggested dose):
/// what each window holds, and how a stored event becomes a value of the calculation.
struct DoseContextLoaderTests {
    private let database: DoseDatabase
    private let reference = LocalInstant(DoseDatabase.reference, utcOffsetMinutes: DoseDatabase.offset)

    init() throws {
        database = try DoseDatabase()
    }

    // MARK: Windows

    @Test func bolusesAreLoadedFrom405MinutesBeforeTo45MinutesAfter() throws {
        let first = try database.insert(.insulin, minutes: -405)
        let last = try database.insert(.insulin, minutes: 45)
        try database.insert(.insulin, minutes: -405, milliseconds: -1)
        try database.insert(.insulin, minutes: 45, milliseconds: 1)

        #expect(try database.load(at: reference).boluses.map(\.id) == [first, last])
    }

    @Test(arguments: [EventType.meal, .intake])
    func mealsAndIntakesAreLoadedFrom405MinutesBeforeTo45MinutesAfter(type: EventType) throws {
        let first = try database.insert(type, minutes: -405)
        let last = try database.insert(type, minutes: 45)
        try database.insert(type, minutes: -405, milliseconds: -1)
        try database.insert(type, minutes: 45, milliseconds: 1)

        let loaded = try database.load(at: reference).carbohydrate
        #expect(loaded.map(\.id) == [first, last])
        #expect(loaded.allSatisfy { $0.kind.rawValue == type.rawValue })
    }

    @Test func activitiesAreLoadedFrom360MinutesPlusTheLookbackBeforeToTheReference() throws {
        try database.settings.set(\.lookback, to: 2)
        let first = try database.insert(.activity, minutes: -480, kind: "run")
        let last = try database.insert(.activity, minutes: 0, kind: "walk")
        try database.insert(.activity, minutes: -480, milliseconds: -1, kind: "run")
        try database.insert(.activity, minutes: 0, milliseconds: 1, kind: "run")

        let loaded = try database.load(at: reference).activities
        #expect(loaded.map(\.id) == [first, last])
        #expect(loaded.map(\.kind) == ["run", "walk"])
    }

    @Test func theActivityWindowFollowsTheStoredLookback() throws {
        let old = try database.insert(.activity, minutes: -(360 + 36 * 60), kind: "run")
        #expect(try database.load(at: reference).activities.map(\.id) == [old])

        try database.settings.set(\.lookback, to: 35)
        #expect(try database.load(at: reference).activities.isEmpty)
    }

    // MARK: What is loaded

    @Test func basalDosesAreNeverLoaded() throws {
        try database.insert(.insulin, minutes: -10, value: 15, kind: "basal")
        let bolus = try database.insert(.insulin, minutes: -20, value: 4)

        let loaded = try database.load(at: reference).boluses
        #expect(loaded.map(\.id) == [bolus])
        #expect(loaded.map(\.units) == [4])
    }

    @Test func eachEventCarriesItsStoredOffset() throws {
        let elsewhere = EventLog(storage: database.storage) { DoseDatabase.zone(-300) }
        try database.insert(.insulin, minutes: -30)
        try database.insert(.insulin, minutes: -20, log: elsewhere)
        try database.insert(.intake, minutes: -30, value: 20)
        try database.insert(.meal, minutes: -20, value: 40, log: elsewhere)
        try database.insert(.activity, minutes: -30, kind: "run")
        try database.insert(.activity, minutes: -20, kind: "run", log: elsewhere)

        let context = try database.load(at: reference)
        #expect(context.boluses.map(\.time.utcOffsetMinutes) == [330, -300])
        #expect(context.carbohydrate.map(\.time.utcOffsetMinutes) == [330, -300])
        #expect(context.activities.map(\.time.utcOffsetMinutes) == [330, -300])
        #expect(context.boluses.map(\.time.instant) == [DoseDatabase.reference - 1800, DoseDatabase.reference - 1200])
    }

    @Test func aMealWithNoValueLoadsWithAbsentGramsAndOneWithAValueWithItsWholeGrams() throws {
        try database.insert(.meal, minutes: -30, value: nil)
        try database.insert(.meal, minutes: -20, value: 47)

        #expect(try database.load(at: reference).carbohydrate.map(\.grams) == [nil, 47])
    }

    @Test func theContextHoldsTheReferenceTheStoredSettingsAndTheCurrentGlucoseAtTheInstant() throws {
        try database.settings.set(\.target, to: Tenths(raw: 60))
        try database.settings.set(\.ratios[.lunch], to: Tenths(raw: 80))
        let reading = GlucoseReading(seq: 7, value: Tenths(raw: 95), time: DoseDatabase.reference - 300, provenance: .cgm)
        database.glucose.reading = reading

        let context = try database.load(at: reference)
        #expect(context.reference == reference)
        #expect(context.settings == database.settings.read().dose)
        #expect(context.glucose == reading)
        #expect(database.glucose.asked == [DoseDatabase.reference])
    }

    @Test func theInputsAreTheContextWithItsSubject() throws {
        let bolus = try database.insert(.insulin, minutes: -60, value: 4)
        let context = try database.load(at: reference)
        let subject = Subject(time: reference, grams: 60)

        let inputs = context.inputs(subject: subject)
        #expect(inputs.subject == subject)
        #expect(inputs.reference == reference)
        #expect(inputs.boluses.map(\.id) == [bolus])
        #expect(inputs.settings == context.settings)
    }

    @Test func aReadThatThrowsIsThrown() throws {
        database.glucose.fails = true
        #expect(throws: (any Error).self) { try database.load(at: reference) }
    }
}
