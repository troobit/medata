import Foundation
import GRDB
@testable import Medata
import MedataKit
import Platform
@testable import Records
import Testing

/// `RecordsModel` against a database in a temporary directory, in `Europe/Dublin`, with the filter
/// in a `UserDefaults` suite of its own (records 1.4, 9.1, 9.2, 9.4, 9.5).
@MainActor
final class RecordsModelTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "RecordsModelTests-\(UUID())")
    private let suite = "RecordsModelTests-\(UUID())"
    private let storage: Storage
    private let log: EventLog
    private let defaults: UserDefaults
    private let dublin: TimeZone
    private let calendar: Calendar

    init() throws {
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage, zone: { dublin })
        defaults = try #require(UserDefaults(suiteName: suite))
        calendar = .medata(zone: dublin)
        self.dublin = dublin
    }

    deinit {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    private func model() -> RecordsModel {
        let dublin = dublin
        return RecordsModel(log: log, defaults: defaults, zone: { dublin })
    }

    /// GRDB's synchronous `write`, which an `async` test would otherwise not reach.
    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    /// Noon in Dublin on 2026-01-`day`; a later day of the year where `day` passes 31.
    private func noon(_ day: Int) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: 12)))
    }

    private func intake(_ value: Double, at time: Date, in db: Database) throws -> Event {
        try log.insert(EventDraft(type: .intake, time: time, value: value, mark: "manual"), in: db)
    }

    @discardableResult
    private func intake(_ value: Double, on day: Int) throws -> Event {
        let time = try noon(day)
        return try write { try intake(value, at: time, in: $0) }
    }

    /// Three `cgm` readings a minute apart from 09:00 on 2026-01-`day`.
    private func cgmRun(on day: Int) throws {
        let start = try noon(day) - 3 * 3600
        try write { db in
            try log.insert((0 ..< 3).map { ReadingDraft(time: start + Double($0) * 60, value: 6.2, kind: "cgm", mark: "libre") }, in: db)
        }
    }

    /// The listed events' values, newest first.
    private func values(_ model: RecordsModel) -> [Double?] {
        model.rows.compactMap { row in
            if case .record(let event) = row { event.value } else { nil }
        }
    }

    private func runs(_ model: RecordsModel) -> [Run] {
        model.rows.compactMap { row in
            if case .run(let run) = row { run } else { nil }
        }
    }

    // MARK: Changes (1.4, 9.5)

    @Test func aChangeReloadsOnlyTheLoadedDaysItsSpanTouches() async throws {
        let oldest = try intake(30, on: 12)
        try intake(30, on: 14)
        let model = model()
        await model.load()
        #expect(values(model) == [30, 30])

        // Changed behind the event log, so nothing announces it.
        try write { try $0.execute(sql: "UPDATE event SET value = 99 WHERE id = ?", arguments: [oldest.id.uuidString]) }

        // One transaction writing to a day between the loaded days and to a day newer than all of
        // them: its span runs from the 13th to the 15th and misses the 12th.
        let changes = log.changes()
        var received = changes.makeAsyncIterator()
        let (day13, day15) = (try noon(13), try noon(15))
        try write { db in
            _ = try intake(40, at: day13, in: db)
            _ = try intake(50, at: day15, in: db)
        }
        await model.apply(try #require(await received.next()))
        #expect(values(model) == [50, 30, 40, 30], "the 12th is not read again")

        try write { try log.touch(oldest.id, in: $0) }
        await model.apply(try #require(await received.next()))
        #expect(values(model) == [50, 30, 40, 99])
    }

    @Test func aRecordWrittenWhileNothingIsListedIsShown() async throws {
        let model = model()
        await model.load()
        #expect(model.isLoaded && model.rows.isEmpty)

        let changes = log.changes()
        var received = changes.makeAsyncIterator()
        try intake(30, on: 12)
        await model.apply(try #require(await received.next()))
        #expect(values(model) == [30])
    }

    // MARK: Filter (9.2)

    @Test func theFilterIsKeptUnderRecordsFilterOffAndRebuildsEveryDayPage() async throws {
        for day in [12, 13] {
            try cgmRun(on: day)
            try intake(Double(day), on: day)
        }
        let first = model()
        #expect(first.filterOff.isEmpty, "every type is on at first use")
        await first.load()
        #expect(runs(first).count == 2)

        await first.setListed(.cgm, false).value
        #expect(defaults.stringArray(forKey: RecordsModel.filterKey) == ["cgm"])
        #expect(first.rows.count == 2 && values(first) == [13, 12], "both days are read again without cgm")

        let relaunched = model()
        #expect(relaunched.filterOff == [.cgm])
        await relaunched.load()
        #expect(relaunched.rows.count == 2)

        await relaunched.setListed(.cgm, true).value
        #expect(defaults.stringArray(forKey: RecordsModel.filterKey) == [])
        #expect(runs(relaunched).count == 2)
    }

    // MARK: Paging (9.1, 9.8)

    @Test func theFirstLoadBuildsFiftyRowsAndLaterLoadsReadOlderDays() async throws {
        let days = try (1 ... 60).map { try noon($0) }
        try write { db in
            for (index, day) in days.enumerated() {
                _ = try intake(Double(index), at: day, in: db)
            }
        }
        let model = model()
        await model.load()
        #expect(model.rows.count == 50)
        #expect(values(model).first == 59)

        await model.loadMore()
        #expect(model.rows.count == 60)
        await model.loadMore()
        #expect(model.rows.count == 60, "history has ended")
    }

    // MARK: Runs (9.4)

    @Test func aRunOpensAndCloses() async throws {
        try cgmRun(on: 12)
        let model = model()
        await model.load()
        let run = try #require(runs(model).first)
        #expect(!run.isOpen && model.rows.count == 1)

        model.toggle(run)
        let open = try #require(runs(model).first)
        #expect(open.isOpen && model.rows.count == 4)

        model.toggle(open)
        #expect(model.rows.count == 1 && model.opened.isEmpty)
    }
}
