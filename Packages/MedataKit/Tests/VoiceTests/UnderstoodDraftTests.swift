import Foundation
import Records
import Testing
import Voice

/// What each understood request would write: `HandEntry`'s draft for the same values (voice 1.1, 2.5, 3.2, 4.1 to 4.3).
struct UnderstoodDraftTests {
    private let now = Clock.now

    private func event(_ understood: Understood, product: (InsulinKind) -> String? = { _ in nil }) throws -> EventDraft {
        guard case .event(let draft) = try understood.draft(product: product, now: now) else { throw WrongTable() }
        return draft
    }

    private struct WrongTable: Error {}

    /// Everything but the identity, which is new for each draft.
    private func expectSame(_ draft: EventDraft, _ expected: EventDraft, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(draft.type == expected.type, sourceLocation: sourceLocation)
        #expect(draft.time == expected.time, sourceLocation: sourceLocation)
        #expect(draft.value == expected.value, sourceLocation: sourceLocation)
        #expect(draft.kind == expected.kind, sourceLocation: sourceLocation)
        #expect(draft.mark == expected.mark, sourceLocation: sourceLocation)
        #expect(draft.detail == expected.detail, sourceLocation: sourceLocation)
    }

    // MARK: Names

    @Test(arguments: [
        (Understood.dose(units: 4, kind: .bolus, time: nil), "dose"), (.intake(SpokenIntake(carbs: 40, name: "lasagne")), "carbohydrate"),
        (.intake(SpokenIntake(carbs: 38, name: "Muffin", spoken: "a muffin")), "food"), (.glucose(value: 6.4, time: nil), "glucose"),
        (.activity(kind: .walk, minutes: nil, time: nil), "activity"),
    ]) func eachHasItsNameInTheDescription(understood: Understood, name: String) {
        #expect(understood.request == name)
        #expect(RequestCatalogue.bundled.described(name) != nil)
    }

    // MARK: Doses

    @Test(arguments: [(InsulinKind.bolus, "Fiasp"), (.basal, "Lantus")])
    func aDoseIsHandEntrysWithTheProductOfItsKind(kind: InsulinKind, product: String) throws {
        let draft = try event(.dose(units: 4, kind: kind, time: nil)) { $0 == .bolus ? "Fiasp" : "Lantus" }
        expectSame(draft, try HandEntry.insulin(units: 4, kind: kind, product: product, time: now, now: now))
        #expect(draft.value == 4)
        #expect(draft.kind == kind.rawValue)
    }

    @Test func aDoseWithNoProductSetHoldsNone() throws {
        #expect(try event(.dose(units: 12, kind: .basal, time: nil)).detail == [:])
    }

    // MARK: Intakes

    @Test func aFoodHoldsItsWordsAndNameBesideHandEntrysKeys() throws {
        let intake = SpokenIntake(carbs: 38, protein: 5, fat: 13, name: "Muffin", spoken: "a muffin")
        var expected = try HandEntry.intake(carbs: 38, protein: 5, fat: 13, time: now, now: now)
        expected.detail["spoken"] = .string("a muffin")
        expected.detail["food"] = .string("Muffin")
        let draft = try event(.intake(intake))
        expectSame(draft, expected)
        #expect(draft.detail == [
            "protein_g": .number(5), "fat_g": .number(13), "spoken": .string("a muffin"), "food": .string("Muffin"),
        ])
    }

    @Test func aStatedFigureHoldsOnlyWhatWasSaid() throws {
        expectSame(try event(.intake(SpokenIntake(carbs: 40))), try HandEntry.intake(carbs: 40, time: now, now: now))
        #expect(try event(.intake(SpokenIntake(carbs: 40, name: "lasagne"))).detail == ["food": .string("lasagne")])
    }

    @Test func aQuickAddKeepsItsMarkAndAlcohol() throws {
        let draft = try event(.intake(SpokenIntake(
            carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint"
        )))
        #expect(draft.mark == "quick add")
        #expect(draft.value == 17)
        #expect(draft.detail == ["alcohol_std": .number(2.2), "spoken": .string("a pint"), "food": .string("A pint")])
    }

    @Test func aFoodOfNoCarbohydrateNeedsProteinOrFat() throws {
        let butter = try event(.intake(SpokenIntake(carbs: 0, fat: 8, name: "Butter", spoken: "butter")))
        #expect(butter.value == 0)
        #expect(butter.detail["fat_g"] == .number(8))
        #expect(throws: EntryError.outOfRange) {
            try event(.intake(SpokenIntake(carbs: 0, name: "Water", spoken: "water")))
        }
    }

    // MARK: Readings and activities

    @Test func aReadingIsHandEntrys() throws {
        let expected = try HandEntry.glucose(value: 6.4, time: now, now: now)
        guard case .reading(let draft) = try Understood.glucose(value: 6.4, time: nil).draft(product: { _ in nil }, now: now) else {
            throw WrongTable()
        }
        #expect(draft.time == expected.time)
        #expect(draft.value == expected.value)
        #expect(draft.kind == expected.kind)
        #expect(draft.mark == expected.mark)
    }

    @Test(arguments: [30, nil]) func anActivityIsHandEntrys(minutes: Int?) throws {
        expectSame(
            try event(.activity(kind: .waterPolo, minutes: minutes, time: nil)),
            try HandEntry.activity(kind: .waterPolo, minutes: minutes, time: now, now: now)
        )
    }

    // MARK: Times and ranges

    @Test func aTimeSaidIsTheDrafts() throws {
        let said = Clock.ago(20)
        #expect(try event(.dose(units: 4, kind: .bolus, time: said)).time == said)
        #expect(try event(.intake(SpokenIntake(carbs: 40, time: said))).time == said)
        #expect(try event(.activity(kind: .walk, minutes: 30, time: said)).time == said)
        guard case .reading(let draft) = try Understood.glucose(value: 6.4, time: said).draft(product: { _ in nil }, now: now) else {
            throw WrongTable()
        }
        #expect(draft.time == said)
    }

    @Test(arguments: [
        Understood.dose(units: 0, kind: .bolus, time: nil), .dose(units: 61, kind: .bolus, time: nil),
        .dose(units: 4, kind: .bolus, time: Clock.ago(-1)), .intake(SpokenIntake(carbs: 1000)),
        .glucose(value: 30.1, time: nil), .activity(kind: .walk, minutes: 1000, time: nil),
    ]) func aValueOutOfRangeOrALaterTimeIsRefused(understood: Understood) {
        #expect(throws: EntryError.outOfRange) { try understood.draft(product: { _ in nil }, now: now) }
    }
}
