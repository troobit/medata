import Foundation
import Testing
@testable import Records

/// Quick-add presets (records 4.1, 4.2, 4.5, 4.6).
final class PresetsTests {
    private let suite = "PresetsTests-\(UUID())"
    private let defaults: UserDefaults
    private var presets: Presets { Presets(defaults: defaults) }

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    /// Presets with the starting three removed, so a test holds only what it saves.
    private func emptied() -> Presets {
        let presets = presets
        presets.all().forEach { presets.delete($0.id) }
        return presets
    }

    // MARK: Names (4.1)

    @Test(arguments: ["a", "🥣", String(repeating: "n", count: 40), String(repeating: "👨‍👩‍👧", count: 40), "  Chips \n"])
    func aNameOfOneToFortyCharactersIsSaved(name: String) throws {
        let presets = emptied()
        try presets.save(Preset(name: name, carbs: 40))
        #expect(presets.all().map(\.name) == [name.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    @Test(arguments: ["", "   ", String(repeating: "n", count: 41), String(repeating: "🥣", count: 41)])
    func aNameOutsideOneToFortyCharactersThrowsAndStoresNothing(name: String) {
        let presets = emptied()
        #expect(throws: EntryError.outOfRange) { try presets.save(Preset(name: name, carbs: 40)) }
        #expect(presets.all().isEmpty)
    }

    @Test func twoPresetsMayShareAName() throws {
        let presets = emptied()
        try presets.save(Preset(name: "Toast", carbs: 15))
        try presets.save(Preset(name: "Toast", carbs: 30))
        #expect(presets.all().map(\.name) == ["Toast", "Toast"])
        #expect(Set(presets.all().map(\.carbs)) == [15, 30])
    }

    // MARK: Amounts (4.1)

    @Test func amountsFollowTheCarbohydrateRow() throws {
        let presets = emptied()
        try presets.save(Preset(name: "Least", carbs: 1))
        try presets.save(Preset(name: "Most", carbs: 999, protein: 999, fat: 0, alcohol: 30))
        try presets.save(Preset(name: "Spirit", carbs: 0, alcohol: 0.1))
        try presets.save(Preset(name: "Cheese", carbs: 0, fat: 10))
        try presets.save(Preset(name: "Chicken", carbs: 0, protein: 30))
        #expect(presets.all().count == 5)

        let refused = [
            Preset(name: "None", carbs: 0),
            Preset(name: "Zeros", carbs: 0, protein: 0, fat: 0),
            Preset(name: "Over", carbs: 1000),
            Preset(name: "Protein", carbs: 30, protein: 1000),
            Preset(name: "Fat", carbs: 30, fat: -1),
            Preset(name: "Drink", carbs: 30, alcohol: 30.1),
        ]
        for preset in refused {
            #expect(throws: EntryError.outOfRange, "\(preset.name)") { try presets.save(preset) }
        }
        #expect(presets.all().count == 5)
    }

    @Test func savingAStoredPresetReplacesIt() throws {
        let presets = emptied()
        var preset = Preset(name: "Toast", carbs: 15, protein: 3)
        try presets.save(preset)
        preset.name = "Toast, two"
        preset.carbs = 30
        preset.protein = nil
        try presets.save(preset)
        #expect(presets.all() == [preset])

        // An invalid change throws and leaves the stored one as it was.
        var invalid = preset
        invalid.carbs = 0
        #expect(throws: EntryError.outOfRange) { try presets.save(invalid) }
        #expect(presets.all() == [preset])
    }

    // MARK: Order (4.2)

    @Test func theListIsInAlphabeticalOrderWhateverTheCaseWithDigitsByValue() throws {
        let presets = emptied()
        let names = ["banana", "Apple", "apple 10", "Apple 2", "🥣 Weetbix", "cherry", "Éclair", "2 biscuits", "10 biscuits"]
        for name in names.shuffled() {
            try presets.save(Preset(name: name, carbs: 20))
        }
        let ordered = presets.all().map(\.name)
        let letters = ordered.filter { $0 != "🥣 Weetbix" }
        #expect(letters == ["2 biscuits", "10 biscuits", "Apple", "Apple 2", "apple 10", "banana", "cherry", "Éclair"])
        // An emoji sorts where the locale puts it, and in the same place every time.
        #expect(ordered.contains("🥣 Weetbix"))
        #expect(presets.all().map(\.name) == ordered)
    }

    @Test func presetsOfOneNameAreAlwaysInTheSameOrder() throws {
        let presets = emptied()
        for carbs in 1...6 {
            try presets.save(Preset(name: "Toast", carbs: carbs))
        }
        let first = presets.all()
        #expect(first.map(\.id.uuidString) == first.map(\.id.uuidString).sorted())
        try presets.save(Preset(name: "Zebra", carbs: 1))
        #expect(Array(presets.all().prefix(6)) == first)
    }

    // MARK: Events written from a preset (4.5)

    @Test func changingOrDeletingAPresetLeavesAnIntakeWrittenFromItUnchanged() throws {
        let records = try RecordsDatabase()
        let presets = presets
        var pint = try #require(presets.all().first { $0.name == "A pint" })
        let written = try records.insert(
            try HandEntry.intake(
                carbs: pint.carbs, protein: pint.protein, fat: pint.fat, alcohol: pint.alcohol, mark: HandEntry.quickAdd,
                time: base, now: base
            )
        )
        #expect(written.value == 17)
        #expect(written.alcohol == 2.2)
        #expect(written.mark == "quick add")

        pint.carbs = 20
        pint.alcohol = nil
        try presets.save(pint)
        #expect(try records.read { try records.log.event(written.id, in: $0) } == written)

        presets.delete(pint.id)
        #expect(try records.read { try records.log.event(written.id, in: $0) } == written)
        // The event holds a copy of the values and nothing that names the preset.
        #expect(written.detail == ["alcohol_std": .number(2.2)])
    }

    // MARK: Starting presets (4.6)

    @Test func theThreeStartingPresetsArePresentAtFirstUse() {
        let all = presets.all()
        #expect(Set(all.map(\.name)) == ["A pint", "Chips", "🥣 Weetbix"])
        #expect(all.count == 3)
        let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
        #expect(byName["A pint"]?.carbs == 17)
        #expect(byName["A pint"]?.alcohol == 2.2)
        #expect(byName["🥣 Weetbix"]?.carbs == 37)
        #expect(byName["🥣 Weetbix"]?.alcohol == nil)
        #expect(byName["Chips"]?.carbs == 40)
        #expect(all.allSatisfy { $0.protein == nil && $0.fat == nil })
        #expect(Set(all) == Set(Presets.starting))
    }

    @Test func aDeletedStartingPresetStaysDeletedForANewPresets() throws {
        let chips = try #require(presets.all().first { $0.name == "Chips" })
        presets.delete(chips.id)
        #expect(Set(Presets(defaults: defaults).all().map(\.name)) == ["A pint", "🥣 Weetbix"])
    }

    @Test func deletingAllThreeLeavesNoneForANewPresets() {
        presets.all().forEach { presets.delete($0.id) }
        #expect(Presets(defaults: defaults).all().isEmpty)
        #expect(Presets(defaults: defaults).all().isEmpty)
    }

    @Test func aPresetSavedBeforeTheListIsFirstReadJoinsTheStartingThree() throws {
        try presets.save(Preset(name: "Toast", carbs: 15))
        #expect(Set(presets.all().map(\.name)) == ["A pint", "Chips", "Toast", "🥣 Weetbix"])
    }

    // MARK: Storage and changes

    @Test func thePresetsAreOneJSONArrayUnderOneKey() throws {
        let presets = emptied()
        let toast = Preset(name: "Toast", carbs: 15, protein: 0)
        try presets.save(toast)

        let text = try #require(defaults.string(forKey: "records.presets"))
        #expect(try JSONDecoder().decode([Preset].self, from: Data(text.utf8)) == [toast])

        let rows = presets.exportSettings()
        #expect(rows.count == 1)
        #expect(rows.first?.owner == "records")
        #expect(rows.first?.key == "records.presets")
        #expect(rows.first?.value == text)
    }

    @Test func aSaveOrADeleteIsAnnouncedToASubscriberOfAnotherPresets() async throws {
        let presets = emptied()
        var changes = Presets(defaults: defaults).changes().makeAsyncIterator()

        let toast = Preset(name: "Toast", carbs: 15)
        try presets.save(toast)
        await changes.next()
        #expect(Presets(defaults: defaults).all() == [toast])

        presets.delete(toast.id)
        await changes.next()
        #expect(Presets(defaults: defaults).all().isEmpty)
    }
}
