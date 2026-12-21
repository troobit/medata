import Foundation
import Platform
import Testing
@testable import LibreLinkUp

/// The lines logged under the category `glucose`, which the phone checks of the glucose design
/// read. The rendered line is tested, not the system log.
struct GlucoseLogTests {
    // MARK: Ingestion

    @Test func anIngestCarriesItsSourceItsThreeCountsAndItsDuration() {
        let line = GlucoseLog.ingest(source: "appleHealth", stored: 12, refused: 3, disputed: 1, duration: .milliseconds(48))
        #expect(line.rendered == "event=ingest code=appleHealth count=12 count=3 count=1 ms=48")
    }

    // MARK: Apple Health

    @Test(arguments: [
        (GlucoseLog.HealthTrigger.observer, "observer"),
        (.appOpen, "app_open"),
        (.protectedData, "protected_data"),
    ])
    func anAppleHealthReadCarriesItsTriggerAndItsSampleAndStoredCounts(trigger: GlucoseLog.HealthTrigger, code: String) {
        #expect(GlucoseLog.healthRead(trigger, samples: 288, stored: 280).rendered == "event=health_read code=\(code) count=288 count=280")
    }

    // MARK: LibreLinkUp

    @Test(arguments: [
        (GlucoseLog.FetchTrigger.foreground, "app"),
        (.appOpen, "app"),
        (.backgroundTask, "app"),
        (.widget, "widget"),
    ])
    func aGateClaimCarriesWhetherItWasGrantedAndTheCaller(trigger: GlucoseLog.FetchTrigger, caller: String) {
        #expect(GlucoseLog.gateClaim(granted: true, by: trigger).rendered == "event=gate_claim flag=true code=\(caller)")
        #expect(GlucoseLog.gateClaim(granted: false, by: trigger).rendered == "event=gate_claim flag=false code=\(caller)")
    }

    @Test(arguments: [
        (GlucoseLog.FetchTrigger.foreground, "code=app code=foreground"),
        (.appOpen, "code=app code=app_open"),
        (.backgroundTask, "code=app code=background_task"),
        (.widget, "code=widget code=widget"),
    ])
    func aFetchCarriesItsCallerItsTriggerAndItsResult(trigger: GlucoseLog.FetchTrigger, codes: String) {
        #expect(GlucoseLog.fetch(trigger, failure: nil).rendered == "event=libre_fetch \(codes) code=ok")
        #expect(GlucoseLog.fetch(trigger, failure: .tooFrequent).rendered == "event=libre_fetch \(codes) code=tooFrequent")
    }

    @Test func aDrainOfTheWidgetFetchedFileCarriesItsCount() {
        #expect(GlucoseLog.widgetDrain(points: 7).rendered == "event=widget_drain count=7")
    }

    // MARK: Sensor

    @Test func theSensorsConnectionEventsAreEachALine() {
        #expect(GlucoseLog.sensorConnected.rendered == "event=sensor_connected")
        #expect(GlucoseLog.sensorDisconnected.rendered == "event=sensor_disconnected")
        #expect(GlucoseLog.sensorRestored(peripherals: 1).rendered == "event=sensor_restored count=1")
    }

    @Test func aSensorDeliveryCarriesItsCountAndTheIntervalFromTheReadingsTimeToTheCommit() {
        #expect(GlucoseLog.sensorDelivery(points: 1, readingToCommit: 2.3456).rendered == "event=sensor_delivery count=1 ms=2346")
    }

    // MARK: Snapshot and widgets

    @Test func aSnapshotWriteCarriesItsPointCountAndTheDurationOfTheWriteAndTheReloadRequest() {
        #expect(GlucoseLog.snapshotWritten(points: 36, duration: .milliseconds(9)).rendered == "event=snapshot_written count=36 ms=9")
    }

    @Test func aWidgetTimelineBuildCarriesItsEntryCountAndWhetherItIsTheChart() {
        #expect(GlucoseLog.widgetTimeline(entries: 32, chart: false).rendered == "event=widget_timeline count=32 flag=false")
        #expect(GlucoseLog.widgetTimeline(entries: 68, chart: true).rendered == "event=widget_timeline count=68 flag=true")
    }

    // MARK: What a line may hold (platform 2.5)

    /// Every line, built from readings' worth of input: after the event, each part is a count, a
    /// duration, a flag or a short fixed code. No part is a glucose value, a time or an account detail.
    @Test func everyLineHoldsOnlyCountsDurationsFlagsAndFixedCodes() throws {
        let lines =
            [
                GlucoseLog.ingest(source: "sensor", stored: 1, refused: 0, disputed: 0, duration: .milliseconds(5)),
                GlucoseLog.widgetDrain(points: 3),
                GlucoseLog.sensorConnected, GlucoseLog.sensorDisconnected, GlucoseLog.sensorRestored(peripherals: 1),
                GlucoseLog.sensorDelivery(points: 1, readingToCommit: 4),
                GlucoseLog.snapshotWritten(points: 36, duration: .milliseconds(9)),
                GlucoseLog.widgetTimeline(entries: 32, chart: true),
            ]
            + [GlucoseLog.HealthTrigger.observer, .appOpen, .protectedData].map { GlucoseLog.healthRead($0, samples: 2, stored: 2) }
            + [GlucoseLog.FetchTrigger.foreground, .appOpen, .backgroundTask, .widget].flatMap { trigger in
                [GlucoseLog.gateClaim(granted: true, by: trigger), GlucoseLog.fetch(trigger, failure: nil)]
                    + LibreLinkUpError.allCases.map { GlucoseLog.fetch(trigger, failure: $0) }
            }
        let part = /(count|ms)=-?[0-9]+|flag=(true|false)|code=[A-Za-z_]+/
        for line in lines {
            let parts = line.rendered.split(separator: " ")
            #expect(parts[0].hasPrefix("event="))
            for field in parts.dropFirst() {
                #expect(try part.wholeMatch(in: field) != nil, "\(line.rendered)")
            }
        }
    }
}
