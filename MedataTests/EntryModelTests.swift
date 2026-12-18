import Foundation
import GRDB
@testable import Medata
import MedataKit
import Platform
@testable import Records
import Testing

/// The entry sheet's forms, driven as the user would, against a database in a temporary directory
/// and presets in a `UserDefaults` suite of their own (records 2.2, 2.7, 3.3, 3.4, 4.3, 8.1–8.5).
@MainActor
final class EntryModelTests {
    /// The present moment as the forms read it; a test moves it on.
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_765_000_000)
    }

    private let directory = FileManager.default.temporaryDirectory.appending(path: "EntryModelTests-\(UUID())")
    private let suite = "EntryModelTests-\(UUID())"
    private let storage: Storage
    private let log: EventLog
    private let presets: Presets
    private let clock = Clock()
    private var carbohydrateSaved: [Event] = []
    private var context: EntryContext!

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
        presets = Presets(defaults: try #require(UserDefaults(suiteName: suite)))
        context = EntryContext(
            log: log, presets: presets, product: { $0 == "bolus" ? "Fiasp" : "Lantus" },
            carbohydrateSaved: { [unowned self] in carbohydrateSaved.append($0) }, now: { [clock] in clock.now }
        )
    }

    deinit {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    /// GRDB's synchronous `write` and `read`, which an `async` test would otherwise not reach.
    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    private func latest(_ stream: RecordStream) throws -> Event? {
        try read { try log.latest(in: stream, before: .distantFuture, in: $0) }
    }

    private func type(_ digits: String, into entry: inout NumberEntry) {
        for digit in digits.compactMap(\.wholeNumberValue) {
            entry.type(digit)
        }
    }

    // MARK: The interactions of 2.7

    @Test func aPresetTapWritesTheIntake() async throws {
        let chips = try #require(presets.all().first { $0.name == "Chips" })
        let list = PresetList(time: nil, context: context)
        try await list.write(chips)

        let intake = try #require(try latest(.intake))
        #expect(intake.value == 40 && intake.mark == "quick add" && intake.time == clock.now)
        #expect(carbohydrateSaved == [intake])
    }

    @Test func typedCarbohydrateIsItsDigitsAndOneSave() async throws {
        let form = CarbohydrateEntry(editing: nil, time: nil, context: context)
        #expect(!form.canSave && form.saveLabel == "Save")
        type("62", into: &form.amount.carbs)
        #expect(form.canSave && form.saveLabel == "Save 62 g" && form.presetLabel == "Save 62 g and add preset")
        type("22", into: &form.amount.alcohol)
        #expect(form.saveLabel == "Save 62 g · 2.2 std")

        try await form.save()
        let intake = try #require(try latest(.intake))
        #expect(intake.value == 62 && intake.mark == "manual" && intake.detail == ["alcohol_std": .number(2.2)])
        #expect(carbohydrateSaved == [intake])
    }

    @Test func insulinAtTheOpeningValueIsOneSave() async throws {
        let form = InsulinEntry(editing: nil, opening: 12, time: nil, context: context)
        #expect(form.canSave && form.saveLabel == "Save 12 U bolus" && !form.holdsWork)
        try await form.save()

        let dose = try #require(try latest(.insulin))
        #expect(dose.value == 12 && dose.kind == "bolus" && dose.mark == "manual" && dose.detail == ["product": .string("Fiasp")])
    }

    @Test func anyGlucoseValueIsThreeDigitsOrFewerThenSave() async throws {
        for tenths in HandEntry.glucoseTenths {
            let form = GlucoseEntry(editing: nil, time: nil, context: context)
            let digits = String(tenths)
            #expect(digits.count <= 3)
            type(digits, into: &form.value)
            #expect(form.canSave, "\(tenths)")
            #expect(form.saveLabel == "Save \(tenths / 10).\(tenths % 10) mmol/L")
        }
        let form = GlucoseEntry(editing: nil, time: nil, context: context)
        type("121", into: &form.value)
        try await form.save()

        let reading = try #require(try read { try log.latestReading(kind: "bgl", before: .distantFuture, in: $0) })
        #expect(reading.value == 12.1 && reading.mark == "manual")
    }

    @Test func activityOfTheLastKindIsOneSave() async throws {
        let swim = try HandEntry.activity(kind: .swim, minutes: 40, time: clock.now - 7200, now: clock.now)
        try write { try log.insert(swim, in: $0) }
        let form = ActivityEntry(editing: nil, time: nil, context: context)
        #expect(form.kind == .swim && form.canSave && form.saveLabel == "Save Swim" && !form.holdsWork)
        try await form.save()

        let activity = try #require(try latest(.activity))
        #expect(activity.kind == "swim" && activity.value == nil && activity.time == clock.now)
    }

    @Test func aNewActivityOpensOnWalkWithNoneStored() {
        #expect(ActivityEntry(editing: nil, time: nil, context: context).kind == .walk)
    }

    @Test func theSaveIsDisabledUntilEveryRequiredValueIsInRange() {
        let carbs = CarbohydrateEntry(editing: nil, time: nil, context: context)
        type("0", into: &carbs.amount.carbs)
        #expect(!carbs.canSave)
        type("1", into: &carbs.amount.alcohol)
        #expect(carbs.canSave)

        let glucose = GlucoseEntry(editing: nil, time: nil, context: context)
        type("9", into: &glucose.value)
        #expect(!glucose.canSave)

        let insulin = InsulinEntry(editing: nil, opening: nil, time: nil, context: context)
        #expect(!insulin.canSave)
        type("0", into: &insulin.units)
        #expect(!insulin.canSave)
    }

    // MARK: Save and add preset (3.4)

    @Test func saveAndAddPresetWritesTheIntakeAndThePreset() async throws {
        let form = CarbohydrateEntry(editing: nil, time: nil, context: context)
        type("30", into: &form.amount.carbs)
        type("6", into: &form.amount.protein)
        #expect(form.canAddPreset(named: "🍞"))
        #expect(!form.canAddPreset(named: "  "))

        try await form.saveAndAddPreset(named: "🍞")
        #expect(try latest(.intake)?.value == 30)
        let toast = try #require(presets.all().first { $0.name == "🍞" })
        #expect(toast.carbs == 30 && toast.protein == 6 && toast.fat == nil)
        #expect(carbohydrateSaved.count == 1)
    }

    @Test func saveAndAddPresetWithAFailingWriteSavesNoPreset() async throws {
        let before = presets.all()
        try write { try $0.execute(sql: "DROP TABLE event") }
        let form = CarbohydrateEntry(editing: nil, time: nil, context: context)
        type("30", into: &form.amount.carbs)

        await #expect(throws: (any Error).self) { try await form.saveAndAddPreset(named: "Toast") }
        #expect(presets.all() == before)
        #expect(carbohydrateSaved.isEmpty)
    }

    // MARK: Time (2.2, 4.3, 8.2)

    @Test func aNewRecordWithAnUntouchedTimeIsStampedInsideTheSave() async throws {
        let carbs = CarbohydrateEntry(editing: nil, time: nil, context: context)
        let insulin = InsulinEntry(editing: nil, opening: 4, time: nil, context: context)
        let glucose = GlucoseEntry(editing: nil, time: nil, context: context)
        let activity = ActivityEntry(editing: nil, time: nil, context: context)
        type("30", into: &carbs.amount.carbs)
        type("62", into: &glucose.value)
        let opened = clock.now
        clock.now = opened + 300

        try await carbs.save()
        try await insulin.save()
        try await glucose.save()
        try await activity.save()

        #expect(try [latest(.intake)?.time, latest(.insulin)?.time, latest(.activity)?.time] == Array(repeating: opened + 300, count: 3))
        #expect(try read { try log.latestReading(kind: "bgl", before: .distantFuture, in: $0) }?.time == opened + 300)
    }

    @Test func aTimeTheUserSetsIsSaved() async throws {
        let form = GlucoseEntry(editing: nil, time: nil, context: context)
        type("55", into: &form.value)
        form.time.set(clock.now - 3600)
        #expect(form.holdsWork)
        clock.now += 60
        try await form.save()
        #expect(try read { try log.latestReading(kind: "bgl", before: .distantFuture, in: $0) }?.time == clock.now - 3660)
    }

    @Test func aPresetTapWritesAtTheTimeTheOpenerSet() async throws {
        let opener = clock.now - 600
        let list = PresetList(time: opener, context: context)
        clock.now += 60
        try await list.write(try #require(list.presets.first))
        #expect(try latest(.intake)?.time == opener)

        let untimed = PresetList(time: nil, context: context)
        #expect(untimed.time == nil)
    }

    // MARK: Editing (8.1–8.5)

    @Test func theEditorOpensOnTheRecordsOwnForm() {
        let event = { (type: EventType) in
            Event(seq: 1, id: UUID(), type: type, time: .now, zone: "UTC", zoneOffset: 0, value: 1, kind: nil, mark: "manual", detail: [:])
        }
        let reading = Reading(seq: 1, time: .now, value: 6, kind: "bgl", mark: "manual", zone: "UTC", zoneOffset: 0)
        #expect(EntryConfiguration(editing: .event(event(.intake))).mode == .carbohydrate)
        #expect(EntryConfiguration(editing: .event(event(.insulin))).mode == .insulin)
        #expect(EntryConfiguration(editing: .event(event(.activity))).mode == .activity)
        #expect(EntryConfiguration(editing: .reading(reading)).mode == .glucose)
        #expect(EntryConfiguration(editing: .reading(reading)).editedReading == reading)
    }

    @Test func anEditedIntakeKeepsItsIdentityMarkAndTime() async throws {
        let chips = try #require(presets.all().first { $0.name == "Chips" })
        try await PresetList(time: nil, context: context).write(chips)
        let stored = try #require(try latest(.intake))
        carbohydrateSaved = []
        clock.now += 3600

        let form = CarbohydrateEntry(editing: stored, time: nil, context: context)
        #expect(form.amount.carbs.scaled == 40 && !form.holdsWork && form.saveLabel == "Save 40 g")
        type("35", into: &form.amount.carbs)
        #expect(form.amount.carbs.scaled == 35, "the first digit replaces the stored value")
        #expect(form.holdsWork)
        try await form.save()

        let edited = try #require(try read { try log.event(stored.id, in: $0) })
        #expect(edited.seq == stored.seq && edited.mark == "quick add" && edited.time == stored.time && edited.value == 35)
        #expect(carbohydrateSaved.isEmpty, "an edit does not offer a bolus")
    }

    @Test func anEditedDoseTakesTheNewKindsProductOnlyWhenTheKindChanges() async throws {
        let basal = try HandEntry.insulin(units: 10, kind: "basal", product: "Toujeo", time: clock.now - 60, now: clock.now)
        try write { try log.insert(basal, in: $0) }
        let stored = try #require(try latest(.insulin))

        let sameKind = InsulinEntry(editing: stored, opening: nil, time: nil, context: context)
        type("12", into: &sameKind.units)
        try await sameKind.save()
        #expect(try read { try log.event(stored.id, in: $0) }?.detail["product"] == .string("Toujeo"))

        let otherKind = InsulinEntry(editing: try #require(try latest(.insulin)), opening: nil, time: nil, context: context)
        otherKind.kind = "bolus"
        try await otherKind.save()
        let edited = try #require(try read { try log.event(stored.id, in: $0) })
        #expect(edited.kind == "bolus" && edited.value == 12 && edited.detail["product"] == .string("Fiasp"))
    }

    @Test func anEditedReadingAndActivityKeepTheirIdentity() async throws {
        let meter = try HandEntry.glucose(value: 6.2, time: clock.now - 600, now: clock.now)
        let reading = try #require(try write { try log.insert([meter], in: $0) }.first)
        let glucose = GlucoseEntry(editing: reading, time: nil, context: context)
        #expect(glucose.value.text == "6.2")
        type("71", into: &glucose.value)
        try await glucose.save()
        let after = try #require(try read { try log.latestReading(kind: "bgl", before: .distantFuture, in: $0) })
        #expect(after.seq == reading.seq && after.value == 7.1 && after.time == reading.time)

        let gym = try HandEntry.activity(kind: .gym, minutes: 50, time: clock.now - 600, now: clock.now)
        let activity = try write { try log.insert(gym, in: $0) }
        let form = ActivityEntry(editing: activity, time: nil, context: context)
        #expect(form.kind == .gym && form.minutes.scaled == 50)
        form.minutes.delete()
        try await form.save()
        let edited = try #require(try read { try log.event(activity.id, in: $0) })
        #expect(edited.value == nil && edited.kind == "gym" && edited.time == activity.time)
    }

    @Test func closingAnEditWithoutSavingChangesNothing() throws {
        let run = try HandEntry.activity(kind: .run, minutes: 30, time: clock.now - 600, now: clock.now)
        let stored = try write { try log.insert(run, in: $0) }
        let form = ActivityEntry(editing: stored, time: nil, context: context)
        form.kind = .cycle
        type("90", into: &form.minutes)
        form.time.set(clock.now - 60)
        #expect(form.holdsWork)

        #expect(try read { try log.event(stored.id, in: $0) } == stored)
    }

    // MARK: Presets (4.4)

    @Test func thePresetEditorAddsAndChangesAPreset() throws {
        let new = PresetEditor(preset: nil, presets: presets)
        #expect(new.isNew && !new.canSave && !new.holdsWork)
        new.name = "Toast"
        #expect(!new.canSave)
        type("30", into: &new.amount.carbs)
        #expect(new.canSave && new.holdsWork)
        try new.save()
        let toast = try #require(presets.all().first { $0.name == "Toast" })

        let rename = PresetEditor(preset: toast, presets: presets)
        rename.name = "Buttered toast"
        try rename.save()
        #expect(presets.all().filter { $0.id == toast.id }.map(\.name) == ["Buttered toast"])
    }
}
