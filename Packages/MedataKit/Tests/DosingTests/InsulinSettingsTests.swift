import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Dosing

/// The insulin settings and their ranges (dosing section 10; 2.4, 3.1, 3.3, 4.3, 12.2, 14.1).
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

    // MARK: Until set

    @Test func untilSetTheSettingsAreTheStartingOnes() {
        let settings = store.read()
        #expect(settings.bolusProduct.raw == "Fiasp")
        #expect(settings.basalProduct.raw == "Lantus")
        #expect(settings.lookback.raw == 36)
        #expect(ActivityKind.allCases.allSatisfy { settings[reduction: $0].raw == 0 })
        #expect(settings.reminderInterval.raw == 30)
        #expect(settings.repeats.raw == 4)
        #expect(settings.ratios.isEmpty)
        #expect(settings.target == nil)
        #expect(settings.sensitivities.isEmpty)
        #expect(settings.usualMeal == nil)
        #expect(settings.dose == DoseSettings())
        #expect(defaults.object(forKey: "dosing.settings") == nil)
    }

    // MARK: Ranges: one test per row of the settings table, at each edge

    @Test(arguments: [(String(repeating: "a", count: 1), true), (String(repeating: "é", count: 40), true), ("", false), (String(repeating: "a", count: 41), false)])
    func aProductNameIs1To40Characters(name: String, held: Bool) throws {
        try expect(held, was: "Fiasp", now: name, read: { $0.bolusProduct.raw }) { try store.set(\.bolusProduct, to: name) }
        try expect(held, was: "Lantus", now: name, read: { $0.basalProduct.raw }) { try store.set(\.basalProduct, to: name) }
    }

    @Test(arguments: [(10, true), (600, true), (9, false), (601, false), (0, false), (-50, false)])
    func aRatioIs1To60GramsAUnit(raw: Int, held: Bool) throws {
        for band in Band.allCases {
            try expect(held, was: nil, now: Tenths(raw: raw), read: { $0.ratios[band]?.raw }) {
                try store.set(\.ratios[band], to: Tenths(raw: raw))
            }
        }
    }

    @Test(arguments: [(40, true), (100, true), (39, false), (101, false)])
    func theCorrectionTargetIs4To10(raw: Int, held: Bool) throws {
        try expect(held, was: nil, now: Tenths(raw: raw), read: { $0.target?.raw }) { try store.set(\.target, to: Tenths(raw: raw)) }
    }

    @Test(arguments: [(1, true), (200, true), (0, false), (201, false)])
    func aSensitivityIsOneTenthTo20(raw: Int, held: Bool) throws {
        for band in Band.allCases {
            try expect(held, was: nil, now: Tenths(raw: raw), read: { $0.sensitivities[band]?.raw }) {
                try store.set(\.sensitivities[band], to: Tenths(raw: raw))
            }
        }
    }

    @Test(arguments: [(0, true), (100, true), (-1, false), (101, false)])
    func aReductionIs0To100PerCent(percent: Int, held: Bool) throws {
        for kind in ActivityKind.allCases {
            // Set to something else first, so that holding 0 is seen.
            try store.set(\.[reduction: kind], to: 7)
            try expect(held, was: 7, now: percent, read: { $0[reduction: kind].raw }) { try store.set(\.[reduction: kind], to: percent) }
        }
    }

    @Test(arguments: [(1, true), (72, true), (0, false), (73, false)])
    func theLookbackIs1To72Hours(hours: Int, held: Bool) throws {
        try expect(held, was: 36, now: hours, read: { $0.lookback.raw }) { try store.set(\.lookback, to: hours) }
    }

    @Test(arguments: [(1, true), (999, true), (0, false), (1000, false)])
    func theUsualMealIs1To999Grams(grams: Int, held: Bool) throws {
        try expect(held, was: nil, now: grams, read: { $0.usualMealGrams?.raw }) { try store.set(\.usualMealGrams, to: grams) }
    }

    @Test(arguments: [(0, true), (1439, true), (-1, false), (1440, false)])
    func theUsualMealsWindowIsInMinutesOfTheDay(minute: Int, held: Bool) throws {
        try expect(held, was: nil, now: minute, read: { $0.usualMealStart?.raw }) { try store.set(\.usualMealStart, to: minute) }
        try expect(held, was: nil, now: minute, read: { $0.usualMealEnd?.raw }) { try store.set(\.usualMealEnd, to: minute) }
    }

    @Test(arguments: [(5, true), (240, true), (0, false), (245, false), (32, false), (7, false)])
    func theReminderIntervalIs5To240MinutesInStepsOf5(minutes: Int, held: Bool) throws {
        try expect(held, was: 30, now: minutes, read: { $0.reminderInterval.raw }) { try store.set(\.reminderInterval, to: minutes) }
    }

    @Test(arguments: [(0, true), (12, true), (-1, false), (13, false)])
    func theRepeatCountIs0To12(count: Int, held: Bool) throws {
        try expect(held, was: 4, now: count, read: { $0.repeats.raw }) { try store.set(\.repeats, to: count) }
    }

    // MARK: The usual meal and clearing

    @Test func theUsualMealIsOnOnlyWithStartEndAndGramsAllSet() throws {
        try store.set(\.usualMealStart, to: 7 * 60)
        #expect(store.read().usualMeal == nil)
        try store.set(\.usualMealGrams, to: 40)
        #expect(store.read().usualMeal == nil)
        try store.set(\.usualMealEnd, to: 9 * 60)
        #expect(store.read().usualMeal == UsualMeal(startMinute: 420, endMinute: 540, grams: 40))
        #expect(store.read().dose.usualMeal == UsualMeal(startMinute: 420, endMinute: 540, grams: 40))
    }

    @Test func clearingTheTargetASensitivityAndTheUsualMealMakesEachAbsentAgain() throws {
        try store.set(\.target, to: Tenths(raw: 60))
        try store.set(\.sensitivities[.breakfast], to: Tenths(raw: 25))
        try store.set(\.sensitivities[.lunch], to: Tenths(raw: 30))
        try store.set(\.usualMealStart, to: 420)
        try store.set(\.usualMealEnd, to: 540)
        try store.set(\.usualMealGrams, to: 40)

        try store.set(\.target, to: nil)
        try store.set(\.sensitivities[.breakfast], to: nil)
        try store.set(\.usualMealStart, to: nil)
        try store.set(\.usualMealEnd, to: nil)
        try store.set(\.usualMealGrams, to: nil)

        var expected = InsulinSettings()
        expected.sensitivities[.lunch] = Sensitivity(Tenths(raw: 30))
        #expect(store.read() == expected)
    }

    // MARK: What the calculation reads

    @Test func theCalculationReadsTheSetValuesAsPlainOnes() throws {
        try store.set(\.ratios[.dinner], to: Tenths(raw: 80))
        try store.set(\.sensitivities[.overnight], to: Tenths(raw: 30))
        try store.set(\.target, to: Tenths(raw: 55))
        try store.set(\.[reduction: .waterPolo], to: 30)
        try store.set(\.lookback, to: 24)

        #expect(store.read().dose == DoseSettings(
            ratios: [.dinner: Tenths(raw: 80)], sensitivities: [.overnight: Tenths(raw: 30)], target: Tenths(raw: 55),
            reductions: ["water polo": 30], lookbackHours: 24
        ))
        #expect(store.read().product(for: .bolus).raw == "Fiasp")
        #expect(store.read().product(for: .basal).raw == "Lantus")
    }

    // MARK: Storage

    @Test func aWriteChangesTheSettingsKeyAndNothingElse() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "InsulinSettingsTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory, schema: [EventLog.schema, DosingSchema.create])
        defaults.set("[]", forKey: "dosing.schedules")
        let version = try storage.database.read { try Int.fetchOne($0, sql: "PRAGMA data_version") }
        let changes = try storage.database.write { $0.totalChangesCount }

        try store.set(\.ratios[.lunch], to: Tenths(raw: 80))
        try store.set(\.target, to: nil)

        #expect(try storage.database.read { try Int.fetchOne($0, sql: "PRAGMA data_version") } == version)
        #expect(try storage.database.write { $0.totalChangesCount } == changes)
        #expect(defaults.string(forKey: "dosing.schedules") == "[]")
        #expect(Set(try #require(defaults.persistentDomain(forName: suite)).keys) == ["dosing.settings", "dosing.schedules"])
    }

    @Test func theSettingsSurviveANewStoreOverTheSameDefaults() throws {
        try store.set(\.bolusProduct, to: "NovoRapid")
        try store.set(\.ratios[.breakfast], to: Tenths(raw: 45))
        try store.set(\.[reduction: .run], to: 10)
        #expect(InsulinSettingsStore(defaults: defaults).read() == store.read())
        #expect(store.read().ratios == [.breakfast: Ratio(Tenths(raw: 45))])
    }

    @Test func storedSettingsThatCannotBeReadAreTheStartingOnesAndAMissingKeyIsItsStartingValue() {
        defaults.set(#"{"lookback":24}"#, forKey: "dosing.settings")
        var expected = InsulinSettings()
        expected.lookback = Lookback(raw: 24)
        #expect(store.read() == expected)

        defaults.set(#"{"lookback":500}"#, forKey: "dosing.settings")
        #expect(store.read() == InsulinSettings())
        defaults.set("{", forKey: "dosing.settings")
        #expect(store.read() == InsulinSettings())
    }

    @Test func theSettingsAreSuppliedToTheExportAsOneRow() throws {
        #expect(store.exportSettings().map(\.key) == ["dosing.settings"])
        try store.set(\.target, to: Tenths(raw: 60))
        let row = try #require(store.exportSettings().first)
        #expect(row.owner == "dosing")
        #expect(row.value == defaults.string(forKey: "dosing.settings"))
        #expect(try JSONDecoder().decode(InsulinSettings.self, from: Data(row.value.utf8)) == store.read())
    }

    // MARK: Changes

    @Test func changesYieldsOncePerSuccessfulSetAndNotForARejectedOne() async throws {
        // A store of its own: when it goes, its streams end, so every element sent can be counted.
        var store: InsulinSettingsStore? = InsulinSettingsStore(defaults: defaults)
        let changes = try #require(store?.changes())

        try store?.set(\.lookback, to: 24)
        #expect(throws: InsulinSettingsError.outOfRange) { try store?.set(\.lookback, to: 0) }
        try store?.set(\.target, to: Tenths(raw: 60))
        #expect(throws: InsulinSettingsError.outOfRange) { try store?.set(\.target, to: Tenths(raw: 5)) }
        try store?.set(\.target, to: nil)
        store = nil

        var count = 0
        for await _ in changes {
            count += 1
        }
        #expect(count == 3)
    }

    // MARK: Helpers

    /// A value inside the range is stored; one outside throws and `read()` gives the value held before.
    private func expect<T: Equatable>(
        _ held: Bool, was before: T, now value: T, read: (InsulinSettings) -> T, _ set: () throws -> Void
    ) throws {
        if held {
            try set()
            #expect(read(store.read()) == value)
        } else {
            #expect(throws: InsulinSettingsError.outOfRange) { try set() }
            #expect(read(store.read()) == before)
        }
    }
}
