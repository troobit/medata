import Dosing
import FoodLookup
import Foundation
import GRDB
@testable import Medata
import Navigation
import Records
import Testing
import Training
import Voice

/// The entry sheet's forms opened on what was dictated, their saves and what is noted of them (voice
/// 1.5, 2.5, 3.2, 6.2 to 6.5, 7.2, 9.3). It is 08:00 UTC on 2027-01-15.
@MainActor
struct SpokenFormTests {
    private let fixture: EntryFixture
    private var start: Date { EntryFixture.start }
    private let muffin = FoodMatch.table("Muffin", per100: 47.8, protein: 6.25, fat: 13, grams: 100)

    init() throws {
        fixture = try EntryFixture()
        fixture.schedules.all().map(\.id).forEach(fixture.schedules.delete)
    }

    // MARK: Helpers

    /// The sheet's services, noting through voice as the shell has them.
    private var services: EntryServices {
        var services = fixture.services
        let voice = fixture.voice()
        services.afterSpokenSave = voice.saved
        services.afterSpokenLeft = voice.left
        return services
    }

    /// What a sentence is understood as, said into the sheet's own model.
    private func hear(_ sentence: String, _ answers: [String: FoodAnswer] = [:]) async throws -> SpokenEntryModel {
        let transcriber = DrivenTranscriber()
        let model = SpokenEntryModel(
            dictation: Dictation(transcriber: transcriber), resolver: fixture.resolver(lookup: TableLookup(answers)),
            left: services.afterSpokenLeft
        )
        model.toggle()
        try await eventually("the microphone") { model.dictation.state == .listening }
        await transcriber.hear(sentence)
        try await eventually("the words") { model.state == .listening(heard: sentence) }
        model.toggle()
        try await eventually("an answer") { !model.items.isEmpty }
        return model
    }

    private func item(_ sentence: String, _ answers: [String: FoodAnswer] = [:]) async throws -> SpokenEntryModel.Item {
        let items = try await hear(sentence, answers).items
        try #require(items.count == 1)
        return items[0]
    }

    private func opened(_ item: SpokenEntryModel.Item, from configuration: EntryConfiguration = EntryConfiguration(mode: .intake)) throws -> EntryConfiguration {
        configuration.opened(on: item, try #require(item.mode))
    }

    private func amounts(_ sentence: String, _ answers: [String: FoodAnswer] = [:]) async throws -> EntryFormModel<CarbohydrateAmount> {
        EntryFormModel(configuration: try opened(try await item(sentence, answers)), services: services)
    }

    private func dose(_ sentence: String) async throws -> InsulinFormModel {
        let model = InsulinFormModel(configuration: try opened(try await item(sentence)), services: services)
        await model.fill()
        return model
    }

    private func list(_ sentence: String, _ answers: [String: FoodAnswer] = [:]) async throws -> SpokenListModel {
        SpokenListModel(items: try await hear(sentence, answers).items, configuration: EntryConfiguration(mode: .intake), services: services)
    }

    private func snapshots() throws -> Int {
        try fixture.storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM dose_snapshot") ?? 0 }
    }

    // MARK: Doses

    /// Food that would suggest a dose of its own is there, and is not what the form opens on.
    @Test func aDoseOpensOnWhatWasSaidAndHasNoCalculation() async throws {
        try fixture.insert(EventDraft(type: .intake, time: start - 600, value: 60, mark: "manual"))
        let model = try await dose("4 units bolus")
        #expect(model.form.fields == InsulinFields(units: InsulinFields.units(4), kind: .bolus))
        #expect(model.sourceLine == "U")
        #expect(model.form.saveLabel == "Save 4 U bolus")
        #expect(model.form.holdsWork, "what was said would be lost")
        #expect(try fixture.events(.insulin).isEmpty, "nothing is stored until the save")

        fixture.clock.now += 60
        try await model.save()
        let event = try #require(try fixture.events(.insulin).first)
        #expect(event.value == 4)
        #expect(event.kind == "bolus")
        #expect(event.time == start + 60, "the moment of the save")
        #expect(event.detail == ["product": .string(event.product ?? "")])
        #expect(try snapshots() == 0)
        #expect(fixture.journal.newestFirst() == [.event(event.id)])
        #expect(!model.form.holdsWork)
    }

    @Test func aKindNotSaidIsTheUsersToChoose() async throws {
        let model = try await dose("4 units")
        #expect(model.form.fields == InsulinFields(units: InsulinFields.units(4), kind: nil))
        #expect(!model.form.canSave)
        #expect(model.form.saveLabel == "Save")
        await #expect(throws: EntryError.outOfRange) { try await model.save() }
        #expect(try fixture.events(.insulin).isEmpty)
        model.select(.basal)
        #expect(model.form.saveLabel == "Save 4 U basal", "the units said are kept")

        fixture.voiceSettings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(try await dose("4 units").form.saveLabel == "Save 4 U bolus")
        #expect(try await dose("4 units basal").form.saveLabel == "Save 4 U basal")
    }

    @Test(arguments: ["four and a half units bolus", "4 or 5 units bolus", "70 units bolus"])
    func unclearUnitsAreAnEmptyField(words: String) async throws {
        let model = try await dose(words)
        #expect(model.form.fields == InsulinFields(units: InsulinFields.units(nil), kind: .bolus))
        #expect(!model.form.canSave)
    }

    @Test func aTimeSaidIsStoredThoughTheKindWasNot() async throws {
        let model = try await dose("4 units twenty minutes ago")
        fixture.clock.now += 300
        model.select(.bolus)
        try await model.save()
        #expect(try fixture.events(.insulin).first?.time == start - 1200)
    }

    @Test func aTimeNotUnderstoodLeavesThePresentAndItsWords() async throws {
        let model = try await dose("4 units bolus yesterday")
        #expect(model.form.time.picked == start)
        #expect(model.form.spoken?.unreadTime == "yesterday")
        #expect(model.form.canSave)
    }

    // MARK: Foods

    @Test func aFoodFillsTheFormAndKeepsItsWords() async throws {
        let model = try await amounts("a muffin", ["muffin": .match(muffin)])
        #expect(model.fields == CarbohydrateAmount(carbs: 48, protein: 6, fat: 13, alcohol: nil))
        let stored = try await model.save()
        let event = try #require(try fixture.events(.intake).first)
        #expect(stored == .event(event))
        #expect(event.value == 48)
        #expect(event.mark == "manual")
        #expect(event.detail == ["protein_g": .number(6), "fat_g": .number(13), "food": .string("Muffin"), "spoken": .string("a muffin")])
        #expect(event.time == start)
    }

    @Test func anotherAmountChangesTheFiguresButNotOneTypedOver() async throws {
        let model = try await amounts("a muffin", ["muffin": .match(muffin)])
        let sheet = try await hear("a muffin", ["muffin": .match(muffin)])
        let id = sheet.items[0].id

        model.take(try #require(await sheet.choose(.amount(.grams(50), of: muffin), for: id)))
        #expect(model.fields == CarbohydrateAmount(carbs: 24, protein: 3, fat: 7, alcohol: nil))
        #expect(model.saveLabel == "Save 24 g")

        model.fields.fat.type(keys: "9")
        model.take(try #require(await sheet.choose(.amount(.grams(200), of: muffin), for: id)))
        #expect(model.fields.carbs.scaled == 96)
        #expect(model.fields.protein.scaled == 13)
        #expect(model.fields.fat.scaled == 9, "typed")
        try await model.save()
        #expect(try fixture.events(.intake).first?.detail["fat_g"] == .number(9))
    }

    /// The wheel passes several weights before it stops: the form ends on the last one's figures.
    @Test func aTurnThroughSeveralAmountsEndsOnTheLast() async throws {
        let sheet = try await hear("a muffin", ["muffin": .match(muffin)])
        let model = EntryFormModel<CarbohydrateAmount>(configuration: try opened(sheet.items[0]), services: services)
        let id = sheet.items[0].id
        let turns = stride(from: 95.0, through: 50, by: -5).map { grams in
            Task { if let item = await sheet.choose(.amount(.grams(grams), of: muffin), for: id) { model.take(item) } }
        }
        for turn in turns { await turn.value }
        #expect(model.fields == CarbohydrateAmount(carbs: 24, protein: 3, fat: 7, alcohol: nil))
        #expect(model.spoken?.match?.amount?.grams == 50)
        #expect(model.spoken == sheet.items[0])
    }

    @Test func aFoodToChooseIsEmptyUntilItIsChosen() async throws {
        let blueberry = FoodMatch.table("Blueberry muffin", per100: 60, grams: 110)
        let sheet = try await hear("a muffin", ["muffin": .choice([muffin, blueberry])])
        let model = EntryFormModel<CarbohydrateAmount>(configuration: try opened(sheet.items[0]), services: services)
        #expect(model.fields == CarbohydrateAmount())
        #expect(!model.canSave)
        model.take(try #require(await sheet.choose(.food(blueberry), for: sheet.items[0].id)))
        #expect(model.fields == CarbohydrateAmount(carbs: 66, protein: nil, fat: nil, alcohol: nil))
        try await model.save()
        #expect(try fixture.events(.intake).first?.food == "Blueberry muffin")
    }

    @Test func aFoodNoSourceHasTakesTheFigureTyped() async throws {
        let model = try await amounts("two zzzz")
        #expect(model.fields == CarbohydrateAmount())
        #expect(!model.canSave, "no figure is made up")
        model.fields.carbs.type(keys: "31")
        try await model.save()
        let event = try #require(try fixture.events(.intake).first)
        #expect(event.value == 31)
        #expect(event.detail == ["food": .string("zzzz"), "spoken": .string("two zzzz")])
    }

    @Test func aFoodOfNoCarbohydrateNeedsProteinOrFat() async throws {
        let egg = try await amounts("an egg", ["egg": .match(.table("Egg", per100: 0, protein: 12, fat: 9, grams: 50))])
        #expect(egg.fields.carbs.scaled == 0)
        #expect(egg.canSave)
        let tea = try await amounts("black tea", ["black tea": .match(.table("Tea", per100: 0, grams: 200))])
        #expect(tea.fields.carbs.scaled == 0)
        #expect(!tea.canSave)
    }

    @Test func aQuickAddGivesItsValuesAndMark() async throws {
        let source = FoodSource(kind: .quickAdd, name: "Quick add")
        let pint = FoodMatch(food: "A pint", figure: .perServing(17), source: source, amount: MatchedAmount(grams: nil, isStated: false, source: source))
        let model = try await amounts("a pint", ["pint": .match(pint)])
        #expect(model.fields == CarbohydrateAmount(carbs: 17, protein: nil, fat: nil, alcohol: 2.2))
        try await model.save()
        let event = try #require(try fixture.events(.intake).first)
        #expect(event.mark == "quick add")
        #expect(event.alcohol == 2.2)
        #expect(event.food == "A pint")
    }

    @Test func aStatedFigureIsTheRecordATypedOneIs() async throws {
        try await amounts("40 grams of carbs").save()
        let event = try #require(try fixture.events(.intake).first)
        #expect(event.value == 40)
        #expect(event.detail == [:])
    }

    // MARK: Readings and activities

    @Test func aReadingAndAnActivityFillTheirForms() async throws {
        let glucose = EntryFormModel<NumberEntry>(configuration: try opened(try await item("glucose 6.4 ten minutes ago")), services: services)
        #expect(glucose.saveLabel == "Save 6.4 mmol/L")
        try await glucose.save()
        let reading = try #require(try fixture.readings().first)
        #expect(reading.value == 6.4)
        #expect(reading.time == start - 600)
        #expect(fixture.journal.newestFirst() == [.reading(reading.seq)])

        let unclear = EntryFormModel<NumberEntry>(configuration: try opened(try await item("glucose 45")), services: services)
        #expect(unclear.fields.scaled == nil && !unclear.canSave)

        let swim = EntryFormModel<ActivityFields>(configuration: try opened(try await item("a 30 minute swim")), services: services)
        await swim.openOnLastKind(from: services)
        #expect(swim.saveLabel == "Save Swim 30 min")

        try fixture.insert(EventDraft(type: .activity, time: start, value: nil, kind: "run", mark: "manual"))
        let both = EntryFormModel<ActivityFields>(configuration: try opened(try await item("a run with a walk")), services: services)
        await both.openOnLastKind(from: services)
        #expect(both.fields.kind == nil && !both.canSave, "the last kind is not a guess at this one")
    }

    // MARK: What the sheet was opened with

    @Test func theOpenersTimeHoldsForItsOwnModeAndUnderATimeSaid() async throws {
        let low = start - 7200
        let sheet = EntryConfiguration(mode: .intake, time: low)
        #expect(try opened(try await item("a muffin"), from: sheet).time == low)
        #expect(try opened(try await item("a muffin ten minutes ago"), from: sheet).time == start - 600)
        #expect(try opened(try await item("4 units bolus"), from: sheet).time == nil)
    }

    // MARK: Several records

    @Test func oneSaveWritesEveryRecordInTheOrderSaid() async throws {
        let model = try await list("a muffin and 4 units bolus and undo that", ["muffin": .match(muffin)])
        #expect(model.rows.count == 3)
        #expect(model.saveLabel == "Save 2 records")
        #expect(model.canSave)
        try await model.save()
        #expect(try fixture.events(.intake).map(\.value) == [48])
        #expect(try fixture.events(.insulin).map(\.value) == [4])
        #expect(try snapshots() == 0)
        #expect(model.written.count == 2)
        #expect(fixture.journal.newestFirst().count == 2)
        #expect(fixture.journal.newestFirst().first == .event(try #require(try fixture.events(.insulin).first).id))
    }

    @Test func everyRecordHasToBeCompleteBeforeAnyIsSaved() async throws {
        let model = try await list("a muffin and 4 units", ["muffin": .match(muffin)])
        #expect(!model.canSave)
        guard case .insulin(let dose) = model.rows[1].form else { Issue.record("no dose"); return }
        dose.select(.bolus)
        #expect(model.canSave)
    }

    @Test func aWriteThatThrowsLeavesOnlyWhatIsNotStored() async throws {
        let model = try await list("4 units bolus and glucose 6.4")
        try await fixture.storage.database.writeWithoutTransaction { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE INSERT ON reading BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        await #expect(throws: (any Error).self) { try await model.save() }
        #expect(try fixture.events(.insulin).count == 1)
        #expect(model.rows.count == 1)
        #expect(model.saveLabel == "Save 1 record")

        try await fixture.storage.database.writeWithoutTransaction { try $0.execute(sql: "DROP TRIGGER refuse") }
        try await model.save()
        #expect(try fixture.events(.insulin).count == 1, "the dose is not stored twice")
        #expect(try fixture.readings().count == 1)
        #expect(model.written.count == 2)
    }

    // MARK: What is kept

    @Test func aRequestIsKeptWithWhatWasHeardMatchedAndStored() async throws {
        fixture.developerMode.isOn = true
        let sheet = try await hear("a muffin and 4 units bolus and glucose 6.4", ["muffin": .match(muffin)])
        let model = SpokenListModel(items: sheet.items, configuration: EntryConfiguration(mode: .intake), services: services)
        guard case .carbohydrate(let form) = model.rows[0].form else { Issue.record("no food"); return }
        form.fields.carbs.type(keys: "50")
        try await form.save()
        sheet.didSave(sheet.items[0].id)
        sheet.clear()

        // By request: the dose, the food and the reading.
        let kept = try fixture.keptRequests()
        #expect(kept.map(\.request) == ["dose", "food", "glucose"])
        #expect(kept.map(\.outcome) == [.abandoned, .recorded, .abandoned])
        #expect(kept.allSatisfy { $0.route == .dictation && $0.received == ["text": .string("a muffin and 4 units bolus and glucose 6.4")] })
        #expect(kept[1].matched?.food == "Muffin")
        #expect(kept[1].recorded?.value == 50)
        #expect(kept[1].record == .event(try #require(try fixture.events(.intake).first).id))
        #expect(kept[0].record == nil)
    }

    @Test func aRecordTypedByHandIsNotNotedAsSpoken() async throws {
        let form = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: services)
        form.fields.carbs.type(keys: "40")
        try await form.save()
        #expect(fixture.journal.newestFirst().isEmpty)
    }

    /// Undo by voice reaches a dictated record (Q18).
    @Test func aDictatedDoseCanBeUndone() async throws {
        try await dose("4 units bolus").save()
        #expect(try await fixture.voice().undoLast()?.line.hasPrefix("4 units bolus") == true)
        #expect(try fixture.events(.insulin).isEmpty)
    }
}
