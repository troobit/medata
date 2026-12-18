import Foundation
import Records
import Testing
@testable import MedataKit

/// The rows each module hands the export archive for settings it keeps in `UserDefaults` (records 12.1).
struct ExportSettingTests {
    @Test func thePresetsAreOneRowHoldingTheirJSONArray() throws {
        let suite = "ExportSettingTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let presets = Presets(defaults: defaults)
        try presets.save(Preset(name: "Toast", carbs: 30, protein: 6, fat: 0))

        let rows = presets.exportSettings
        #expect(rows.map(\.owner) == ["records"] && rows.map(\.key) == ["records.presets"])
        let value = try #require(rows.first?.value)
        let stored = try JSONDecoder().decode([Preset].self, from: Data(value.utf8))
        #expect(stored == presets.all())
        #expect(value.contains(#""name":"Toast""#) && value.contains(#""carbs_g":30"#) && value.contains(#""fat_g":0"#))
        #expect(value.contains(#""alcohol_std":2.2"#))
    }
}
