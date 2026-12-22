import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import Dosing

/// The model behind every dose pill (dosing 1.7, 6.2, 6.5, 6.6): it follows the records and the
/// settings, recalculates for a new subject with no read, and writes nothing.
@MainActor
final class SuggestedDoseModelTests {
    /// A clock a test moves.
    final class Clock: Sendable {
        private let time = Mutex(DoseDatabase.reference)

        var now: Date {
            get { time.withLock { $0 } }
            set { time.withLock { $0 = newValue } }
        }
    }

    /// The lines the model logs.
    final class Lines: Sendable {
        private let lines = Mutex<[String]>([])

        var all: [String] { lines.withLock { $0 } }

        func add(_ line: String) {
            lines.withLock { $0.append(line) }
        }
    }

    private let database: DoseDatabase
    private let clock = Clock()
    private let lines = Lines()
    /// 13:30 local, in the lunch band: 60 g is 6.0 U at the default ratio.
    private let reference = LocalInstant(DoseDatabase.reference, utcOffsetMinutes: DoseDatabase.offset)

    init() throws {
        database = try DoseDatabase()
    }

    private func model(_ reference: SuggestedDoseModel.Reference = .present, grams: Int? = 60) -> SuggestedDoseModel {
        let (clock, lines) = (clock, lines)
        let model = SuggestedDoseModel(
            storage: database.storage, loader: database.loader, reference: reference,
            now: { clock.now }, zone: { DoseDatabase.zone(DoseDatabase.offset) },
            log: Log(category: "dosing") { _, line in lines.add(line) }
        )
        model.subject = Subject(time: self.reference, grams: grams)
        return model
    }

    // MARK: Following the records and the settings (6.6)

    @Test func aWrittenEventADeletedEventAndAChangedSettingEachReachTheWorking() async throws {
        let model = model()
        try await eventually { model.working?.suggested == 6 }

        let bolus = try database.insert(.insulin, minutes: 0, value: 4)
        try await eventually { model.working?.remaining.units == Tenths(raw: 40) }
        #expect(model.working?.suggested == 2)

        try database.delete(bolus)
        try await eventually { model.working?.remaining.units == .zero }
        #expect(model.working?.suggested == 6)

        try database.settings.set(\.ratios[.lunch], to: Tenths(raw: 200))
        try await eventually { model.working?.suggested == 3 }
        #expect(model.working?.coverage?.ratioIsDefault == false)
    }

    @Test func aChangedLookbackLoadsTheActivitiesOfTheNewWindow() async throws {
        try database.settings.set(\.[reduction: .run], to: 50)
        try database.settings.set(\.lookback, to: 1)
        try database.insert(.activity, minutes: -90, kind: "run")
        let model = model()
        try await eventually { model.working?.suggested == 6 }

        try database.settings.set(\.lookback, to: 2)
        try await eventually { model.working?.suggested == 3 }
    }

    @Test func settingTheSubjectRecalculatesAtOnceWithNoDatabaseRead() async throws {
        let model = model()
        try await eventually { model.working?.suggested == 6 }
        let asked = database.glucose.asked.count

        model.subject = Subject(time: reference, grams: 120)
        #expect(model.working?.suggested == 12)
        model.subject = nil
        #expect(model.working?.coverage == nil)
        #expect(model.working?.suggested == 0)

        try await Task.sleep(for: .milliseconds(100))
        #expect(database.glucose.asked.count == asked)
    }

    @Test func computingLeavesTheDatabasesChangeCounterAsItWas() async throws {
        try database.insert(.insulin, minutes: -60, value: 4)
        let before = try database.changes()

        let model = model()
        try await eventually { model.working != nil }
        model.subject = Subject(time: reference, grams: 30)
        model.tick()
        try await eventually { database.glucose.asked.count >= 2 }

        #expect(try database.changes() == before)
    }

    // MARK: The reference instant

    @Test func presentTakesTheReferenceFromTheClockAndTheDevicesOffset() async throws {
        let model = model()
        try await eventually { model.working != nil }

        #expect(model.working?.reference == reference)
        #expect(database.glucose.asked == [DoseDatabase.reference])
    }

    @Test func presentRecalculatesOnTheMinuteTickSoTheCurveAdvances() async throws {
        try database.insert(.insulin, minutes: 0, value: 4)
        let model = model()
        try await eventually { model.working?.remaining.units == Tenths(raw: 40) }

        clock.now = DoseDatabase.reference + 120 * 60
        model.tick()
        try await eventually { model.working?.remaining.units == Tenths(raw: 18) }
        #expect(model.working?.reference.instant == clock.now)
    }

    @Test func atUsesTheInstantAndOffsetGivenAndDoesNotFollowTheClock() async throws {
        // 09:00 at 120 minutes west: the breakfast band, whatever the clock or the device's zone.
        let record = LocalInstant(DoseDatabase.reference + 3 * 3600, utcOffsetMinutes: -120)
        clock.now = DoseDatabase.reference + 86_400
        let model = model(.at(record))
        model.subject = Subject(time: record, grams: 60)
        try await eventually { model.working != nil }

        #expect(model.working?.reference == record)
        #expect(model.working?.correction.band == .breakfast)
        #expect(database.glucose.asked == [record.instant])

        model.tick()
        try await Task.sleep(for: .milliseconds(100))
        #expect(database.glucose.asked == [record.instant])
    }

    // MARK: Given (6.5)

    @Test func givenSumsTheBolusesWithin45MinutesEitherSideOfTheReference() async throws {
        try database.insert(.insulin, minutes: -45, value: 3)
        try database.insert(.insulin, minutes: 45, value: 2)
        try database.insert(.insulin, minutes: -46, value: 7)
        try database.insert(.insulin, minutes: 0, value: 15, kind: "basal")
        let model = model(.at(reference))

        try await eventually { model.given == 5 }
    }

    @Test func givenIsNilWithNoBolusWithin45Minutes() async throws {
        try database.insert(.insulin, minutes: -46, value: 7)
        let model = model(.at(reference))
        try await eventually { model.working != nil }

        #expect(model.given == nil)
    }

    // MARK: No dose (6.2)

    @Test func aSubjectWithAbsentGramsGivesNoWorking() async throws {
        let model = model(grams: nil)
        try await eventually { !database.glucose.asked.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.working == nil)

        model.subject = Subject(time: reference, grams: 60)
        #expect(model.working?.suggested == 6)
    }

    @Test func eachReadIsLoggedOnceWithItsDurationAndNothingElse() async throws {
        let model = model()
        try await eventually { model.working?.suggested == 6 }
        #expect(lines.all.count == 1)

        try database.insert(.insulin, minutes: 0, value: 4)
        try await eventually { model.working?.suggested == 2 }
        #expect(lines.all.count == 2)
        for line in lines.all {
            #expect(line.wholeMatch(of: /event=dose_read ms=[0-9]+/) != nil, "\(line)")
        }

        // A new subject is calculated on the context held, with no read.
        model.subject = Subject(time: reference, grams: 30)
        #expect(lines.all.count == 2)
    }

    @Test func aReadThatThrowsGivesNoWorkingAndLogsItWithNoValue() async throws {
        let model = model()
        try await eventually { model.working != nil }

        database.glucose.fails = true
        try database.insert(.insulin, minutes: 0, value: 4)
        try await eventually { model.working == nil }
        #expect(model.given == nil)
        #expect(lines.all.filter { !$0.hasPrefix("event=dose_read ") } == ["event=dose_read_failed"])

        // A later setting change reads again.
        database.glucose.fails = false
        try database.settings.set(\.lookback, to: 12)
        try await eventually { model.working?.suggested == 2 }
    }
}
