import Foundation
import Records
import Testing
import Voice

/// The draft of a complete request (voice 1.1, 2.5, 3.2, 4.1 to 4.3). It is what gets stored, so each is held to
/// what `HandEntry` gives the entry sheet for the same values: the units, kind, grams and time and no others.
struct UnderstoodDraftTests {
    private let now = Clock.now
    private let said = Clock.ago(minutes: 20)

    private func event(_ understood: Understood, product: (InsulinKind) -> String? = { _ in nil }) throws -> EventDraft {
        guard case .event(let draft) = try understood.draft(product: product, now: now) else {
            throw Unexpected()
        }
        return draft
    }

    private func reading(_ understood: Understood) throws -> ReadingDraft {
        guard case .reading(let draft) = try understood.draft(product: { _ in nil }, now: now) else {
            throw Unexpected()
        }
        return draft
    }

    private struct Unexpected: Error {}

    /// Every stored field but the identity, which each draft makes anew.
    private func expectEqual(_ draft: EventDraft, _ hand: EventDraft, _ location: SourceLocation = #_sourceLocation) {
        #expect(draft.type == hand.type, sourceLocation: location)
        #expect(draft.time == hand.time, sourceLocation: location)
        #expect(draft.value == hand.value, sourceLocation: location)
        #expect(draft.kind == hand.kind, sourceLocation: location)
        #expect(draft.mark == hand.mark, sourceLocation: location)
        #expect(draft.detail == hand.detail, sourceLocation: location)
    }

    // MARK: A dose

    @Test func aDoseIsHandEntrysInsulinWithTheUnitsAndKindSaid() throws {
        for kind in InsulinKind.allCases {
            for units in [1, 4, 12, 60] {
                let draft = try event(.dose(units: units, kind: kind, time: said))
                expectEqual(draft, try HandEntry.insulin(units: units, kind: kind, product: nil, time: said, now: now))
                #expect(draft.type == .insulin)
                #expect(draft.value == Double(units))
                #expect(draft.kind == kind.rawValue)
                #expect(draft.mark == "manual")
            }
        }
    }

    @Test func aDosesProductIsTheOneSetForItsKind() throws {
        let product: (InsulinKind) -> String? = { $0 == .bolus ? "NovoRapid" : "Tresiba" }
        let bolus = try event(.dose(units: 4, kind: .bolus, time: nil), product: product)
        let basal = try event(.dose(units: 12, kind: .basal, time: nil), product: product)
        #expect(bolus.detail == ["product": .string("NovoRapid")])
        #expect(basal.detail == ["product": .string("Tresiba")])
        expectEqual(basal, try HandEntry.insulin(units: 12, kind: .basal, product: "Tresiba", time: now, now: now))
        #expect(try event(.dose(units: 4, kind: .bolus, time: nil)).detail == [:])
    }

    @Test func unitsOutsideTheirRangeAreRefused() {
        for units in [0, 61, -4, 400] {
            #expect(throws: EntryError.outOfRange) { try event(.dose(units: units, kind: .bolus, time: nil)) }
        }
    }

    // MARK: Time

    @Test func aTimeSaidIsTheDraftsTimeAndNoneIsNow() throws {
        #expect(try event(.dose(units: 4, kind: .bolus, time: said)).time == said)
        #expect(try event(.dose(units: 4, kind: .bolus, time: nil)).time == now)
        #expect(try event(.intake(SpokenIntake(carbs: 40, time: said))).time == said)
        #expect(try event(.intake(SpokenIntake(carbs: 40))).time == now)
        #expect(try event(.activity(kind: .walk, minutes: 30, time: said)).time == said)
        #expect(try event(.activity(kind: .walk, minutes: 30, time: nil)).time == now)
        #expect(try reading(.glucose(value: 6.4, time: said)).time == said)
        #expect(try reading(.glucose(value: 6.4, time: nil)).time == now)
    }

    @Test func aTimeLaterThanNowIsRefused() {
        let later = now.addingTimeInterval(60)
        #expect(throws: EntryError.outOfRange) { try event(.dose(units: 4, kind: .bolus, time: later)) }
        #expect(throws: EntryError.outOfRange) { try event(.intake(SpokenIntake(carbs: 40, time: later))) }
        #expect(throws: EntryError.outOfRange) { try reading(.glucose(value: 6.4, time: later)) }
        #expect(throws: EntryError.outOfRange) { try event(.activity(kind: .walk, minutes: nil, time: later)) }
    }

    // MARK: An intake

    @Test func aStatedFigureIsHandEntrysIntake() throws {
        let draft = try event(.intake(SpokenIntake(carbs: 40, time: said)))
        expectEqual(draft, try HandEntry.intake(carbs: 40, time: said, now: now))
        #expect(draft.value == 40)
        #expect(draft.mark == "manual")
        #expect(draft.detail == [:])
    }

    @Test func anIntakeHoldsItsWordsAndNameBesideHandEntrysKeys() throws {
        let intake = SpokenIntake(carbs: 76, protein: 9, fat: 21, name: "Muffin", spoken: "2 muffins")
        let draft = try event(.intake(intake))
        #expect(draft.value == 76)
        #expect(draft.mark == "manual")
        #expect(
            draft.detail == [
                "protein_g": .number(9), "fat_g": .number(21), "spoken": .string("2 muffins"), "food": .string("Muffin"),
            ])

        var hand = try HandEntry.intake(carbs: 76, protein: 9, fat: 21, time: now, now: now)
        hand.detail["spoken"] = .string("2 muffins")
        hand.detail["food"] = .string("Muffin")
        expectEqual(draft, hand)
    }

    @Test func aNameGivenWithAStatedFigureIsKeptWithoutWords() throws {
        let draft = try event(.intake(SpokenIntake(carbs: 40, name: "pasta")))
        #expect(draft.detail == ["food": .string("pasta")])
    }

    @Test func aQuickAddHasItsValuesAndTheMarkQuickAdd() throws {
        let intake = SpokenIntake(carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint")
        let draft = try event(.intake(intake))
        #expect(draft.mark == "quick add")
        #expect(draft.value == 17)
        #expect(draft.detail == ["alcohol_std": .number(2.2), "spoken": .string("a pint"), "food": .string("A pint")])

        var hand = try HandEntry.intake(carbs: 17, alcohol: 2.2, mark: HandEntry.quickAdd, time: now, now: now)
        hand.detail["spoken"] = .string("a pint")
        hand.detail["food"] = .string("A pint")
        expectEqual(draft, hand)
    }

    @Test func aFoodOfNoCarbohydrateIsAnIntakeWhereItHasFatOrProtein() throws {
        let fat = try event(.intake(SpokenIntake(carbs: 0, fat: 12, name: "Cheddar", spoken: "cheddar")))
        #expect(fat.value == 0)
        #expect(fat.detail["fat_g"] == .number(12))
        #expect(fat.detail["protein_g"] == nil)

        let protein = try event(.intake(SpokenIntake(carbs: 0, protein: 25, name: "Chicken", spoken: "chicken")))
        #expect(protein.value == 0)
        #expect(protein.detail["protein_g"] == .number(25))
    }

    @Test func aFoodOfNoCarbohydrateAndNothingElseIsRefused() {
        #expect(throws: EntryError.outOfRange) {
            try event(.intake(SpokenIntake(carbs: 0, name: "Water", spoken: "a glass of water")))
        }
        #expect(throws: EntryError.outOfRange) {
            try event(.intake(SpokenIntake(carbs: 0, protein: 0, fat: 0, name: "Tea", spoken: "tea")))
        }
        #expect(throws: EntryError.outOfRange) { try event(.intake(SpokenIntake(carbs: 1000))) }
    }

    // MARK: A reading and an activity

    @Test func aReadingIsHandEntrysGlucose() throws {
        let draft = try reading(.glucose(value: 6.4, time: said))
        let hand = try HandEntry.glucose(value: 6.4, time: said, now: now)
        #expect(draft.value == 6.4)
        #expect(draft.value == hand.value)
        #expect(draft.time == hand.time)
        #expect(draft.kind == "bgl")
        #expect(draft.mark == "manual")
        #expect(throws: EntryError.outOfRange) { try reading(.glucose(value: 30.1, time: nil)) }
        #expect(throws: EntryError.outOfRange) { try reading(.glucose(value: 0.9, time: nil)) }
    }

    @Test func anActivityIsHandEntrysWithOrWithoutItsMinutes() throws {
        for kind in ActivityKind.allCases {
            let timed = try event(.activity(kind: kind, minutes: 30, time: said))
            expectEqual(timed, try HandEntry.activity(kind: kind, minutes: 30, time: said, now: now))
            #expect(timed.kind == kind.rawValue)
            #expect(timed.value == 30)

            let untimed = try event(.activity(kind: kind, minutes: nil, time: said))
            expectEqual(untimed, try HandEntry.activity(kind: kind, minutes: nil, time: said, now: now))
            #expect(untimed.value == nil)
        }
        #expect(throws: EntryError.outOfRange) { try event(.activity(kind: .walk, minutes: 1000, time: nil)) }
    }
}
