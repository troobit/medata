import Foundation
import Platform
import Testing
@testable import Glucose
import WidgetShared

/// `GlucoseSettings`: the hold window and the target range (glucose 8.2, 9.1, 9.2).
struct GlucoseSettingsTests {
    @Test func theDefaultsAreFifteenMinutesAndThreePointNineToTen() {
        let settings = GlucoseSettings()
        #expect(settings.holdWindowMinutes == 15)
        #expect(settings.target == TargetRange(lower: 3.9, upper: 10.0))
        #expect(settings.holdWindow == 15 * 60)
    }

    @Test(arguments: [(5, 5), (30, 30), (15, 15), (0, 5), (-10, 5), (35, 30), (17, 15), (18, 20), (22, 20), (100, 30)])
    func theHoldWindowKeepsToFiveToThirtyInStepsOfFive(set: Int, kept: Int) {
        var settings = GlucoseSettings()
        settings.holdWindowMinutes = set
        #expect(settings.holdWindowMinutes == kept)
        #expect(GlucoseSettings(holdWindowMinutes: set).holdWindowMinutes == kept)
    }

    @Test(arguments: [
        (3.0, 6.1, 3.0, 6.1), (6.0, 15.0, 6.0, 15.0), (2.9, 15.1, 3.0, 15.0), (6.1, 6.0, 6.0, 6.1),
        (4.44, 9.96, 4.4, 10.0), (4.45, 12.349, 4.5, 12.3), (0, 100, 3.0, 15.0),
    ])
    func eachBoundKeepsToItsRangeToOneDecimalPlace(lower: Double, upper: Double, keptLower: Double, keptUpper: Double) {
        var settings = GlucoseSettings()
        settings.target = TargetRange(lower: lower, upper: upper)
        #expect(settings.target == TargetRange(lower: keptLower, upper: keptUpper))
        #expect(GlucoseSettings(target: TargetRange(lower: lower, upper: upper)).target == TargetRange(lower: keptLower, upper: keptUpper))
    }

    @Test func theSettingsSurviveANewInstanceOverTheSameDefaults() throws {
        let suite = "GlucoseSettingsTests-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        #expect(GlucoseSettings.load(from: defaults) == GlucoseSettings())

        let changed = GlucoseSettings(holdWindowMinutes: 25, target: TargetRange(lower: 4.2, upper: 8.5), cgmConnection: .sensor)
        changed.save(to: defaults)

        let again = try #require(UserDefaults(suiteName: suite))
        #expect(GlucoseSettings.load(from: again) == changed)
        #expect(again.data(forKey: "glucose.settings") != nil)
    }

    @Test func theExportCarriesTheHoldWindowAndTheTargetRange() {
        let settings = GlucoseSettings(holdWindowMinutes: 20, target: TargetRange(lower: 4.0, upper: 9.5))
        #expect(settings.exportSettings() == [
            ExportSetting(owner: "glucose", key: "glucose.holdWindowMinutes", value: "20"),
            ExportSetting(owner: "glucose", key: "glucose.targetLower", value: "4.0"),
            ExportSetting(owner: "glucose", key: "glucose.targetUpper", value: "9.5"),
        ])
    }
}
