import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Dosing

/// The insulin settings and their ranges (dosing 2.4, 3.1, 3.3, 4.3, 10.2, 10.4, 10.5, 12.2, 14.1).
final class InsulinSettingsTests {
    private let suite = "InsulinSettingsTests-\(UUID())"
    private let defaults: UserDefaults
    private let store: InsulinSettingsStore

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        store = InsulinSettingsStore(defaults: defaults)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private static let breakfast = Tenths(raw: 80)

    // MARK: Ranges (10.4)

    @Test func theSettingsBeforeAnyIsSetAreTheStartingOnes() {
        let settings = store.read()

        #expect(settings.bolusProduct.rawValue == "Fiasp")
        #expect(settings.basalProduct.rawValue == "Lantus")
        #expect(settings.product(for: .bolus) == "Fiasp")
        #expect(settings.product(for: .basal) == "Lantus")
        #expect(settings.lookback.rawValue == 36)
        #expect(settings.reminderInterval.rawValue == 30)
        #expect(settings.reminderRepeats.rawValue == 4)
        #expect(settings.ratios.isEmpty)
        #expect(settings.target == nil)
        #expect(settings.sensitivities.isEmpty)
        #expect(ActivityKind.allCases.allSatisfy { settings[reduction: $0].rawValue == 0 })
        #expect(settings.usualMeal == InsulinSettings.UsualMealFields())
        #expect(settings.dose == DoseSettings())
        #expect(defaults.string(forKey: "dosing.settings") == nil, "reading writes nothing")
    }

    /// `values` in range are kept and `refused` ones throw, leaving the setting as it was.
    private func check<V: RangedSetting>(
        _ setting: WritableKeyPath<InsulinSettings, V>, values: [V.RawValue], refused: [V.RawValue]
    ) throws where V.RawValue: Equatable {
        for value in values {
            try store.set(setting, to: value)
            #expect(store.read()[keyPath: setting].rawValue == value)
            #expect(InsulinSettingsStore(defaults: defaults).read()[keyPath: setting].rawValue == value)
        }
        let held = store.read()
        for value in refused {
            #expect(throws: EntryError.outOfRange, "\(value)") { try self.store.set(setting, to: value) }
            #expect(store.read() == held)
        }
    }

    private func check<V: RangedSetting>(
        _ setting: WritableKeyPath<InsulinSettings, V?>, values: [V.RawValue], refused: [V.RawValue]
    ) throws where V.RawValue: Equatable {
        for value in values {
            try store.set(setting, to: value)
            #expect(store.read()[keyPath: setting]?.rawValue == value)
            #expect(InsulinSettingsStore(defaults: defaults).read()[keyPath: setting]?.rawValue == value)
        }
        let held = store.read()
        for value in refused {
            #expect(throws: EntryError.outOfRange, "\(value)") { try self.store.set(setting, to: value) }
            #expect(store.read() == held)
        }
    }

    private func raws(_ counts: Int...) -> [Tenths] {
        counts.map(Tenths.init(raw:))
    }

    /// One emoji counts as one.
    @Test func aProductNameIsOneToFortyCharacters() throws {
        let forty = String(repeating: "é", count: 39) + "👩‍🔬"
        try check(\.bolusProduct, values: ["N", forty], refused: ["", forty + "x"])
        try check(\.basalProduct, values: ["N", forty], refused: ["", forty + "x"])
    }

    @Test(arguments: Band.allCases)
    func aRatioIsOneToSixtyGramsAUnit(band: Band) throws {
        try check(\.ratios[band], values: raws(10, 600), refused: raws(9, 601, 0, -10))
    }

    @Test func theTargetIsFourToTen() throws {
        try check(\.target, values: raws(40, 100), refused: raws(39, 101))
    }

    @Test(arguments: Band.allCases)
    func aSensitivityIsATenthToTwenty(band: Band) throws {
        try check(\.sensitivities[band], values: raws(1, 200), refused: raws(0, 201, -1))
    }

    @Test(arguments: ActivityKind.allCases)
    func aReductionIsZeroToAHundredPerCent(kind: ActivityKind) throws {
        try check(\.[reduction: kind], values: [100, 0], refused: [-1, 101])
    }

    @Test func theLookbackIsOneToSeventyTwoHours() throws {
        try check(\.lookback, values: [1, 72], refused: [0, 73])
    }

    @Test func theUsualMealIsAWindowInMinutesOfTheDayAndOneTo999Grams() throws {
        try check(\.usualMeal.start, values: [0, 1439], refused: [-1, 1440])
        try check(\.usualMeal.end, values: [0, 1439], refused: [-1, 1440])
        try check(\.usualMeal.grams, values: [1, 999], refused: [0, 1000])
    }

    @Test func theReminderIntervalIsFiveTo240InStepsOfFive() throws {
        try check(\.reminderInterval, values: [5, 35, 240], refused: [0, 4, 7, 239, 245])
    }

    @Test func theRepeatCountIsZeroToTwelve() throws {
        try check(\.reminderRepeats, values: [0, 12], refused: [-1, 13])
    }

    // MARK: Clearing (4.3, 14.1)

    @Test func theTargetOneSensitivityAndTheUsualMealCanBeCleared() throws {
        try store.set(\.target, to: Tenths(raw: 60))
        try store.set(\.sensitivities[.breakfast], to: Tenths(raw: 25))
        try store.set(\.sensitivities[.dinner], to: Tenths(raw: 30))
        try store.set(\.usualMeal.start, to: 420)
        try store.set(\.usualMeal.end, to: 540)
        try store.set(\.usualMeal.grams, to: 40)

        try store.set(\.target, to: nil)
        try store.set(\.sensitivities[.breakfast], to: nil)
        #expect(store.read().target == nil)
        #expect(store.read().sensitivities == [.dinner: Sensitivity(rawValue: Tenths(raw: 30))])
        #expect(store.read().dose.usualMeal == UsualMeal(startMinute: 420, endMinute: 540, grams: 40))

        store.clearUsualMeal()
        #expect(store.read().usualMeal == InsulinSettings.UsualMealFields())
        #expect(store.read().dose.usualMeal == nil)
    }

    @Test func theUsualMealIsOnOnlyWithItsStartItsEndAndItsGrams() throws {
        try store.set(\.usualMeal.start, to: 420)
        #expect(store.read().dose.usualMeal == nil)
        try store.set(\.usualMeal.grams, to: 40)
        #expect(store.read().dose.usualMeal == nil)
        try store.set(\.usualMeal.end, to: 540)
        #expect(store.read().dose.usualMeal == UsualMeal(startMinute: 420, endMinute: 540, grams: 40))
        try store.set(\.usualMeal.grams, to: nil)
        #expect(store.read().dose.usualMeal == nil)
    }

    // MARK: What the calculation reads

    @Test func theCalculationsSettingsAreTheStoredOnes() throws {
        try store.set(\.ratios[.breakfast], to: Self.breakfast)
        try store.set(\.sensitivities[.dinner], to: Tenths(raw: 25))
        try store.set(\.target, to: Tenths(raw: 60))
        try store.set(\.[reduction: .waterPolo], to: 20)
        try store.set(\.lookback, to: 24)

        #expect(store.read().dose == DoseSettings(
            ratios: [.breakfast: Self.breakfast], sensitivities: [.dinner: Tenths(raw: 25)], target: Tenths(raw: 60),
            reductions: [.waterPolo: 20], lookbackHours: 24, usualMeal: nil
        ))
    }

    // MARK: Storage

    /// A settings write changes nothing else (10.5).
    @Test func aWriteChangesItsOwnKeyAndNoRecord() throws {
        let database = try DosingDatabase()
        try database.insert(.insulin, at: base, value: 4, kind: "bolus")
        let records = try database.rows("event")
        let changes = try database.write { $0.totalChangesCount }
        defaults.set("[]", forKey: "dosing.schedules")
        defaults.set("other", forKey: "records.presets")

        try store.set(\.ratios[.lunch], to: Self.breakfast)

        #expect(Set(try #require(defaults.persistentDomain(forName: suite)).keys) == ["dosing.settings", "dosing.schedules", "records.presets"])
        #expect(defaults.string(forKey: "dosing.schedules") == "[]")
        #expect(defaults.string(forKey: "records.presets") == "other")
        #expect(try database.write { $0.totalChangesCount } == changes)
        #expect(try database.rows("event") == records)
    }

    /// One bad value, or a setting a later build adds, does not lose the others.
    @Test func aStoredValueThatCannotBeReadIsTheStartingOneAndTheOthersAreKept() throws {
        defaults.set(#"{"bolusProduct":"NovoRapid","lookback":99,"target":60,"ratios":{"lunch":80},"later":{"x":1}}"#, forKey: "dosing.settings")
        let settings = store.read()
        #expect(settings.bolusProduct.rawValue == "NovoRapid")
        #expect(settings.basalProduct.rawValue == "Lantus")
        #expect(settings.lookback.rawValue == 36)
        #expect(settings.target?.rawValue == Tenths(raw: 60))
        #expect(settings.ratios == [.lunch: Ratio(rawValue: Tenths(raw: 80))])

        defaults.set("{", forKey: "dosing.settings")
        #expect(store.read() == InsulinSettings())
    }

    @Test func theSettingsAreOneExportRow() throws {
        // Before any is set, the starting ones, which are the ones in force.
        let starting = try #require(store.exportSettings().first)
        #expect(try JSONDecoder().decode(InsulinSettings.self, from: Data(starting.value.utf8)) == InsulinSettings())

        try store.set(\.ratios[.breakfast], to: Self.breakfast)
        try store.set(\.[reduction: .waterPolo], to: 20)

        let rows = store.exportSettings()
        #expect(rows.map(\.owner) == ["dosing"])
        #expect(rows.map(\.key) == ["dosing.settings"])
        #expect(rows.first?.value == defaults.string(forKey: "dosing.settings"))
        let value = try #require(try JSONSerialization.jsonObject(with: Data(rows[0].value.utf8)) as? [String: Any])
        #expect(value["ratios"] as? [String: Int] == ["breakfast": 80])
        #expect(value["reductions"] as? [String: Int] == ["water polo": 20])
    }

    // MARK: Changes

    @Test func eachSetIsAnnouncedOnceAndARefusedOneIsNot() async throws {
        let changes = InsulinSettingsStore(defaults: defaults).changes()
        let count = Task {
            var count = 0
            for await _ in changes { count += 1 }
            return count
        }

        try store.set(\.lookback, to: 12)
        #expect(throws: EntryError.self) { try self.store.set(\.lookback, to: 0) }
        try store.set(\.target, to: Tenths(raw: 60))
        defaults.set("[]", forKey: "dosing.schedules")
        store.clearUsualMeal()
        try store.set(\.usualMeal.grams, to: 40)
        store.clearUsualMeal()

        try await Task.sleep(for: .milliseconds(200))
        count.cancel()
        // Clearing what was already clear changes nothing.
        #expect(await count.value == 4)
    }
}
