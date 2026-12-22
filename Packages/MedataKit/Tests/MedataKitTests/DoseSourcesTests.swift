import Dosing
import Foundation
import Glucose
import Platform
import Records
import Testing
import WidgetShared
@testable import MedataKit

/// What dosing takes from glucose: the current reading (dosing 4.1, 7.3) and the target range's lower
/// bound (dosing section 15).
@MainActor
struct DoseSourcesTests {
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aStoredReadingKeepsItsIdentityValueTimeAndProvenance() {
        let cgm = GlucoseReading(GlucosePoint(time: time, mmol: 9.5, provenance: .cgm, seq: 7))
        let bgl = GlucoseReading(GlucosePoint(time: time, mmol: 4.1, provenance: .bgl, seq: 8))

        #expect(cgm == GlucoseReading(seq: 7, value: Tenths(raw: 95), time: time, provenance: .cgm))
        #expect(bgl == GlucoseReading(seq: 8, value: Tenths(raw: 41), time: time, provenance: .bgl))
    }

    /// A snapshot names the reading it used, so one that is not stored is not used.
    @Test func aPointThatIsNotStoredIsNoReading() {
        #expect(GlucoseReading(GlucosePoint(time: time, mmol: 9.5, provenance: .cgm, seq: nil)) == nil)
    }

    @Test func theReadingIsTheOneGlucoseGivesForTheInstantAskedFor() throws {
        let app = try TestApp()
        let (storage, log, glucose) = (app.storage, app.log, app.glucose)
        try storage.database.write { db in
            _ = try log.insert([
                ReadingDraft(time: time - 7200, value: 12, kind: "cgm", mark: "sensor"), ReadingDraft(time: time - 60, value: 6.2, kind: "cgm", mark: "sensor"),
            ], in: db)
        }
        let sources = DoseSources(glucose: glucose)

        let (now, earlier, none) = try storage.database.read { db in
            (try sources.currentGlucose(db, time), try sources.currentGlucose(db, time - 3600), try sources.currentGlucose(db, time - 9000))
        }

        #expect(now?.value == Tenths(raw: 62))
        #expect(earlier?.value == Tenths(raw: 120), "of any age: dosing applies its own limit")
        #expect(none == nil)
    }

    @Test func homesLowerBoundIsTheTargetRangesAndFollowsIt() async throws {
        let app = try TestApp()
        app.glucose.settings.target = TargetRange(lower: 4.4, upper: 10)

        let home = HomeDosing(schedules: ScheduledDoseStore(storage: app.storage, log: app.log), glucose: app.glucose)
        #expect(home.lowerBound == 4.4)

        app.glucose.settings.target = TargetRange(lower: 5, upper: 10)
        for _ in 0..<500 where home.lowerBound != 5 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(home.lowerBound == 5)
    }

    /// A database and the glucose service over it, removed when the test ends.
    private final class TestApp {
        let storage: Storage
        let log: EventLog
        let glucose: GlucoseService
        private let directory = FileManager.default.temporaryDirectory.appending(path: "DoseSourcesTests-\(UUID())")

        @MainActor
        init() throws {
            storage = try Storage(directory: directory, schema: Schema.all)
            log = EventLog(storage: storage)
            glucose = GlucoseService(
                storage: storage, eventLog: log, defaults: try #require(UserDefaults(suiteName: directory.lastPathComponent)),
                container: directory.appending(path: "glucose"), reloadWidgets: {}
            )
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.removePersistentDomain(forName: directory.lastPathComponent)
        }
    }
}
