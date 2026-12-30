import Foundation
import Platform
import Testing
import Voice

struct VoiceSettingsTests {
    private let suite = DefaultsSuite()

    @Test func theSwitchIsOffUntilTurnedOn() throws {
        let store = VoiceSettings.Store(defaults: suite.defaults)
        #expect(store.read().bolusWhenNoKind == false)
        store.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(store.read().bolusWhenNoKind == true)
        store.write(VoiceSettings(bolusWhenNoKind: false))
        #expect(store.read().bolusWhenNoKind == false)
    }

    @Test func aValueThatCannotBeReadIsTheStartingOne() {
        suite.defaults.set(Data("x".utf8), forKey: "voice.settings")
        #expect(VoiceSettings.Store(defaults: suite.defaults).read() == VoiceSettings())
    }

    @Test func theExportHasOneRow() {
        let store = VoiceSettings.Store(defaults: suite.defaults)
        #expect(store.exportSettings() == [ExportSetting(owner: "voice", key: "voice.settings", value: #"{"bolusWhenNoKind":false}"#)])
        store.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(store.exportSettings().map(\.value) == [#"{"bolusWhenNoKind":true}"#])
    }
}

/// A `UserDefaults` suite of a test's own, emptied when the test ends.
final class DefaultsSuite {
    private let name = "VoiceTests-\(UUID())"
    let defaults: UserDefaults

    init() { defaults = UserDefaults(suiteName: name)! }
    deinit { defaults.removePersistentDomain(forName: name) }
}
