import Foundation
@testable import Medata
import Records
import Testing

/// The preset list and the preset editor, through their models (records 2.7, 4.2–4.5).
@MainActor
struct PresetListTests {
    private let fixture: EntryFixture
    private var services: EntryServices { fixture.services }
    private var start: Date { EntryFixture.start }

    init() throws {
        fixture = try EntryFixture()
    }

    @Test func theListOpensOnTheStartingPresetsAndOffersNoTime() {
        let model = IntakeModel(configuration: EntryConfiguration(mode: .intake), services: services)
        #expect(Set(model.presets.map(\.name)) == ["A pint", "Chips", "🥣 Weetbix"])
        #expect(model.presets == fixture.presets.all())
        #expect(!model.showsTime)
    }

    /// One interaction (2.7): the tap is the whole entry.
    @Test func aTapWritesOneQuickAddIntakeWithThePresetsValuesAtThatInstant() async throws {
        let model = IntakeModel(configuration: EntryConfiguration(mode: .intake), services: services)
        let pint = try #require(model.presets.first { $0.name == "A pint" })
        fixture.clock.now = start + 300
        let written = try await model.add(pint)

        let events = try fixture.events(.intake)
        #expect(events == [written])
        #expect(written.value == 17)
        #expect(written.alcohol == 2.2)
        #expect(written.mark == "quick add")
        #expect(written.time == start + 300)
        // A copy of the values, and nothing that names the preset (4.5).
        #expect(written.detail == ["alcohol_std": .number(2.2)])
    }

    @Test func aTapWritesAtTheTimeTheSheetWasOpenedWithOrTheOneTheUserThenSets() async throws {
        let model = IntakeModel(configuration: EntryConfiguration(mode: .intake, time: start - 7200), services: services)
        #expect(model.showsTime)
        #expect(model.time.picked == start - 7200)
        let chips = try #require(model.presets.first { $0.name == "Chips" })
        try await model.add(chips)
        model.pick(start - 3600)
        try await model.add(chips)
        #expect(try fixture.events(.intake).map(\.time) == [start - 7200, start - 3600])
    }

    @Test func aTapWhoseWriteFailsThrowsAndWritesNothing() async throws {
        let model = IntakeModel(configuration: EntryConfiguration(mode: .intake), services: services)
        let chips = try #require(model.presets.first { $0.name == "Chips" })
        try fixture.breakWrites()
        await #expect(throws: (any Error).self) { try await model.add(chips) }
    }

    @Test func changingOrDeletingAPresetLeavesAnIntakeWrittenFromItUnchanged() async throws {
        let model = IntakeModel(configuration: EntryConfiguration(mode: .intake), services: services)
        let chips = try #require(model.presets.first { $0.name == "Chips" })
        let written = try await model.add(chips)

        let editor = PresetEditorModel(preset: chips, presets: fixture.presets)
        editor.amount.carbs.type(keys: "55")
        try editor.save()
        #expect(try fixture.events(.intake) == [written])

        model.reload()
        let changed = try #require(model.presets.first { $0.name == "Chips" })
        #expect(changed.carbs == 55)
        model.delete(changed)
        #expect(!model.presets.contains { $0.name == "Chips" })
        #expect(try fixture.events(.intake) == [written])
    }

    // MARK: The editor (4.4)

    @Test func theEditorAddsAPreset() throws {
        let editor = PresetEditorModel(preset: nil, presets: fixture.presets)
        #expect(editor.isNew)
        #expect(!editor.canSave)
        #expect(!editor.holdsWork)

        editor.name = "Toast"
        #expect(editor.holdsWork)
        #expect(!editor.canSave)
        editor.amount.carbs.type(keys: "15")
        #expect(editor.canSave)
        try editor.save()
        #expect(!editor.holdsWork)

        let toast = try #require(fixture.presets.all().first { $0.name == "Toast" })
        #expect(toast.carbs == 15)
        #expect(fixture.presets.all().count == 4)
    }

    @Test func theEditorRenamesAndChangesAPresetInPlace() throws {
        let pint = try #require(fixture.presets.all().first { $0.name == "A pint" })
        let editor = PresetEditorModel(preset: pint, presets: fixture.presets)
        #expect(!editor.isNew)
        #expect(editor.canSave)
        #expect(editor.amount.carbs.text == "17")
        #expect(editor.amount.alcohol.text == "2.2")

        editor.name = "A half"
        editor.amount.carbs.type(keys: "9")
        editor.amount.alcohol.type(keys: "11")
        try editor.save()

        let presets = fixture.presets.all()
        #expect(presets.count == 3)
        #expect(presets.first { $0.id == pint.id } == Preset(id: pint.id, name: "A half", carbs: 9, alcohol: 1.1))
    }

    @Test func theEditorCannotSaveWhatIsNotAPreset() {
        let editor = PresetEditorModel(preset: nil, presets: fixture.presets)
        editor.amount.carbs.type(keys: "15")
        editor.name = "   "
        #expect(!editor.canSave)
        editor.name = String(repeating: "n", count: 41)
        #expect(!editor.canSave)
        #expect(throws: EntryError.outOfRange) { try editor.save() }
        editor.name = "🥣"
        #expect(editor.canSave)
        // 0 g is a preset only with alcohol (4.1).
        editor.amount.carbs.delete()
        editor.amount.carbs.delete()
        editor.amount.carbs.type(0)
        #expect(!editor.canSave)
        editor.amount.alcohol.type(keys: "15")
        #expect(editor.canSave)
    }
}
