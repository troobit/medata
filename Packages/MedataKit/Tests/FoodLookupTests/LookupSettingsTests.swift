import Foundation
import Platform
import Testing
@testable import FoodLookup

/// The lookup's switches (lookup 4.1, 4.2).
struct LookupSettingsTests {
    private let store = TestDefaults()

    @Test func bothAreOffUntilSet() {
        #expect(store.settings.read() == LookupSettings(online: false, useLocation: false))
        store.defaults.set("not a value", forKey: LookupSettings.Store.key)
        #expect(store.settings.read() == LookupSettings())
    }

    @Test func aWriteIsReadBackAndChangesNothingElse() {
        let before = store.defaults.dictionaryRepresentation().keys
        store.settings.write(LookupSettings(online: true, useLocation: false))
        #expect(store.settings.read() == LookupSettings(online: true, useLocation: false))
        #expect(Set(store.defaults.dictionaryRepresentation().keys).subtracting(before) == ["lookup.settings"])
    }

    @Test func theExportHasBothInOneRow() {
        store.settings.write(LookupSettings(online: true, useLocation: true))
        #expect(store.settings.exportSettings()
            == [ExportSetting(owner: "lookup", key: "lookup.settings", value: #"{"online":true,"useLocation":true}"#)])
    }
}
