import Foundation
@testable import Medata
import Navigation
import Records
import Testing

/// The entry sheet's forms, through their models (records 2.2, 2.6, 2.7, 3.3, 3.4, 5.3, 8.1–8.5).
@MainActor
struct EntryFormTests {
    private let fixture: EntryFixture
    private var services: EntryServices { fixture.services }
    private var start: Date { EntryFixture.start }

    init() throws {
        fixture = try EntryFixture()
    }

    // MARK: Save labels and interaction counts (2.7; records design, Entry sheet)

    @Test func carbohydrateTypedIsSavableAfterItsDigits() async throws {
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: services)
        #expect(!model.canSave)
        #expect(model.saveLabel == "Save")

        model.fields.carbs.type(keys: "62")
        #expect(model.canSave)
        #expect(model.saveLabel == "Save 62 g")
        #expect(model.presetActionLabel == "Save 62 g and add preset")

        try await model.save()
        let event = try #require(try fixture.events(.intake).first)
        #expect(event.value == 62)
        #expect(event.mark == "manual")
        #expect(event.detail == [:])
    }

    @Test func carbohydrateWithAlcoholNamesBothAndMayBeZeroGrams() async throws {
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: services)
        model.fields.carbs.type(keys: "17")
        model.fields.alcohol.type(keys: "22")
        #expect(model.saveLabel == "Save 17 g · 2.2 std")

        model.fields.carbs.type(keys: "0")
        #expect(model.saveLabel == "Save 170 g · 2.2 std")
        for _ in 0..<3 { model.fields.carbs.delete() }
        #expect(!model.canSave)
        model.fields.carbs.type(0)
        #expect(model.saveLabel == "Save 0 g · 2.2 std")

        // Without the alcohol, 0 g is not an entry (3.2).
        for _ in 0..<2 { model.fields.alcohol.delete() }
        #expect(!model.canSave)
    }

    @Test func anEmptyMacroIsAbsentAndATypedZeroIsZero() async throws {
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: services)
        model.fields.carbs.type(keys: "30")
        model.fields.fat.type(0)
        try await model.save()
        #expect(try fixture.events(.intake).first?.detail == ["fat_g": .number(0)])
    }

    @Test func insulinAtTheOpeningValueIsSavableAtOnce() async throws {
        var services = services
        services.product = { $0 == .bolus ? "NovoRapid" : "Tresiba" }
        let model = EntryFormModel<InsulinFields>(
            configuration: EntryConfiguration(mode: .insulin), services: services, openingUnits: 12
        )
        #expect(model.canSave)
        #expect(model.saveLabel == "Save 12 U bolus")
        #expect(!model.holdsWork)

        try await model.save()
        let event = try #require(try fixture.events(.insulin).first)
        #expect(event.value == 12)
        #expect(event.kind == "bolus")
        #expect(event.mark == "manual")
        #expect(event.product == "NovoRapid")
    }

    @Test func insulinWithNoOpeningValueWaitsForItsUnitsAndNamesItsKind() {
        let model = EntryFormModel<InsulinFields>(configuration: EntryConfiguration(mode: .insulin), services: services)
        #expect(!model.canSave)
        model.fields.units.type(keys: "8")
        model.fields.kind = .basal
        #expect(model.saveLabel == "Save 8 U basal")
        // 61 is above the maximum, so the key is discarded (2.5).
        model.fields.units.delete()
        model.fields.units.type(keys: "61")
        #expect(model.saveLabel == "Save 6 U basal")
    }

    @Test func anyValidGlucoseIsSavableWithinThreeDigits() {
        for tenths in 10...300 {
            let model = EntryFormModel<NumberEntry>(configuration: EntryConfiguration(mode: .glucose), services: services)
            let keys = String(tenths)
            model.fields.type(keys: keys)
            #expect(keys.count <= 3)
            #expect(model.canSave, "\(tenths) tenths")
        }
        let model = EntryFormModel<NumberEntry>(configuration: EntryConfiguration(mode: .glucose), services: services)
        model.fields.type(keys: "62")
        #expect(model.saveLabel == "Save 6.2 mmol/L")
        model.fields.delete()
        // 0.6 is below the range: the save control reflects it, not the keystroke (2.6).
        #expect(!model.canSave)
    }

    @Test func glucoseSavesAManualBglReading() async throws {
        let model = EntryFormModel<NumberEntry>(configuration: EntryConfiguration(mode: .glucose), services: services)
        model.fields.type(keys: "121")
        try await model.save()
        let reading = try #require(try fixture.readings().first)
        #expect(reading.value == 12.1)
        #expect(reading.kind == "bgl")
        #expect(reading.mark == "manual")
    }

    @Test func activityOfTheLastKindIsSavableAtOnce() async throws {
        try fixture.insert(try HandEntry.activity(kind: .swim, minutes: 30, time: start - 3600, now: start))
        let model = EntryFormModel<ActivityFields>(configuration: EntryConfiguration(mode: .activity), services: services)
        await model.openOnLastKind(from: services)
        #expect(model.canSave)
        #expect(model.saveLabel == "Save Swim")
        #expect(!model.holdsWork)

        model.fields.minutes.type(keys: "45")
        #expect(model.saveLabel == "Save Swim 45 min")
        try await model.save()
        let saved = try #require(try fixture.events(.activity).last)
        #expect(saved.kind == "swim")
        #expect(saved.value == 45)
        #expect(saved.mark == "manual")
    }

    @Test func activityOpensOnWalkWhenThereIsNoneAndNamesEveryKind() async {
        let model = EntryFormModel<ActivityFields>(configuration: EntryConfiguration(mode: .activity), services: services)
        await model.openOnLastKind(from: services)
        #expect(model.saveLabel == "Save Walk")
        model.fields.kind = .waterPolo
        #expect(model.saveLabel == "Save Water polo")
    }

    // MARK: Time (2.2)

    @Test func aNewRecordWithAnUntouchedTimeIsStampedInsideTheSaveAction() async throws {
        let model = EntryFormModel<NumberEntry>(configuration: EntryConfiguration(mode: .glucose), services: services)
        model.fields.type(keys: "62")
        // The sheet stays open for five minutes before the save.
        fixture.clock.now = start + 300
        try await model.save()
        #expect(try fixture.readings().map(\.time) == [start + 300])
    }

    @Test func aTimeTheUserSetIsTheTimeStored() async throws {
        let model = EntryFormModel<NumberEntry>(configuration: EntryConfiguration(mode: .glucose), services: services)
        model.fields.type(keys: "62")
        model.pick(start - 600)
        fixture.clock.now = start + 300
        try await model.save()
        #expect(try fixture.readings().map(\.time) == [start - 600])
    }

    @Test func aTimeLaterThanNowCannotBeSaved() async {
        let model = EntryFormModel<NumberEntry>(configuration: EntryConfiguration(mode: .glucose), services: services)
        model.fields.type(keys: "62")
        model.pick(start + 60)
        #expect(!model.canSave)
        await #expect(throws: EntryError.outOfRange) { try await model.save() }
        fixture.clock.now = start + 60
        #expect(model.canSave)
    }

    @Test func aTimeSetByTheOpenerIsStoredUnlessTheUserSetsAnother() async throws {
        let configuration = EntryConfiguration(mode: .carbohydrate, time: start - 7200)
        let first = EntryFormModel<CarbohydrateAmount>(configuration: configuration, services: services)
        first.fields.carbs.type(keys: "15")
        #expect(first.time.picked == start - 7200)
        try await first.save()

        let second = EntryFormModel<CarbohydrateAmount>(configuration: configuration, services: services)
        second.fields.carbs.type(keys: "15")
        second.pick(start - 3600)
        try await second.save()
        #expect(try fixture.events(.intake).map(\.time) == [start - 7200, start - 3600])
    }

    // MARK: Save and add preset (3.4)

    @Test func saveAndAddPresetWritesTheIntakeAndThenThePreset() async throws {
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: services)
        model.fields.carbs.type(keys: "62")
        model.fields.protein.type(keys: "20")
        try await model.saveAndAddPreset(named: " Pasta ", to: fixture.presets)

        #expect(try fixture.events(.intake).map(\.value) == [62])
        let preset = try #require(fixture.presets.all().first { $0.name == "Pasta" })
        #expect(preset.carbs == 62)
        #expect(preset.protein == 20)
        #expect(preset.fat == nil)
        #expect(preset.alcohol == nil)
    }

    @Test func saveAndAddPresetWithAFailingIntakeWriteSavesNoPreset() async throws {
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: services)
        model.fields.carbs.type(keys: "62")
        let before = fixture.presets.all()
        try fixture.breakWrites()

        await #expect(throws: (any Error).self) { try await model.saveAndAddPreset(named: "Pasta", to: fixture.presets) }
        #expect(fixture.presets.all() == before)
        #expect(model.holdsWork)
    }

    @Test func saveAndAddPresetWithANameThatIsNotAPresetsWritesNothing() async throws {
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: services)
        model.fields.carbs.type(keys: "62")
        let before = fixture.presets.all()
        for name in ["", "  ", String(repeating: "n", count: 41)] {
            #expect(throws: EntryError.outOfRange) { try model.preset(named: name) }
            await #expect(throws: EntryError.outOfRange) { try await model.saveAndAddPreset(named: name, to: fixture.presets) }
        }
        #expect(try fixture.events(.intake).isEmpty)
        #expect(fixture.presets.all() == before)
    }

    // MARK: Unsaved input (8.5; platform 6.10)

    @Test func aFormHoldsWorkOnceAFieldDiffersFromItsOpeningStateUntilItIsSaved() async throws {
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: services)
        #expect(!model.holdsWork)
        model.fields.carbs.type(6)
        #expect(model.holdsWork)
        model.fields.carbs.delete()
        #expect(!model.holdsWork)
        model.pick(start - 60)
        #expect(model.holdsWork)

        model.fields.carbs.type(6)
        try await model.save()
        #expect(!model.holdsWork)
    }

    // MARK: Editing (8.1–8.5)

    @Test func theEditorOpensOnTheRecordsFormWithNoMenuPresetListOrPresetAction() throws {
        let intake = try fixture.insert(try HandEntry.intake(carbs: 30, time: start, now: start))
        let insulin = try fixture.insert(try HandEntry.insulin(units: 4, kind: .basal, product: nil, time: start, now: start))
        let activity = try fixture.insert(try HandEntry.activity(kind: .gym, minutes: nil, time: start, now: start))
        let reading = try #require(
            try fixture.storage.database.write { try fixture.log.insert([try HandEntry.glucose(value: 6.2, time: start, now: start)], in: $0) }.first
        )
        let modes: [(Record, EntryMode)] = [
            (.event(intake), .carbohydrate), (.event(insulin), .insulin), (.event(activity), .activity),
            (.reading(reading), .glucose),
        ]
        for (record, mode) in modes {
            let configuration = try #require(EntryConfiguration(editing: record))
            #expect(configuration.mode == mode)
            #expect(!configuration.showsModeMenu)
            #expect(!configuration.showsPresetList)
            #expect(!configuration.showsPresetAction)
        }

        let meal = try fixture.insert(EventDraft(type: .meal, time: start, value: 47))
        #expect(EntryConfiguration(editing: .event(meal)) == nil)
    }

    @Test func aNewEntryShowsTheMenuAndThePresetListOrThePresetAction() {
        let intake = EntryConfiguration(mode: .intake)
        #expect(intake.showsModeMenu && intake.showsPresetList && !intake.showsPresetAction)
        let amount = EntryConfiguration(mode: .carbohydrate)
        #expect(amount.showsModeMenu && !amount.showsPresetList && amount.showsPresetAction)
        let insulin = EntryConfiguration(mode: .insulin)
        #expect(insulin.showsModeMenu && !insulin.showsPresetList && !insulin.showsPresetAction)

        // The menu's carbohydrate item stands for both the preset list and the amount form (2.1).
        #expect(EntryPage.modes.map(\.mode) == [.intake, .insulin, .glucose, .activity])
        #expect(EntryPage.menuItem(for: .carbohydrate) == .intake)
        #expect(EntryPage.menuItem(for: .glucose) == .glucose)
    }

    @Test func anEditedIntakeIsFilledWithItsValuesAndKeepsItsIdentityMarkAndTime() async throws {
        let stored = try fixture.insert(
            try HandEntry.intake(carbs: 17, alcohol: 2.2, mark: HandEntry.quickAdd, time: start - 3600, now: start)
        )
        let configuration = try #require(EntryConfiguration(editing: .event(stored)))
        let model = EntryFormModel<CarbohydrateAmount>(configuration: configuration, services: services)
        #expect(model.saveLabel == "Save 17 g · 2.2 std")
        #expect(model.time.picked == start - 3600)
        #expect(!model.holdsWork)

        // The first digit replaces the value the field opened with (2.4).
        model.fields.carbs.type(keys: "20")
        #expect(model.holdsWork)
        fixture.clock.now = start + 300
        try await model.save()

        let events = try fixture.events(.intake)
        #expect(events.count == 1)
        #expect(events.first?.id == stored.id)
        #expect(events.first?.seq == stored.seq)
        #expect(events.first?.mark == "quick add")
        #expect(events.first?.time == start - 3600)
        #expect(events.first?.value == 20)
        #expect(events.first?.alcohol == 2.2)
    }

    @Test func anEditedReadingMovesOnlyWhenTheUserSetsItsTime() async throws {
        let model = EntryFormModel<NumberEntry>(configuration: EntryConfiguration(mode: .glucose), services: services)
        model.fields.type(keys: "62")
        guard case .reading(let stored) = try await model.save() else {
            Issue.record("a glucose save writes a reading")
            return
        }

        let configuration = try #require(EntryConfiguration(editing: .reading(stored)))
        let editor = EntryFormModel<NumberEntry>(configuration: configuration, services: services)
        #expect(editor.saveLabel == "Save 6.2 mmol/L")
        editor.fields.type(keys: "71")
        editor.pick(start - 900)
        try await editor.save()

        let readings = try fixture.readings()
        #expect(readings.map(\.seq) == [stored.seq])
        #expect(readings.first?.value == 7.1)
        #expect(readings.first?.time == start - 900)
        #expect(readings.first?.mark == "manual")
    }

    @Test func anEditedDoseTakesTheNewKindsProductOnlyWhenItsKindChanges() async throws {
        var services = services
        services.product = { $0 == .bolus ? "Fiasp" : "Tresiba" }
        let stored = try fixture.insert(
            try HandEntry.insulin(units: 12, kind: .bolus, product: "NovoRapid", time: start, now: start)
        )
        let configuration = try #require(EntryConfiguration(editing: .event(stored)))

        let sameKind = EntryFormModel<InsulinFields>(configuration: configuration, services: services)
        sameKind.fields.units.type(keys: "10")
        try await sameKind.save()
        #expect(try fixture.events(.insulin).first?.product == "NovoRapid")
        #expect(try fixture.events(.insulin).first?.value == 10)

        let otherKind = EntryFormModel<InsulinFields>(configuration: configuration, services: services)
        otherKind.fields.kind = .basal
        try await otherKind.save()
        #expect(try fixture.events(.insulin).first?.product == "Tresiba")
        #expect(try fixture.events(.insulin).first?.kind == "basal")
    }

    @Test func anEditedActivityKeepsItsKindWhateverTheLastOneWas() async throws {
        let stored = try fixture.insert(try HandEntry.activity(kind: .gym, minutes: 40, time: start - 7200, now: start))
        try fixture.insert(try HandEntry.activity(kind: .swim, minutes: nil, time: start - 60, now: start))
        let configuration = try #require(EntryConfiguration(editing: .event(stored)))
        let model = EntryFormModel<ActivityFields>(configuration: configuration, services: services)
        await model.openOnLastKind(from: services)
        #expect(model.saveLabel == "Save Gym 40 min")
    }

    @Test func closingAnEditWithoutSavingChangesNothing() throws {
        let stored = try fixture.insert(try HandEntry.intake(carbs: 30, protein: 5, time: start - 60, now: start))
        let configuration = try #require(EntryConfiguration(editing: .event(stored)))
        do {
            let model = EntryFormModel<CarbohydrateAmount>(configuration: configuration, services: services)
            model.fields.carbs.type(keys: "99")
            model.fields.protein.delete()
            model.pick(start - 3600)
            #expect(model.holdsWork)
        }
        #expect(try fixture.events(.intake) == [stored])
    }
}
