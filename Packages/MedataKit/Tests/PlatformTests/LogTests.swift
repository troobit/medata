import Foundation
import Synchronization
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

    @Test func theObserverIsHandedEachLineAtItsLevel() {
        let lines = Lines()
        let log = Log(category: "glucose") { level, line in
            lines.add("\(level) \(line)")
        }

        log.info("ingest", .code("sensor"))
        log.debug("tick")
        log.error("failed", .count(1))

        #expect(lines.all == ["info event=ingest code=sensor", "debug event=tick", "error event=failed count=1"])
    }

    @Test func anEventWithNoFieldsIsTheEventAlone() {
        #expect(Log.line("dose_read_failed", []) == "event=dose_read_failed")
    }

    @Test func theLaunchLineCarriesTheStampConfigurationModelSourceAndDeveloperMode() {
        let line = Log.launchLine(stamp: "1237df8-dirty-20261217-093000", configuration: "Debug", stubModels: true, developerMode: false)
        #expect(line == "event=launch stamp=1237df8-dirty-20261217-093000 configuration=Debug model_source=stub developer_mode=false")
    }

    @Test func theLaunchLineNamesBundledModelsModel() {
        let line = Log.launchLine(stamp: "1237df8-20261217-093000", configuration: "Release", stubModels: false, developerMode: true)
        #expect(line == "event=launch stamp=1237df8-20261217-093000 configuration=Release model_source=model developer_mode=true")
    }
}

private final class Lines: Sendable {
    private let lines = Mutex<[String]>([])

    var all: [String] { lines.withLock { $0 } }

    func add(_ line: String) {
        lines.withLock { $0.append(line) }
    }
}
