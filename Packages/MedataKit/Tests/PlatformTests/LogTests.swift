import Foundation
import Testing
@testable import Platform

/// The lines `Log` writes to the system log (platform 2.5, 5.2). The rendered line is tested, not
/// the system log.
struct LogTests {
    private static let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!

    @Test(arguments: [
        (LogField.id(id), "id=6F9619FF-8B86-D011-B42D-00C04FC964FF"),
        (.count(3), "count=3"),
        (.ms(1250), "ms=1250"),
        (.flag(true), "flag=true"),
        (.flag(false), "flag=false"),
        (.code("healthKit"), "code=healthKit"),
        (.named("pending", .count(14)), "pending=14"),
        (.named("schedule", .id(id)), "schedule=6F9619FF-8B86-D011-B42D-00C04FC964FF"),
    ])
    func eachFieldRendersAsKeyEqualsValue(field: LogField, rendered: String) {
        #expect(Log.line("ingest", [field]) == "event=ingest \(rendered)")
    }

    @Test func fieldsFollowTheEventInOrder() {
        #expect(Log.line("ingest", [.code("sensor"), .count(2), .ms(40)]) == "event=ingest code=sensor count=2 ms=40")
    }

    @Test func theTimeSinceAStartIsWholeMilliseconds() throws {
        let field = LogField.ms(since: ContinuousClock.now - .milliseconds(1250))
        let ms = try #require(Int(field.rendered.dropFirst("ms=".count)))
        #expect(field.rendered.hasPrefix("ms="))
        #expect(1250...1350 ~= ms)
    }

    @Test func anEventWithNoFieldsIsTheEventAlone() {
        #expect(Log.line("dose_read_failed", []) == "event=dose_read_failed")
    }

    @Test func aLineAsAValueRendersAsTheSameLine() {
        #expect(LogLine("ingest", .code("sensor"), .count(2), .ms(40)).rendered == "event=ingest code=sensor count=2 ms=40")
        #expect(LogLine("sensor_connected").rendered == "event=sensor_connected")
    }

    @Test func theLaunchLineCarriesTheStampConfigurationModelSourceAndDeveloperMode() {
        let line = Log.launchLine(
            stamp: "1237df8-dirty-20261217-093000", configuration: "Debug", stubModels: true, developerMode: false, models: []
        )
        #expect(line == "event=launch stamp=1237df8-dirty-20261217-093000 configuration=Debug model_source=stub developer_mode=false")
    }

    @Test func theLaunchLineNamesBundledModelsModelAndHoldsTheVersionOfEach() {
        let line = Log.launchLine(
            stamp: "1237df8-20261217-093000", configuration: "Release", stubModels: false, developerMode: true,
            models: [("segmenter", "a1b2c3d4e5f6"), ("depth_completion", "0f9e8d7c6b5a")]
        )
        #expect(line == "event=launch stamp=1237df8-20261217-093000 configuration=Release model_source=model developer_mode=true "
            + "segmenter=a1b2c3d4e5f6 depth_completion=0f9e8d7c6b5a")
    }
}
