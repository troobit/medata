import Foundation
import Platform
import Testing
import WidgetShared
@testable import Glucose

/// The hold window, target range and `cgm` connection (glucose 8.2, 9.1, 9.2).
struct GlucoseSettingsTests {
    private let suite = "GlucoseSettingsTests-\(UUID())"
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    @Test func theStartingSettingsAreFifteenMinutesAnd3Point9To10() {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = GlucoseSettings(defaults: defaults)
        #expect(settings.holdWindowMinutes == 15)
        #expect(settings.target == TargetRange(lower: 3.9, upper: 10.0))
        #expect(settings == GlucoseSettings())
    }

    @Test(arguments: [(5, 5), (30, 30), (20, 20), (0, 5), (-10, 5), (4, 5), (31, 30), (90, 30), (12, 10), (13, 15), (27, 25), (28, 30)])
    func theHoldWindowIsFiveToThirtyInStepsOfFive(set: Int, held: Int) {
        var settings = GlucoseSettings()
        settings.holdWindowMinutes = set
        #expect(settings.holdWindowMinutes == held)
        #expect(GlucoseSettings(holdWindowMinutes: set).holdWindowMinutes == held)
    }

    @Test(arguments: [(3.0, 3.0), (6.0, 6.0), (2.9, 3.0), (6.1, 6.0), (4.44, 4.4), (4.45, 4.5), (-1.0, 3.0), (Double.nan, 3.0)])
    func theLowerBoundIs3To6ToOneDecimalPlace(set: Double, held: Double) {
        var settings = GlucoseSettings()
        settings.target = TargetRange(lower: set, upper: settings.target.upper)
        #expect(settings.target == TargetRange(lower: held, upper: 10.0))
    }

    @Test(arguments: [(6.1, 6.1), (15.0, 15.0), (6.0, 6.1), (15.1, 15.0), (8.26, 8.3), (100.0, 15.0), (Double.infinity, 6.1)])
    func theUpperBoundIs6Point1To15ToOneDecimalPlace(set: Double, held: Double) {
        var settings = GlucoseSettings()
        settings.target = TargetRange(lower: settings.target.lower, upper: set)
        #expect(settings.target == TargetRange(lower: 3.9, upper: held))
    }

    @Test func theSettingsSurviveANewInstanceOverTheSameDefaults() {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        var settings = GlucoseSettings(defaults: defaults)
        settings.holdWindowMinutes = 25
        settings.target = TargetRange(lower: 4.2, upper: 8.5)
        settings.cgmConnection = .sensor
        settings.save(to: defaults)
        #expect(GlucoseSettings(defaults: defaults) == settings)
        #expect(GlucoseSettings(defaults: defaults).holdWindowMinutes == 25)
    }

    @Test func storedSettingsOutsideTheRangesAreBroughtIntoThem() throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let stored = #"{"holdWindowMinutes":45,"target":{"lower":1,"upper":20},"cgmConnection":"sensor"}"#
        defaults.set(Data(stored.utf8), forKey: "glucose.settings")
        #expect(GlucoseSettings(defaults: defaults) == GlucoseSettings(holdWindowMinutes: 30, target: TargetRange(lower: 3.0, upper: 15.0), cgmConnection: .sensor))
        // Something that is not settings reads as the starting ones.
        defaults.set(Data("{".utf8), forKey: "glucose.settings")
        #expect(GlucoseSettings(defaults: defaults) == GlucoseSettings())
    }

    @Test func theHoldWindowAndTargetRangeAreSuppliedToTheExport() {
        let settings = GlucoseSettings(holdWindowMinutes: 20, target: TargetRange(lower: 4.0, upper: 8.0))
        #expect(settings.exportSettings() == [
            ExportSetting(owner: "glucose", key: "glucose.hold", value: "20"),
            ExportSetting(owner: "glucose", key: "glucose.target", value: "4.0-8.0"),
        ])
    }
}
