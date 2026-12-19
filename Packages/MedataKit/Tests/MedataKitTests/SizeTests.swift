import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import MedataKit

/// The size bounds on the Mac, against one database `EventSeeder` builds for the suite (records 9.8,
/// 10.12, 11.14; records design, Testing Strategy). Each operation is timed once, as the app runs it,
/// with the tests one at a time so that none slows another.
@MainActor @Suite(.serialized)
final class SizeTests {
    private nonisolated static let calendar = Calendar.medata(zone: .current)
    private nonisolated static let seeded = Result { try EventSeeder.seed(calendar: calendar) }

    private let seeded: EventSeeder.Seeded
    private var directories: [URL] = []

    init() throws {
        seeded = try Self.seeded.get()
    }

    deinit {
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: Helpers

    /// The seeded database, opened as the app opens it.
    private func open() throws -> (Storage, EventLog) {
        let storage = try Storage(directory: seeded.directory, schema: Schema.all)
        return (storage, EventLog(storage: storage))
    }

    /// A copy of the seeded database of this test's own, for a test that changes it. APFS clones
    /// the file, so the copy takes no time.
    private func openCopy() throws -> (Storage, EventLog, URL) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SizeTests-\(UUID())", directoryHint: .isDirectory)
        directories.append(directory)
        try FileManager.default.copyItem(at: seeded.directory, to: directory)
        let storage = try Storage(directory: directory, schema: Schema.all)
        return (storage, EventLog(storage: storage), directory)
    }

    /// How long `operation` took, in milliseconds.
    private func timed<T>(_ operation: () throws -> T) rethrows -> (T, Int) {
        let start = ContinuousClock.now
        let result = try operation()
        return (result, Int((ContinuousClock.now - start) / .milliseconds(1)))
    }

    private nonisolated static let everything: Set<RecordStream> = [.meal, .intake, .insulin, .bgl, .cgm, .activity]

    /// GRDB's synchronous `write` and `read`, which an `async` test would otherwise not reach.
    @discardableResult
    private func write<T>(_ storage: Storage, _ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    private func read<T>(_ storage: Storage, _ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    // MARK: Records (9.8)

    /// The first page the Records page loads: day pages from the newest until they hold 50 rows.
    @Test(arguments: [everything, [.meal]])
    func theFirst50TimelineRowsAreBuiltWithin500ms(streams: Set<RecordStream>) throws {
        let (storage, log) = try open()
        let (rows, ms) = try timed {
            let read = try storage.database.read { db in
                try log.timelineDays(
                    before: .distantFuture, stop: nil, rows: 50, streams: streams, calendar: Self.calendar, opened: [], in: db
                )
            }
            return read.days.flatMap { Timeline.rows($0, opened: []) }
        }
        #expect(rows.count >= 50)
        #expect(ms <= 500, "\(ms) ms")
    }

    // MARK: Deletion (10.12)

    /// `Delete by Date…` over the whole span: every record, counted from the indices.
    @Test func theWholeSpanIsCountedWithin150ms() throws {
        let (storage, log) = try open()
        let (count, ms) = try timed {
            try storage.database.read { db in
                let scope = DeletionScope.days(from: seeded.start, through: seeded.now, calendar: Self.calendar, upTo: try log.highWater(in: db))
                return try log.count(scope, in: db)
            }
        }
        #expect(count >= EventSeeder.readings + EventSeeder.events)
        #expect(ms <= 150, "\(ms) ms")
    }

    /// `Delete All Records…` with three records written after the count: the deletion commits within
    /// 2 s and the three remain with their `seq` and what belongs to them, and are what the first
    /// timeline load builds afterwards.
    @Test func deletingEverythingCommitsWithin2sAndKeepsWhatArrivedAfterTheCount() async throws {
        let (storage, log, directory) = try openCopy()
        // What a module's own table holds for a record, removed with it by its cascade.
        try write(storage) { db in
            try db.execute(sql: """
                CREATE TABLE dependent (event TEXT NOT NULL REFERENCES event(id) ON DELETE CASCADE);
                CREATE INDEX dependent_event ON dependent (event);
                INSERT INTO dependent (event) SELECT id FROM event;
                """)
        }
        let upTo = try read(storage) { try log.highWater(in: $0) }
        let arrived = try write(storage) { db in
            let events = try [EventType.intake, .insulin].map { type in
                try log.insert(EventDraft(type: type, time: seeded.now, value: 5, mark: "manual"), in: db)
            }
            for event in events {
                try db.execute(sql: "INSERT INTO dependent (event) VALUES (?)", arguments: [event.id.uuidString])
            }
            let reading = try log.insert([ReadingDraft(time: seeded.now, value: 6.2, kind: "bgl", mark: "manual")], in: db)
            return (events: events, reading: reading[0])
        }
        let deletion = RecordDeletion(
            log: log, artefacts: ArtefactStore(directory: directory),
            developerMode: DeveloperMode(defaults: try #require(UserDefaults(suiteName: "SizeTests-\(UUID())"))),
            exportDirectory: directory.appending(path: "export", directoryHint: .isDirectory)
        )

        let start = ContinuousClock.now
        let (count, cleanUp) = try await deletion.commit(.all(upTo: upTo))
        let ms = Int((ContinuousClock.now - start) / .milliseconds(1))
        await cleanUp.value

        #expect(ms <= 2000, "\(ms) ms")
        #expect(count >= EventSeeder.readings + EventSeeder.events)
        let events = try read(storage) { try Int64.fetchAll($0, sql: "SELECT seq FROM event ORDER BY seq") }
        let readings = try read(storage) { try Int64.fetchAll($0, sql: "SELECT seq FROM reading") }
        let dependents = try read(storage) { try String.fetchAll($0, sql: "SELECT event FROM dependent") }
        #expect(events == arrived.events.map(\.seq))
        #expect(readings == [arrived.reading.seq])
        #expect(Set(dependents) == Set(arrived.events.map(\.id.uuidString)))
        let rows = try read(storage) { db in
            try log.timelineDays(
                before: .distantFuture, stop: nil, rows: 50, streams: Self.everything, calendar: Self.calendar, opened: [], in: db
            )
        }.days.flatMap { Timeline.rows($0, opened: []) }
        #expect(Set(rows.map(\.id)) == Set(arrived.events.map { .event($0.seq) } + [.reading(arrived.reading.seq)]))
    }

    // MARK: Graph (11.14)

    /// The padded month's records read and its series built, as the Graph does on every change.
    @Test func thePaddedMonthIsReadAndBuiltWithin150ms() throws {
        let (storage, log) = try open()
        let month = seeded.month
        let (output, ms) = try timed {
            let data = try storage.database.read { try log.graphData(for: month, withDayList: false, in: $0) }
            return (data.cgm.count, GraphSeries.build(data, period: month, axis: .automatic, target: 3.9 ... 10.0))
        }
        #expect(output.0 == EventSeeder.monthReadings)
        #expect(output.1.cgm.reduce(0) { $0 + $1.count } == EventSeeder.monthReadings)
        #expect(ms <= 150, "\(ms) ms")
    }
}
