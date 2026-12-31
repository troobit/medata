import Foundation
import Testing
@testable import Records

/// The ranges of hand entry and what each mode writes (records 2.2, 3.2, 5.1, 6.1, 7.1–7.4).
struct HandEntryTests {
    /// The present moment of these tests; every draft is checked against it.
    private let now = base

    // MARK: Carbohydrate (3.2, 3.3)

    @Test(arguments: [1, 62, 999])
    func carbohydrateInsideItsRangeIsAccepted(carbs: Int) throws {
        let draft = try HandEntry.intake(carbs: carbs, time: now, now: now)
        #expect(draft.type == .intake)
        #expect(draft.value == Double(carbs))
        #expect(draft.kind == nil)
        #expect(draft.mark == "manual")
        #expect(draft.detail == [:])
    }

    @Test(arguments: [-1, 0, 1000])
    func carbohydrateOutsideItsRangeIsRefused(carbs: Int) {
        #expect(throws: EntryError.outOfRange) { try HandEntry.intake(carbs: carbs, time: now, now: now) }
    }

    @Test func carbohydrateOfZeroIsAcceptedOnlyWithProteinFatOrAlcohol() throws {
        #expect(throws: EntryError.outOfRange) { try HandEntry.intake(carbs: 0, protein: 0, fat: 0, time: now, now: now) }
        #expect(try HandEntry.intake(carbs: 0, fat: 10, time: now, now: now).detail == ["fat_g": .number(10)])
        #expect(try HandEntry.intake(carbs: 0, protein: 7, time: now, now: now).value == 0)

        let draft = try HandEntry.intake(carbs: 0, alcohol: 2.2, time: now, now: now)
        #expect(draft.value == 0)
        #expect(draft.detail == ["alcohol_std": .number(2.2)])
        #expect(throws: EntryError.outOfRange) { try HandEntry.intake(carbs: -1, alcohol: 2.2, time: now, now: now) }
    }

    @Test(arguments: [0, 999])
    func aMacroInsideItsRangeIsAccepted(grams: Int) throws {
        let draft = try HandEntry.intake(carbs: 30, protein: grams, fat: grams, time: now, now: now)
        #expect(draft.detail == ["protein_g": .number(Double(grams)), "fat_g": .number(Double(grams))])
    }

    @Test(arguments: [-1, 1000])
    func aMacroOutsideItsRangeIsRefused(grams: Int) {
        #expect(throws: EntryError.outOfRange) { try HandEntry.intake(carbs: 30, protein: grams, time: now, now: now) }
        #expect(throws: EntryError.outOfRange) { try HandEntry.intake(carbs: 30, fat: grams, time: now, now: now) }
    }

    @Test(arguments: [0.1, 2.2, 30.0])
    func alcoholInsideItsRangeIsAccepted(drinks: Double) throws {
        let draft = try HandEntry.intake(carbs: 17, alcohol: drinks, time: now, now: now)
        #expect(draft.detail == ["alcohol_std": .number(drinks)])
    }

    @Test(arguments: [0, 0.09, 30.1])
    func alcoholOutsideItsRangeIsRefused(drinks: Double) {
        #expect(throws: EntryError.outOfRange) { try HandEntry.intake(carbs: 17, alcohol: drinks, time: now, now: now) }
    }

    @Test func anEmptyMacroAndATypedZeroAreStoredDifferently() throws {
        let records = try RecordsDatabase()
        let empty = try records.insert(try HandEntry.intake(carbs: 30, time: now, now: now))
        let zero = try records.insert(try HandEntry.intake(carbs: 30, protein: 0, fat: 0, time: now, now: now))

        let stored = try records.read { db in
            try [empty, zero].map { try #require(try records.log.event($0.id, in: db)) }
        }
        #expect(stored[0].detail == [:])
        #expect(stored[0].protein == nil)
        #expect(stored[0].fat == nil)
        #expect(stored[0].alcohol == nil)
        #expect(stored[1].detail == ["protein_g": .number(0), "fat_g": .number(0)])
        #expect(stored[1].protein == 0)
        #expect(stored[1].fat == 0)
    }

    @Test func aPresetsIntakeIsMarkedQuickAdd() throws {
        let draft = try HandEntry.intake(carbs: 17, alcohol: 2.2, mark: HandEntry.quickAdd, time: now, now: now)
        #expect(draft.mark == "quick add")
    }

    // MARK: Insulin (5.1, 5.2)

    @Test(arguments: [1, 12, 60], InsulinKind.allCases)
    func insulinInsideItsRangeIsAccepted(units: Int, kind: InsulinKind) throws {
        let draft = try HandEntry.insulin(units: units, kind: kind, product: "NovoRapid", time: now, now: now)
        #expect(draft.type == .insulin)
        #expect(draft.value == Double(units))
        #expect(draft.kind == kind.rawValue)
        #expect(draft.mark == "manual")
        #expect(draft.detail == ["product": .string("NovoRapid")])
    }

    @Test(arguments: [-1, 0, 61])
    func insulinOutsideItsRangeIsRefused(units: Int) {
        #expect(throws: EntryError.outOfRange) {
            try HandEntry.insulin(units: units, kind: .bolus, product: nil, time: now, now: now)
        }
    }

    @Test func insulinWithNoProductSetHoldsNoProduct() throws {
        let draft = try HandEntry.insulin(units: 12, kind: .basal, product: nil, time: now, now: now)
        #expect(draft.kind == "basal")
        #expect(draft.detail == [:])
    }

    // MARK: Glucose (6.1, 6.2)

    @Test(arguments: [1.0, 6.2, 30.0])
    func glucoseInsideItsRangeGivesAManualBglReading(value: Double) throws {
        let draft = try HandEntry.glucose(value: value, time: now, now: now)
        #expect(draft.value == value)
        #expect(draft.kind == "bgl")
        #expect(draft.mark == "manual")
        #expect(draft.time == now)
    }

    @Test(arguments: [0, 0.9, 30.1])
    func glucoseOutsideItsRangeIsRefused(value: Double) {
        #expect(throws: EntryError.outOfRange) { try HandEntry.glucose(value: value, time: now, now: now) }
    }

    // MARK: Activity (7.1, 7.3, 7.4)

    @Test(arguments: ActivityKind.allCases)
    func everyActivityKindIsAcceptedWithNoDuration(kind: ActivityKind) throws {
        let draft = try HandEntry.activity(kind: kind, minutes: nil, time: now, now: now)
        #expect(draft.type == .activity)
        #expect(draft.value == nil)
        #expect(draft.kind == kind.rawValue)
        #expect(draft.mark == "manual")
        #expect(draft.detail == [:])
        // The instant is when the activity ended (7.4): the time given, unchanged.
        #expect(draft.time == now)
    }

    @Test func theActivityKindsAreStoredAsTheirNames() {
        #expect(ActivityKind.allCases.map(\.rawValue) == ["swim", "water polo", "cycle", "run", "walk", "gym", "other"])
    }

    @Test(arguments: [1, 45, 999])
    func aDurationInsideItsRangeIsAccepted(minutes: Int) throws {
        let draft = try HandEntry.activity(kind: .walk, minutes: minutes, time: now, now: now)
        #expect(draft.value == Double(minutes))
    }

    @Test(arguments: [-1, 0, 1000])
    func aDurationOutsideItsRangeIsRefused(minutes: Int) {
        #expect(throws: EntryError.outOfRange) { try HandEntry.activity(kind: .walk, minutes: minutes, time: now, now: now) }
    }

    // MARK: Time (2.2)

    @Test func aTimeAtOrBeforeThePresentMomentIsAccepted() throws {
        for time in [now, now - 0.001, now - 86_400 * 365] {
            #expect(try HandEntry.intake(carbs: 30, time: time, now: now).time == time)
            #expect(try HandEntry.insulin(units: 4, kind: .bolus, product: nil, time: time, now: now).time == time)
            #expect(try HandEntry.glucose(value: 6.2, time: time, now: now).time == time)
            #expect(try HandEntry.activity(kind: .run, minutes: nil, time: time, now: now).time == time)
        }
    }

    @Test func aTimeOneMillisecondAfterThePresentMomentIsRefused() {
        let later = ms(1)
        #expect(throws: EntryError.outOfRange) { try HandEntry.intake(carbs: 30, time: later, now: now) }
        #expect(throws: EntryError.outOfRange) {
            try HandEntry.insulin(units: 4, kind: .bolus, product: nil, time: later, now: now)
        }
        #expect(throws: EntryError.outOfRange) { try HandEntry.glucose(value: 6.2, time: later, now: now) }
        #expect(throws: EntryError.outOfRange) { try HandEntry.activity(kind: .run, minutes: nil, time: later, now: now) }
    }

    @Test func theDefaultPresentMomentIsTheClock() throws {
        #expect(throws: EntryError.outOfRange) { try HandEntry.glucose(value: 6.2, time: .now + 60) }
        #expect(try HandEntry.glucose(value: 6.2, time: .now).kind == "bgl")
    }
}
