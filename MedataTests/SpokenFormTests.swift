import Dosing
import FoodLookup
import Foundation
import GRDB
@testable import Medata
import Navigation
import Records
import Testing
import Voice

/// The entry sheet's forms opened on a dictated record (voice 6.2 to 6.5, 1.4, 2.5, 9.3): the values are those
/// said and no others, nothing is written before the save, and what is written is what voice writes through Siri.
@MainActor
struct SpokenFormTests {
    private typealias Item = SpokenEntryModel.Item

    private final class Noted {
        var records: [(record: Medata.Record, heard: Heard)] = []
    }

    private let fixture: EntryFixture
    private let noted = Noted()
    private var start: Date { EntryFixture.start }

    private static let table = FoodSource(kind: .table, name: "CoFID 2021")

    /// 47.5 g of carbohydrate, 6.3 g of protein and 20.1 g of fat in 100 g, and a usual serving of 100 g.
    private static let muffin = FoodMatch(
        food: "Muffin", figure: .per100Grams(47.5), protein: .per100Grams(6.3), fat: .per100Grams(20.1), source: table,
        amount: MatchedAmount(grams: 100, isStated: false, source: table)
    )

    init() throws {
        fixture = try EntryFixture()
        for band in Band.allCases {
            try fixture.settings.set(\.ratios[band], to: Tenths(raw: 100))
        }
    }

    private var services: EntryServices {
        var services = fixture.services
        services.afterSpokenSave = { [noted] in noted.records.append(($0, $1)) }
        return services
    }

    private func item(_ request: SpokenRequest, _ resolution: Resolution, words: String = "", time: Date? = nil, timeNotTaken: String? = nil) -> Item {
        Item(id: UUID(), request: request, resolution: resolution, words: words, timeNotTaken: timeNotTaken, time: time)
    }

    private func configuration(_ item: Item, heard: String = "the sentence") throws -> EntryConfiguration {
        try #require(EntryConfiguration(spoken: item, heard: heard))
    }

    private func dose(_ units: Int?, _ kind: InsulinKind?, time: Date? = nil) -> Item {
        let request = SpokenRequest.dose(units: units, kind: kind, time: nil)
        if let units, let kind { return item(request, .complete(.dose(units: units, kind: kind, time: time)), time: time) }
        return item(request, .needs(units == nil ? .units : .kind), time: time)
    }

    private func food(_ phrase: String, _ resolution: Resolution) -> Item {
        item(.food(phrase: phrase, place: nil, time: nil), resolution, words: phrase)
    }

    private func intake(of match: FoodMatch, phrase: String) throws -> Resolution {
        .complete(.intake(try #require(SpokenIntake(of: match, spoken: phrase, time: nil))))
    }

    private func amountForm(_ item: Item) throws -> EntryFormModel<CarbohydrateAmount> {
        EntryFormModel(configuration: try configuration(item), services: services)
    }

    private func event(_ draft: EntryDraft?) throws -> EventDraft {
        guard case .event(let event) = draft else { throw EntryError.outOfRange }
        return event
    }

    private func count(_ table: String) throws -> Int {
        try fixture.storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }

    // MARK: A dose

    @Test func aDictatedDoseOpensOnTheUnitsAndKindSaidAndIsSavedWithNoCalculation() async throws {
        // Food just eaten would give a typed dose its suggested value. A dictated one keeps what was said.
        try fixture.insert(EventDraft(type: .intake, time: start - 600, value: 60, mark: "manual"))
        let configuration = try configuration(dose(4, .basal), heard: "4 units basal")
        #expect(configuration.mode == .insulin)
        let model = InsulinFormModel(configuration: configuration, services: services)
        await model.fill()
        #expect(model.form.fields.units.scaled == 4)
        #expect(model.form.fields.kind == .basal)
        #expect(model.sourceLine == "U")
        #expect(model.form.saveLabel == "Save 4 U basal")
        #expect(try fixture.events(.insulin).isEmpty)

        try await model.save()
        let stored = try #require(try fixture.events(.insulin).first)
        #expect(try fixture.events(.insulin).count == 1)
        #expect(stored.value == 4)
        #expect(stored.kind == "basal")
        #expect(stored.mark == HandEntry.manual)
        #expect(stored.time == start)
        #expect(try count("dose_snapshot") == 0)
        // It is handed on as a record voice wrote, with the sentence.
        #expect(noted.records.map(\.record) == [.event(stored)])
        #expect(noted.records.first?.heard == Heard(route: .dictation, received: ["text": .string("4 units basal")]))
    }

    @Test func aDoseWithNoKindHasNoneSelectedAndCannotBeSavedUntilOneIs() async throws {
        let model = InsulinFormModel(configuration: try configuration(dose(4, nil)), services: services)
        await model.fill()
        #expect(model.form.fields.kind == nil)
        #expect(model.form.fields.units.scaled == 4)
        #expect(!model.form.canSave)
        await #expect(throws: EntryError.self) { try await model.save() }
        #expect(try fixture.events(.insulin).isEmpty)

        model.select(.basal)
        #expect(model.form.fields.units.scaled == 4)
        #expect(model.form.saveLabel == "Save 4 U basal")
        try await model.save()
        #expect(try fixture.events(.insulin).map(\.kind) == ["basal"])
        #expect(try fixture.events(.insulin).map(\.value) == [4])
    }

    @Test func unitsNotSaidOrOutOfRangeLeaveTheFieldEmpty() async throws {
        for request in [SpokenRequest.dose(units: nil, kind: .bolus, time: nil), .dose(units: 70, kind: .bolus, time: nil)] {
            let model = InsulinFormModel(configuration: try configuration(item(request, .needs(.units))), services: services)
            await model.fill()
            #expect(model.form.fields.units.scaled == nil)
            #expect(model.form.fields.kind == .bolus)
            #expect(!model.form.canSave)
        }
    }

    @Test func aDoseIsStoredAtTheTimeSaidAlsoWhereItsKindWasChosenOnTheSheet() async throws {
        let model = InsulinFormModel(configuration: try configuration(dose(4, nil, time: start - 1200)), services: services)
        await model.fill()
        model.select(.bolus)
        try await model.save()
        #expect(try fixture.events(.insulin).map(\.time) == [start - 1200])
    }

    @Test func aTimeNotTakenLeavesTheTimeAtThePresentAndKeepsItsWords() async throws {
        let item = item(.dose(units: 4, kind: .bolus, time: nil), .complete(.dose(units: 4, kind: .bolus, time: nil)), timeNotTaken: "at 23:00")
        let model = InsulinFormModel(configuration: try configuration(item), services: services)
        #expect(model.form.timeNotTaken == "at 23:00")
        #expect(EntryTimeRows<InsulinFields>.notTaken("at 23:00") == "“at 23:00” is not a time before now")
        try await model.save()
        #expect(try fixture.events(.insulin).map(\.time) == [start])
    }

    @Test func aTypedDoseStillOpensOnBolusAndIsNotHandedOnAsVoices() async throws {
        let model = InsulinFormModel(configuration: EntryConfiguration(mode: .insulin), services: services)
        await model.fill()
        #expect(model.form.fields.kind == .bolus)
        #expect(!model.form.isSpoken)
        model.form.fields.units.type(keys: "3")
        try await model.save()
        #expect(noted.records.isEmpty)
    }

    // MARK: A food

    @Test func aFoodOpensOnTheLookupsFiguresAndIsSavedWithItsWordsNameProteinAndFat() async throws {
        let form = try amountForm(food("a muffin", try intake(of: Self.muffin, phrase: "a muffin")))
        #expect(form.fields.carbs.scaled == 48)
        #expect(form.fields.protein.scaled == 6)
        #expect(form.fields.fat.scaled == 20)
        #expect(form.fields.alcohol.value == nil)
        #expect(form.saveLabel == "Save 48 g")
        #expect(try fixture.events(.intake).isEmpty)

        guard case .event(let stored) = try await form.save() else { throw EntryError.outOfRange }
        #expect(try fixture.events(.intake) == [stored])
        #expect(stored.value == 48)
        #expect(stored.mark == HandEntry.manual)
        #expect(stored.detail == ["spoken": .string("a muffin"), "food": .string("Muffin"), "protein_g": .number(6), "fat_g": .number(20)])
        #expect(noted.records.map(\.record) == [.event(stored)])

        // It is the record voice makes of the same values through Siri.
        let understood = Understood.intake(try #require(SpokenIntake(of: Self.muffin, spoken: "a muffin", time: nil)))
        guard case .event(let draft) = try understood.draft(product: { _ in nil }, now: start) else { throw EntryError.outOfRange }
        #expect((stored.value, stored.mark, stored.time, stored.detail) == (draft.value, draft.mark, draft.time, draft.detail))
    }

    @Test func aChangeOfWeightChangesTheThreeFiguresInProportion() throws {
        let form = try amountForm(food("a muffin", try intake(of: Self.muffin, phrase: "a muffin")))
        form.fields.weigh(200)
        #expect([form.fields.carbs.scaled, form.fields.protein.scaled, form.fields.fat.scaled] == [95, 13, 40])
        #expect(form.fields.match?.amount == MatchedAmount(servings: 2, grams: 200, isStated: true, source: nil))
        form.fields.weigh(50)
        #expect([form.fields.carbs.scaled, form.fields.protein.scaled, form.fields.fat.scaled] == [24, 3, 10])
        // The figure and the match it is worked out from agree.
        #expect(form.fields.match?.carbohydrate == 23.75)
        #expect(try event(form.draft).value == 24)
    }

    @Test func aFigureGivenByTheServingFollowsTheWeightToo() throws {
        let bar = FoodMatch(
            food: "Cereal bar", figure: .perServing(18), protein: .perServing(2), source: Self.table,
            amount: MatchedAmount(grams: 30, isStated: false, source: Self.table)
        )
        let form = try amountForm(food("a cereal bar", try intake(of: bar, phrase: "a cereal bar")))
        #expect(form.fields.carbs.scaled == 18)
        form.fields.weigh(45)
        #expect([form.fields.carbs.scaled, form.fields.protein.scaled, form.fields.fat.scaled] == [27, 3, nil])
    }

    @Test func typingInAFieldBreaksItsTieAndLeavesTheOthers() throws {
        let form = try amountForm(food("a muffin", try intake(of: Self.muffin, phrase: "a muffin")))
        form.fields.protein.type(keys: "9")
        form.fields.weigh(200)
        #expect([form.fields.carbs.scaled, form.fields.protein.scaled, form.fields.fat.scaled] == [95, 9, 40])

        form.fields.carbs.type(keys: "70")
        form.fields.weigh(100)
        #expect([form.fields.carbs.scaled, form.fields.protein.scaled, form.fields.fat.scaled] == [70, 9, 20])
        // The corrected figure is stored beside the food it was said of.
        let draft = try event(form.draft)
        #expect(draft.value == 70)
        #expect(draft.detail["food"] == .string("Muffin"))
    }

    @Test func foodsToChooseFromLeaveTheCarbohydrateEmptyUntilOneIsChosen() throws {
        let blueberry = FoodMatch(
            food: "Blueberry muffin", figure: .per100Grams(52), source: Self.table, amount: MatchedAmount(grams: 110, isStated: false, source: Self.table)
        )
        let form = try amountForm(food("a muffin", .needs(.whichFood([blueberry, Self.muffin]))))
        #expect(form.fields.carbs.scaled == nil)
        #expect(!form.canSave)
        #expect(FoodRows.title(blueberry) == "Blueberry muffin, 110 g: 57 g")

        form.fields.take(try intake(of: blueberry, phrase: "a muffin"))
        #expect([form.fields.carbs.scaled, form.fields.protein.scaled, form.fields.fat.scaled] == [57, nil, nil])
        let draft = try event(form.draft)
        #expect(draft.value == 57)
        #expect(draft.detail == ["spoken": .string("a muffin"), "food": .string("Blueberry muffin")])
    }

    @Test func aFigureTypedBeforeAFoodIsChosenIsKept() throws {
        let form = try amountForm(food("a muffin", .needs(.whichFood([Self.muffin, Self.muffin]))))
        form.fields.carbs.type(keys: "33")
        form.fields.take(try intake(of: Self.muffin, phrase: "a muffin"))
        #expect([form.fields.carbs.scaled, form.fields.protein.scaled, form.fields.fat.scaled] == [33, 6, 20])
    }

    @Test func aFoodWithNoAmountHasNoFigureUntilItsWeightIsChosen() throws {
        var milk = FoodMatch(food: "Milk", figure: .per100Grams(4.7), protein: .per100Grams(3.4), source: Self.table, amount: nil)
        let form = try amountForm(food("a glass of milk", .needs(.amount(of: milk))))
        #expect(form.fields.carbs.scaled == nil)
        #expect(!form.canSave)
        #expect(FoodRows.per100(milk) == "4.7 g carbohydrate in 100 g")
        #expect(FoodRows.title(milk) == "Milk")

        form.fields.weigh(200)
        #expect([form.fields.carbs.scaled, form.fields.protein.scaled, form.fields.fat.scaled] == [9, 7, nil])
        milk.amount = MatchedAmount(grams: 200, isStated: true, source: nil)
        #expect(form.fields.match == milk)
        #expect(try event(form.draft).detail["food"] == .string("Milk"))
    }

    @Test func aFoodNoSourceHasShowsNoFigureAndIsSavedUnderItsWordsWithTheFigureTyped() throws {
        let form = try amountForm(food("a zzzz", .needs(.carbohydrate(food: "zzzz"))))
        #expect(form.fields.carbs.scaled == nil)
        #expect(!form.canSave)
        form.fields.carbs.type(keys: "30")
        let draft = try event(form.draft)
        #expect(draft.value == 30)
        #expect(draft.mark == HandEntry.manual)
        #expect(draft.detail == ["spoken": .string("a zzzz"), "food": .string("zzzz")])
    }

    @Test func aQuickAddsNameOpensItsValuesAndIsSavedAsAQuickAdd() throws {
        let pint = SpokenIntake(carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint")
        let form = try amountForm(food("a pint", .complete(.intake(pint))))
        #expect(form.fields.carbs.scaled == 17)
        #expect(form.fields.alcohol.value == 2.2)
        let draft = try event(form.draft)
        #expect(draft.mark == HandEntry.quickAdd)
        #expect(draft.value == 17)
        #expect(draft.detail == ["spoken": .string("a pint"), "food": .string("A pint"), "alcohol_std": .number(2.2)])
    }

    @Test func aStatedFigureIsAnIntakeOfThatFigureWithNoWords() throws {
        let item = item(.carbohydrate(grams: 40, name: nil, time: nil), .complete(.intake(SpokenIntake(carbs: 40))))
        let form = try amountForm(item)
        let draft = try event(form.draft)
        #expect(draft.value == 40)
        #expect(draft.detail == [:])
        // Out of range, the field is empty.
        let none = try amountForm(self.item(.carbohydrate(grams: nil, name: nil, time: nil), .needs(.carbohydrate(food: ""))))
        #expect(none.fields.carbs.scaled == nil)
        #expect(!none.canSave)
    }

    @Test func aFoodOfNoCarbohydrateIsSavedWithItsProteinAndRefusedWithout() throws {
        let egg = FoodMatch(
            food: "Egg", figure: .per100Grams(0), protein: .per100Grams(12.6), fat: .per100Grams(9), source: Self.table,
            amount: MatchedAmount(grams: 50, isStated: false, source: Self.table)
        )
        let form = try amountForm(food("an egg", try intake(of: egg, phrase: "an egg")))
        let draft = try event(form.draft)
        #expect(draft.value == 0)
        #expect(draft.detail["protein_g"] == .number(6))

        let water = FoodMatch(food: "Water", figure: .per100Grams(0), source: Self.table, amount: MatchedAmount(grams: 250, isStated: false, source: Self.table))
        #expect(!(try amountForm(food("water", try intake(of: water, phrase: "water"))).canSave))
    }

    // MARK: A reading and an activity

    @Test func aReadingAndAnActivityOpenOnWhatWasSaid() async throws {
        let reading = item(.glucose(value: 6.4, time: nil), .complete(.glucose(value: 6.4, time: nil)))
        let glucose = EntryFormModel<NumberEntry>(configuration: try configuration(reading), services: services)
        #expect(glucose.fields.value == 6.4)
        #expect(glucose.saveLabel == "Save 6.4 mmol/L")

        // The last activity was a run; the one said is a swim.
        try fixture.insert(EventDraft(type: .activity, time: start - 3600, value: 20, kind: "run", mark: "manual"))
        let swim = item(.activity(kind: .swim, minutes: 30, time: nil), .complete(.activity(kind: .swim, minutes: 30, time: nil)))
        let activity = EntryFormModel<ActivityFields>(configuration: try configuration(swim), services: services)
        await activity.openOnLastKind(from: services)
        #expect(activity.fields.kind == .swim)
        #expect(activity.fields.minutes.scaled == 30)

        let empty = EntryFormModel<NumberEntry>(
            configuration: try configuration(item(.glucose(value: nil, time: nil), .needs(.glucose))), services: services
        )
        #expect(!empty.canSave)
    }

    @Test func wordsThatAreNoRequestHaveNoForm() {
        #expect(EntryConfiguration(spoken: Item(id: UUID(), words: "12"), heard: "12") == nil)
    }

    // MARK: Several records

    @Test func severalRecordsAreSavedInTheOrderSaidAndTheWordsNotUnderstoodLeftOut() async throws {
        let items = [
            food("a muffin", try intake(of: Self.muffin, phrase: "a muffin")), Item(id: UUID(), words: "12"), dose(4, .bolus),
            item(.glucose(value: 6.4, time: nil), .complete(.glucose(value: 6.4, time: nil))),
        ]
        var services = services
        var offered: [Event] = []
        services.afterCarbohydrateSave = { offered.append($0) }
        let list = SpokenListModel(items: items, heard: "a muffin and 12 and 4 units bolus and 6.4 glucose", services: services)
        #expect(list.saveLabel == "Save 3 records")
        #expect(list.canSave)
        #expect(try fixture.events(.intake).isEmpty)

        try await list.save()
        #expect(try fixture.events(.intake).map(\.value) == [48])
        #expect(try fixture.events(.insulin).map(\.value) == [4])
        #expect(try fixture.readings().map(\.value) == [6.4])
        #expect(try count("dose_snapshot") == 0)
        #expect(offered == (try fixture.events(.intake)))
        #expect(noted.records.count == 3)
        // Only the words not understood are left.
        #expect(list.entries.map(\.words) == ["12"])
    }

    @Test func theListCannotBeSavedWhileOneRecordLacksAValue() throws {
        let list = SpokenListModel(items: [dose(4, nil), dose(6, .basal)], heard: "4 units and 6 units basal", services: services)
        #expect(list.saveLabel == "Save 2 records")
        #expect(!list.canSave)
        guard case .insulin(let first) = list.entries.first?.form else { throw EntryError.outOfRange }
        first.select(.bolus)
        #expect(list.canSave)
    }

    @Test func whereAWriteThrowsTheRecordsWrittenLeaveTheListAndTheNextSaveWritesTheRest() async throws {
        let reading = item(.glucose(value: 6.4, time: nil), .complete(.glucose(value: 6.4, time: nil)), words: "6.4 glucose")
        let list = SpokenListModel(items: [reading, dose(4, .bolus)], heard: "6.4 glucose and 4 units bolus", services: services)
        try await fixture.storage.database.writeWithoutTransaction { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE INSERT ON event BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        await #expect(throws: (any Error).self) { try await list.save() }
        #expect(try fixture.readings().count == 1)
        #expect(list.entries.count == 1)
        #expect(list.saveLabel == "Save 1 record")

        try await fixture.storage.database.writeWithoutTransaction { try $0.execute(sql: "DROP TRIGGER refuse") }
        try await list.save()
        #expect(try fixture.readings().count == 1)
        #expect(try fixture.events(.insulin).map(\.value) == [4])
        #expect(list.entries.isEmpty)
    }

    @Test func aChoiceMadeInTheListFillsThatRecordsForm() throws {
        var muffin = food("a muffin", .needs(.whichFood([Self.muffin, Self.muffin])))
        let list = SpokenListModel(items: [muffin, dose(4, .bolus)], heard: "a muffin and 4 units bolus", services: services)
        #expect(!list.canSave)
        muffin.resolution = try intake(of: Self.muffin, phrase: "a muffin")
        list.take([muffin, dose(4, .bolus)])
        guard case .carbohydrate(let form) = list.entries.first?.form else { throw EntryError.outOfRange }
        #expect(form.fields.carbs.scaled == 48)
        #expect(list.canSave)
    }

    /// A choice made in one record must not put another record's weight back to what was first matched.
    @Test func aWeightChangedInTheListStaysWhenAnotherRecordIsChosen() throws {
        let rice = food("rice", try intake(of: Self.muffin, phrase: "rice"))
        var scone = food("a scone", .needs(.whichFood([Self.muffin, Self.muffin])))
        let list = SpokenListModel(items: [rice, scone], heard: "rice and a scone", services: services)
        guard case .carbohydrate(let first) = list.entries.first?.form else { throw EntryError.outOfRange }
        first.fields.weigh(200)
        #expect(first.fields.carbs.scaled == 95)

        scone.resolution = try intake(of: Self.muffin, phrase: "a scone")
        list.take([rice, scone])
        #expect(first.fields.carbs.scaled == 95)
        #expect(first.fields.match?.amount?.grams == 200)
        guard case .carbohydrate(let second) = list.entries.last?.form else { throw EntryError.outOfRange }
        #expect(second.fields.carbs.scaled == 48)
    }
}
