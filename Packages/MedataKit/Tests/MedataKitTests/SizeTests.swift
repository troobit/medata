import Dosing
import Foundation
import Glucose
import GRDB
import Platform
import Records
import Testing
@testable import MedataKit

/// The bounded operations at the sizes the requirements name (records 9.8, 10.12, 11.14; dosing 6.6),
/// each on its own copy of `EventSeeder`'s database. One at a time, so no test's time is another's work.
@MainActor
@Suite(.serialized)
final class SizeTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "SizeTests-\(UUID())")
    private let suite = "SizeTests-\(UUID())"
    private let seeded: EventSeeder.Seeded
    private let storage: Storage
    private let log: EventLog
    private let clock = ContinuousClock()

    init() throws {
        seeded = try EventSeeder.seeded.get()
        try FileManager.default.copyItem(at: seeded.directory, to: directory)
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
    }

    deinit {
        try? storage.database.close()
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @Test func theSeededDatabaseHoldsWhatTheBoundsAreStatedFor() throws {
        let month = seeded.month.interval
        let counts = try read { db in
            try Row.fetchOne(db, sql: """
                SELECT (SELECT count(*) FROM reading WHERE kind = 'cgm') AS readings, (SELECT count(*) FROM event) AS events,
                    (SELECT count(*) FROM reading WHERE time >= ? AND time < ?) AS month
                """, arguments: [Int64(month.start.timeIntervalSince1970 * 1000), Int64(month.end.timeIntervalSince1970 * 1000)])
        }
        let row = try #require(counts)
        #expect(row["readings"] as Int >= EventSeeder.readings)
        #expect(row["events"] as Int == EventSeeder.events)
        #expect(row["month"] as Int == EventSeeder.monthReadings)
        #expect(try rows("dose_snapshot") == EventSeeder.snapshots)
        #expect(try rows("dose_snapshot_name") >= 4 * (EventSeeder.snapshots - 1))
        #expect(try rows("insulin_schedule_link") == EventSeeder.snapshots)
        #expect(try rows("low_dismissal") == EventSeeder.dismissals)
        #expect(try read { try self.log.latestReading(kind: "cgm", before: .distantFuture, in: $0) }?.time == seeded.now)
    }

    // MARK: 9.8

    @Test(arguments: [Set<RecordStream>([.meal, .intake, .insulin, .bgl, .cgm, .activity]), [.meal]])
    func theFirstFiftyTimelineRowsAreBuiltWithin500Milliseconds(streams: Set<RecordStream>) throws {
        var rows: [TimelineRow] = []
        let time = try clock.measure { rows = try firstRows(streams) }

        #expect(rows.count >= 50)
        #expect(time < .milliseconds(500), "\(time)")
    }

    // MARK: 10.12

    @Test func theCountOfTheWholeSpanReturnsWithin150Milliseconds() throws {
        let from = seeded.now - Double(EventSeeder.readings) * 60
        var count = 0
        let time = try clock.measure {
            count = try read { db in
                try self.log.count(.dates(from: from, to: seeded.now + 60, upTo: try self.log.highWater(in: db)), in: db)
            }
        }

        #expect(count == EventSeeder.monthReadings + EventSeeder.readings + EventSeeder.events - monthMinutes)
        #expect(time < .milliseconds(150), "\(time)")
    }

    @Test func deletingAllReturnsWithin2SecondsAndLeavesTheRowsAboveTheHighWaterMark() async throws {
        let developerMode = DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite)))
        let deletion = RecordDeletion(
            storage: storage, log: log, artefacts: ArtefactStore(directory: directory), developerMode: developerMode,
            exportDirectory: directory.appending(path: "export", directoryHint: .isDirectory)
        )
        try write { try EventSeeder.addDependents($0) }
        #expect(try rows("note") == EventSeeder.events)
        #expect(try rows("reading_note") >= EventSeeder.readings / 100)
        let upTo = try read { try self.log.highWater(in: $0) }
        // Three records that arrive after the count, each with what another module keeps about it.
        let (meal, dose, reading) = try write { db in
            let meal = try self.log.insert(EventDraft(type: .meal, time: seeded.now + 60, value: 47), in: db)
            let dose = try self.log.insert(EventDraft(type: .insulin, time: seeded.now + 120, value: 5, kind: "bolus", mark: "manual"), in: db)
            let reading = try self.log.insert([ReadingDraft(time: seeded.now + 180, value: 6.2, kind: "cgm", mark: "sensor")], in: db)[0]
            try db.execute(sql: "INSERT INTO note (event, text) VALUES (?, 'late'), (?, 'late')", arguments: [meal.id.uuidString, dose.id.uuidString])
            try db.execute(sql: "INSERT INTO reading_note (reading_seq, text) VALUES (?, 'late')", arguments: [reading.seq])
            return (meal, dose, reading)
        }

        var count = 0
        let time = try await clock.measure { count = try await deletion.delete(.all(upTo: upTo)) }
        await deletion.settled()

        #expect(count >= EventSeeder.readings + EventSeeder.events)
        #expect(time < .seconds(2), "\(time)")
        #expect(try read { try Int64.fetchAll($0, sql: "SELECT seq FROM event ORDER BY seq") } == [meal.seq, dose.seq])
        #expect(try read { try Int64.fetchAll($0, sql: "SELECT seq FROM reading") } == [reading.seq])
        #expect(try read { try String.fetchAll($0, sql: "SELECT event FROM note ORDER BY rowid") } == [meal.id.uuidString, dose.id.uuidString])
        #expect(try read { try Int64.fetchAll($0, sql: "SELECT reading_seq FROM reading_note") } == [reading.seq])
        for table in ["dose_snapshot", "dose_snapshot_name", "insulin_schedule_link", "low_dismissal"] {
            #expect(try rows(table) == 0, "\(table)")
        }
        #expect(try firstRows([.meal, .intake, .insulin, .bgl, .cgm, .activity]).map(\.id) == [
            .reading(reading.seq), .event(dose.seq), .event(meal.seq),
        ])
    }

    // MARK: 11.14

    @Test func theSeriesOfThePaddedMonthAreReadAndBuiltWithin150Milliseconds() throws {
        var series = GraphSeries.Output()
        let time = try clock.measure {
            series = try read { db in
                let data = try self.log.graphData(for: seeded.month, withDayList: false, in: db)
                return GraphSeries.build(data, period: seeded.month, axis: .automatic, target: 4.0...8.0) { kind in
                    switch kind {
                    case .bolus: InsulinFall(minutes: InsulinCurve.duration, step: 60, remaining: InsulinCurve.fractionRemaining)
                    case .basal: InsulinFall(minutes: BasalFall.duration, step: BasalFall.duration, remaining: BasalFall.fractionRemaining)
                    }
                }
            }
        }

        #expect(series.cgm.reduce(0) { $0 + $1.count } == EventSeeder.monthReadings)
        #expect(!series.bars.isEmpty)
        #expect(!series.insulinAreas.isEmpty)
        #expect(time < .milliseconds(150), "\(time)")
    }

    // MARK: Dosing 6.6

    /// The read behind a suggested dose with glucose's own rule for the current reading, and the
    /// calculation. The requirement's limit is for the phone; here it is a guard.
    @Test func aDoseIsReadAndWorkedOutWithin300Milliseconds() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        let glucose = GlucoseService(
            storage: storage, eventLog: log, defaults: defaults, container: directory.appending(path: "glucose"), reloadWidgets: {}
        )
        let settings = InsulinSettingsStore(defaults: defaults)
        try settings.set(\.lookback, to: 72)
        let loader = DoseContextLoader(log: log, sources: DoseSources(glucose: glucose), settings: settings)
        let now = LocalInstant(seeded.now, in: .gmt)

        var working: DoseWorking?
        let time = try clock.measure {
            var inputs = try read { try loader.load($0, reference: now) }
            inputs.subject = Subject(id: nil, time: now, grams: 60)
            working = DoseCalculator.calculate(inputs)
        }

        #expect(working?.correction.reading?.time == seeded.now)
        #expect(working?.remaining.items.isEmpty == false)
        #expect(working?.uncovered.items.isEmpty == false)
        #expect(time < .milliseconds(300), "\(time)")
    }

    // MARK: Helpers

    /// The minutes of the padded month, each of which holds one of the million readings.
    private var monthMinutes: Int {
        Int(seeded.month.interval.duration / 60)
    }

    /// What the Records page first loads, as `RecordsModel` reads it: day pages, newest first,
    /// until 50 rows are built or history ends, and their rows.
    private func firstRows(_ streams: Set<RecordStream>) throws -> [TimelineRow] {
        let read = try read { db in
            try self.log.timelineDays(
                before: .distantFuture, stop: nil, rows: 50, streams: streams, calendar: seeded.calendar, opened: [], in: db
            )
        }
        return read.days.flatMap { Timeline.rows($0, opened: []) }
    }

    /// How many rows a table holds.
    private func rows(_ table: String) throws -> Int {
        try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") } ?? 0
    }

    /// The synchronous read and write, which an asynchronous test would otherwise have to await.
    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }
}
