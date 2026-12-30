import FoodLookup
import Foundation
import Platform
import Testing

/// The two switches (lookup 4.1, 4.2).
final class LookupSettingsTests {
    private let suite = "LookupSettingsTests-\(UUID())"
    private let defaults: UserDefaults
    private var store: LookupSettings.Store { LookupSettings.Store(defaults: defaults) }

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func bothAreOffOnAFreshStore() {
        #expect(store.read() == LookupSettings())
        #expect(!store.read().online)
        #expect(!store.read().useLocation)
    }

    @Test func aWriteIsReadBackAndChangesOnlyItsKey() {
        defaults.set("kept", forKey: "records.presets")
        let before = Set(defaults.persistentDomain(forName: suite)?.keys.map { $0 } ?? [])

        store.write(LookupSettings(online: true, useLocation: false))

        #expect(store.read() == LookupSettings(online: true, useLocation: false))
        #expect(Set(defaults.persistentDomain(forName: suite)?.keys.map { $0 } ?? []) == before.union(["lookup.settings"]))
        #expect(defaults.string(forKey: "records.presets") == "kept")
    }

    @Test func theExportIsOneRowHoldingTheTwoValues() {
        store.write(LookupSettings(online: true, useLocation: true))

        #expect(store.exportSettings() == [
            ExportSetting(owner: "lookup", key: "lookup.settings", value: #"{"online":true,"useLocation":true}"#),
        ])
    }
}
