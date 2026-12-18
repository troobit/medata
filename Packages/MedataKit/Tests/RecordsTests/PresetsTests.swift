import Foundation
import GRDB
import Platform
import Testing
@testable import Records

/// Quick-add presets over a `UserDefaults` suite of their own (3.4, 4.1, 4.2, 4.5, 4.6).
final class PresetsTests {
    private let suite = "PresetsTests-\(UUID())"
    private let defaults: UserDefaults
    private let presets: Presets

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        presets = Presets(defaults: defaults)
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    private func preset(_ name: String, carbs: Int = 30, protein: Int? = nil, fat: Int? = nil, alcohol: Double? = nil) -> Preset {
        Preset(name: name, carbs: carbs, protein: protein, fat: fat, alcohol: alcohol)
    }

    /// Clears the starting presets, so a test sees only its own.
    private func clear() {
        for preset in presets.all() {
            presets.delete(preset.id)
        }
    }

    // MARK: What a preset may hold (4.1)

    @Test(arguments: [
        ("", false), ("   ", false), ("🥣", true), ("👨‍👩‍👧", true), ("Chips", true),
        (String(repeating: "a", count: 40), true), (String(repeating: "a", count: 41), false),
        (String(repeating: "👨‍👩‍👧", count: 40), true), (String(repeating: "🥣", count: 41), false),
        ("  " + String(repeating: "a", count: 40) + " ", true),
    ])
    func nameBounds(name: String, accepted: Bool) {
        let saved = (try? presets.save(preset(name))) != nil
        #expect(saved == accepted, "\(name.count) characters")
    }

    @Test func aNameIsStoredWithoutSurroundingWhiteSpace() throws {
        clear()
        try presets.save(preset("  Chips \n"))
        #expect(presets.all().map(\.name) == ["Chips"])
    }

    @Test(arguments: [
        (0, nil, nil, nil, false), (1, nil, nil, nil, true), (999, nil, nil, nil, true), (1000, nil, nil, nil, false),
        (0, nil, nil, 2.2, true), (30, 0, 0, nil, true), (30, 1000, nil, nil, false), (30, nil, 1000, nil, false),
        (30, nil, nil, 30.1, false), (30, nil, nil, 0.0, false),
    ] as [(Int, Int?, Int?, Double?, Bool)])
    func amountsFollowTheCarbohydrateRow(carbs: Int, protein: Int?, fat: Int?, alcohol: Double?, accepted: Bool) {
        let saved = (try? presets.save(preset("Snack", carbs: carbs, protein: protein, fat: fat, alcohol: alcohol))) != nil
        #expect(saved == accepted)
    }

    @Test func twoPresetsMayShareAName() throws {
        clear()
        try presets.save(preset("Chips", carbs: 40))
        try presets.save(preset("Chips", carbs: 25))
        #expect(presets.all().map(\.carbs).sorted() == [25, 40])
    }

    @Test func saveReplacesThePresetWithTheSameID() throws {
        clear()
        var chips = preset("Chips", carbs: 40)
        try presets.save(chips)
        chips.name = "Hot chips"
        chips.carbs = 45
        try presets.save(chips)
        #expect(presets.all() == [chips])
    }

    @Test func anInvalidPresetThrowsAndStoresNothing() throws {
        #expect(throws: EntryError.outOfRange) { try self.presets.save(self.preset("", carbs: 30)) }
        #expect(defaults.object(forKey: Presets.key) == nil, "not even the starting presets")

        let before = presets.all()
        var changed = try #require(before.first)
        changed.carbs = 0
        #expect(throws: EntryError.outOfRange) { try self.presets.save(changed) }
        #expect(presets.all() == before)
    }

    // MARK: Order (4.2)

    @Test func presetsAreInAlphabeticalOrderOfName() throws {
        clear()
        let names = ["banana", "Apple pie", "10 crackers", "apple", "9 crackers", "Banana bread", "Éclair"]
        for name in names.shuffled() {
            try presets.save(preset(name))
        }
        #expect(presets.all().map(\.name) == ["9 crackers", "10 crackers", "apple", "Apple pie", "banana", "Banana bread", "Éclair"])
    }

    @Test func emojiAndTiesHaveOneOrderWhateverTheSaveOrder() throws {
        let saved = ["🥣 Weetbix", "🍺", "Chips", "chips", "Chips", "Apple", "1 pint"].map { preset($0) }
        var orders: Set<[UUID]> = []
        for _ in 0 ..< 5 {
            clear()
            for preset in saved.shuffled() {
                try presets.save(preset)
            }
            orders.insert(presets.all().map(\.id))
        }
        #expect(orders.count == 1)
        let names = presets.all().map(\.name)
        #expect(names.firstIndex(of: "1 pint")! < names.firstIndex(of: "Apple")!)
        #expect(names.firstIndex(of: "Apple")! < names.firstIndex(of: "Chips")!)
    }

    // MARK: Starting presets (4.6)

    @Test func theStartingPresetsArePresentAtFirstUse() {
        let all = presets.all()
        #expect(Set(all) == Set(Presets.starting))
        let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
        #expect(byName["A pint"]?.carbs == 17 && byName["A pint"]?.alcohol == 2.2)
        #expect(byName["🥣 Weetbix"]?.carbs == 37 && byName["🥣 Weetbix"]?.alcohol == nil)
        #expect(byName["Chips"]?.carbs == 40)
        #expect(all.allSatisfy { $0.protein == nil && $0.fat == nil })
    }

    @Test func aDeletedStartingPresetDoesNotReturn() throws {
        let pint = try #require(presets.all().first { $0.name == "A pint" })
        presets.delete(pint.id)
        #expect(Presets(defaults: defaults).all().map(\.name).sorted() == ["Chips", "🥣 Weetbix"].sorted())
    }

    @Test func deletingAllThreeLeavesNone() {
        clear()
        #expect(Presets(defaults: defaults).all().isEmpty)
        #expect(defaults.object(forKey: Presets.key) != nil)
    }

    // MARK: Presets and events (4.5)

    @Test func changingOrDeletingAPresetLeavesAnIntakeWrittenFromItUnchanged() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "PresetsTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory, schema: [RecordsSchema.create])
        let log = EventLog(storage: storage)

        var pint = try #require(presets.all().first { $0.name == "A pint" })
        let draft = try HandEntry.intake(
            carbs: pint.carbs, protein: pint.protein, fat: pint.fat, alcohol: pint.alcohol, mark: HandEntry.quickAdd, time: .now
        )
        let written = try storage.database.write { try log.insert(draft, in: $0) }

        pint.carbs = 20
        pint.name = "A large pint"
        try presets.save(pint)
        #expect(try storage.database.read { try log.event(written.id, in: $0) } == written)
        presets.delete(pint.id)
        #expect(try storage.database.read { try log.event(written.id, in: $0) } == written)
    }

    // MARK: Changes

    @Test func aSaveAndADeleteAreAnnounced() async throws {
        _ = presets.all()
        var changes = presets.changes().makeAsyncIterator()
        let chips = preset("Chips", carbs: 40)
        try presets.save(chips)
        #expect(await changes.next() != nil)
        presets.delete(chips.id)
        #expect(await changes.next() != nil)
    }
}
