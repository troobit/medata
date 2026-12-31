import Foundation
import Platform
import Testing
@testable import FoodLookup

/// The lookup's switches and its wait (lookup 3.5, 4.1, 4.2).
struct LookupSettingsTests {
    private let store = TestDefaults()

    @Test func bothAreOffUntilSet() {
        #expect(store.settings.read() == LookupSettings(online: false, useLocation: false))
        store.defaults.set("not a value", forKey: LookupSettings.Store.key)
        #expect(store.settings.read() == LookupSettings())
    }

    /// `UserDefaults` can hold what the page does not offer.
    @Test func theWaitIsEightSecondsUntilOneOfThoseOfferedIsSet() {
        #expect(LookupSettings.waits == [5, 8, 15, 30, 60])
        #expect(store.settings.read().wait == 8)
        for wait in LookupSettings.waits + [0, -5, 9, 600] {
            store.settings.write(LookupSettings(online: true, wait: wait))
            #expect(store.settings.read() == LookupSettings(online: true, wait: LookupSettings.waits.contains(wait) ? wait : 8))
        }
    }

    @Test func aWriteIsReadBackAndChangesNothingElse() {
        let before = store.defaults.dictionaryRepresentation().keys
        store.settings.write(LookupSettings(online: true, useLocation: false))
        #expect(store.settings.read() == LookupSettings(online: true, useLocation: false))
        #expect(Set(store.defaults.dictionaryRepresentation().keys).subtracting(before) == ["lookup.settings"])
    }

    @Test func theExportHasAllInOneRow() {
        store.settings.write(LookupSettings(online: true, useLocation: true))
        #expect(store.settings.exportSettings()
            == [ExportSetting(owner: "lookup", key: "lookup.settings", value: #"{"online":true,"useLocation":true,"wait":8}"#)])
    }
}
