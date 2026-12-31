import Foundation
import GRDB
@testable import Medata
import Records
import Testing

/// The Records page's model (records 1.4, 9.1, 9.2, 9.4, 9.8). Days are UTC days here, and
/// `start` is 08:00 on its day.
@MainActor
struct RecordsModelTests {
    private let fixture: EntryFixture
    private let suite = "RecordsModelTests-\(UUID())"
    private let defaults: UserDefaults
    private var start: Date { EntryFixture.start }
    private let day = 86_400.0

    init() throws {
        fixture = try EntryFixture()
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Loading (9.1, 9.8)

    @Test func theFirstLoadReadsDaysUntilFiftyRowsAndLaterLoadsReadOlderDays() async throws {
        // Three records a day on every second day: 17 days make the first 50 rows.
        for index in 0..<40 {
            for minute in 0..<3 {
                try insert(.intake, at: start - Double(index) * 2 * day + Double(minute) * 60, value: Double(index))
            }
        }
        let model = model()
        #expect(!model.isLoaded)

        await model.load()

        #expect(model.isLoaded)
        #expect(model.days.count == 17)
        #expect(model.rows.count == 51)
        #expect(model.rows.map(\.time) == model.rows.map(\.time).sorted(by: >), "newest first")

        await model.loadMore()
        #expect(model.days.count == 34)
        await model.loadMore()
        await model.loadMore()
        #expect(model.days.count == 40, "history ends")
        #expect(Set(model.rows.map(\.id)).count == 120, "no day is loaded twice")
    }

    @Test func withNothingStoredTheFirstLoadBuildsNoRow() async {
        let model = model()
        await model.load()
        #expect(model.isLoaded)
        #expect(model.rows.isEmpty)
    }

    @Test func daysFollowTheInjectedZone() async throws {
        // 22:30 UTC is the next day in Sydney and the same day in UTC.
        try insert(.intake, at: start, value: 1)
        try insert(.intake, at: start + 14.5 * 3600, value: 2)
        let sydney = try #require(TimeZone(identifier: "Australia/Sydney"))
        let utc = model()
        let east = RecordsModel(database: fixture.storage.database, log: fixture.log, deletion: fixture.deletion, defaults: defaults, zone: { sydney })

        await utc.load()
        await east.load()

        #expect(utc.days.count == 1)
        #expect(east.days.count == 2)
    }

    // MARK: Changes (1.4)

    /// Every stored value is changed behind the log's back; only the day the announced change
    /// touches shows the new values.
    @Test func aChangeReloadsOnlyTheLoadedDaysItsSpanTouches() async throws {
        for offset in [0, 1, 2] {
            try insert(.intake, at: start - Double(offset) * day, value: 10)
        }
        let model = model()
        await model.load()
        try changeEveryValueUnannounced()

        let change = try await change { try insert(.insulin, at: start - day + 60, value: 5) }
        await model.apply(change)

        #expect(model.days.map { $0.rows.map(\.value) } == [[10], [5, 99], [10]])
    }

    @Test func aChangeLoadsATouchedDayNewerThanTheOldestLoaded() async throws {
        try insert(.intake, at: start, value: 1)
        try insert(.intake, at: start - 4 * day, value: 2)
        let model = model()
        await model.load()

        await model.apply(try await change { try insert(.intake, at: start + 2 * day, value: 3) })
        await model.apply(try await change { try insert(.intake, at: start - 2 * day, value: 4) })

        #expect(model.rows.map(\.value) == [3, 1, 4, 2])
    }

    /// With older days still to page, a change older than every loaded day waits for paging.
    @Test func aChangeOlderThanTheLoadedDaysIsFoundByPaging() async throws {
        for index in 0..<60 {
            try insert(.intake, at: start - Double(index) * day, value: 1)
        }
        let model = model()
        await model.load()
        #expect(model.days.count == 50)

        await model.apply(try await change { try insert(.insulin, at: start - 55 * day + 60, value: 7) })
        #expect(model.days.count == 50)

        await model.loadMore()
        #expect(model.rows.count == 61)
        #expect(model.rows.filter { $0.value == 7 }.count == 1)
    }

    /// Once history has ended nothing more is paged, so an older day is loaded by the change.
    @Test func aChangeOlderThanTheLoadedDaysIsLoadedOnceHistoryHasEnded() async throws {
        try insert(.intake, at: start, value: 1)
        let model = model()
        await model.load()

        await model.apply(try await change { try insert(.intake, at: start - 30 * day, value: 2) })

        #expect(model.rows.map(\.value) == [1, 2])
    }

    @Test func aRecordMovedToAnotherDayLeavesTheDayItWasOn() async throws {
        var moved = try insert(.intake, at: start, value: 1)
        try insert(.intake, at: start - 2 * day, value: 2)
        let model = model()
        await model.load()
        #expect(model.days.count == 2)

        moved.time = start - 2 * day + 60
        let edited = moved
        await model.apply(try await change { try fixture.storage.database.write { try fixture.log.update(edited, in: $0) } })

        #expect(model.days.count == 1)
        #expect(model.rows.map(\.value) == [1, 2])
    }

    @Test func aChangeToAStreamThatIsSwitchedOffReloadsNothing() async throws {
        try insert(.intake, at: start, value: 10)
        let model = model()
        await model.setListed(.insulin, false).value
        try changeEveryValueUnannounced()

        await model.apply(try await change { try insert(.insulin, at: start + 60, value: 5) })

        #expect(model.rows.map(\.value) == [10])
    }

    @Test func theFirstRecordAppearsWithoutAReload() async throws {
        let model = model()
        await model.load()

        await model.apply(try await change { try insert(.intake, at: start, value: 3) })

        #expect(model.rows.map(\.value) == [3])
    }

    @Test func observingShowsAWriteWithNoFurtherCall() async throws {
        let model = model()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        try await wait { model.isLoaded }

        try insert(.intake, at: start, value: 3)

        try await wait { model.rows.count == 1 }
    }

    // MARK: Filter (9.2)

    @Test func everyStreamIsListedAtFirstUse() {
        let model = model()
        #expect(model.filterOff.isEmpty)
        #expect(model.listed == [.meal, .intake, .insulin, .bgl, .cgm, .activity])
        #expect(RecordsModel.streams.map(\.title) == ["Meals", "Carbs", "Insulin", "bgl", "cgm", "Activity"])
    }

    @Test func theFilterIsKeptUnderItsKeyAndRebuildsEveryDayPage() async throws {
        try insert(.intake, at: start, value: 1)
        try insert(.insulin, at: start + 60, value: 2)
        try insert(.intake, at: start - 3 * day, value: 3)
        try insert(.insulin, at: start - 6 * day, value: 4)
        let model = model()
        await model.load()
        #expect(model.rows.map(\.value) == [2, 1, 3, 4])

        await model.setListed(.intake, false).value

        #expect(model.rows.map(\.value) == [2, 4])
        #expect(model.days.count == 2, "a day with nothing listed is not a page")
        #expect(defaults.stringArray(forKey: "records.filterOff") == ["intake"])
        let relaunched = self.model()
        #expect(relaunched.filterOff == [.intake])

        await model.setListed(.intake, true).value
        #expect(model.rows.map(\.value) == [2, 1, 3, 4])
        #expect(defaults.stringArray(forKey: "records.filterOff") == [])
        #expect(model.hiddenLine == nil)

        // The line names the types off in the filter's order.
        await model.setListed(.bgl, false).value
        await model.setListed(.meal, false).value
        #expect(model.hiddenLine == "Meals and bgl hidden")
    }

    // MARK: Runs (9.4)

    @Test func aRunOpensAndClosesAndStaysOpenAsReadingsJoinIt() async throws {
        try insert(readings: (0..<3).map { start + Double($0) * 60 })
        let model = model()
        await model.load()
        #expect(model.rows.count == 1)

        model.toggle(try #require(model.rows.first?.run))
        #expect(model.rows.count == 4)
        #expect(model.rows.first?.run?.isOpen == true)

        await model.apply(try await change { try insert(readings: [start + 180]) })
        #expect(model.rows.count == 5)
        #expect(model.rows.first?.run?.isOpen == true)

        model.toggle(try #require(model.rows.first?.run))
        #expect(model.rows.count == 1)
        #expect(model.rows.first?.run?.isOpen == false)
    }

    // MARK: Marks and deletion (10.2, 10.3, 10.11)

    @Test func markingARunTakesTheReadingsItHoldsAtThatMoment() async throws {
        try insert(readings: (0..<3).map { start + Double($0) * 60 })
        let model = model()
        await model.load()
        model.setSelecting(true)

        model.toggleMark(try #require(model.rows.first))
        #expect(model.markedCount == 3)

        // A reading that joins the run afterwards is not marked, so the run no longer is.
        await model.apply(try await change { try insert(readings: [start + 180]) })
        #expect(model.markedCount == 3)
        #expect(!model.isMarked(try #require(model.rows.first)))

        model.toggleMark(try #require(model.rows.first))
        #expect(model.markedCount == 4)
        model.toggleMark(try #require(model.rows.first))
        #expect(model.markedCount == 0)
    }

    @Test func selectAllMarksTheListedStreamsAndSwitchingOneOffDropsItsMarks() async throws {
        try insert(.intake, at: start, value: 1)
        try insert(.insulin, at: start - 90 * day, value: 2)
        try insert(readings: [start, start + 60])
        let model = model()
        await model.setListed(.insulin, false).value
        model.setSelecting(true)

        await model.selectAll()
        #expect(model.markedCount == 3, "every record of the listed types, loaded or not")

        await model.setListed(.cgm, false).value
        #expect(model.markedCount == 1)
        model.deselectAll()
        #expect(model.markedCount == 0)
    }

    @Test func deletingTheMarksRemovesThemAndEndsSelect() async throws {
        try insert(.intake, at: start, value: 1)
        try insert(.insulin, at: start + 60, value: 2)
        try insert(readings: [start + 120, start + 180])
        let model = model()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        try await wait { model.rows.count == 3 }
        model.setSelecting(true)
        // The run of two readings and the dose.
        model.toggleMark(model.rows[0])
        model.toggleMark(model.rows[1])
        #expect(model.markedCount == 3)

        await model.delete(model.markedScope)

        #expect(!model.isSelecting)
        #expect(model.markedCount == 0)
        try await wait { model.rows.count == 1 }
        #expect(model.rows.map(\.value) == [1])
    }

    @Test func everyRecordCountsBothTablesWhateverTheFilter() async throws {
        try insert(.intake, at: start, value: 1)
        try insert(readings: [start, start + 60])
        let model = model()
        await model.setListed(.cgm, false).value

        let every = try #require(await model.everyRecord())
        #expect(every.count == 3)
        // A record that arrives after the count is not deleted (10.7).
        try insert(.intake, at: start + 120, value: 9)
        await model.delete(every.scope)

        await model.setListed(.cgm, true).value
        #expect(model.rows.map(\.value) == [9])
    }

    @Test func aDeletionThatThrowsSaysSoAndKeepsTheRowsAndTheMarks() async throws {
        try insert(.intake, at: start, value: 1)
        let model = model()
        await model.load()
        model.setSelecting(true)
        model.toggleMark(model.rows[0])
        try fixture.refuseDeletes()

        await model.delete(model.markedScope)

        #expect(model.deleteFailed)
        #expect(!model.isDeleting)
        #expect(model.isSelecting && model.markedCount == 1)
        #expect(try fixture.events(.intake).count == 1)
    }

    /// After a deletion empties the loaded days, older records are paged in.
    @Test func aDeletionThatEmptiesTheLoadedDaysLoadsOlderOnes() async throws {
        for index in 0..<60 {
            try insert(.intake, at: start - Double(index) * day, value: Double(index))
        }
        let model = model()
        await model.load()
        #expect(model.days.count == 50)
        let newest = Set(try fixture.events(.intake).filter { $0.value ?? 0 < 50 }.map(\.seq))

        let change = try await change {
            try fixture.storage.database.write { _ = try fixture.log.delete(.rows(events: newest, readings: []), in: $0) }
        }
        await model.apply(change)

        #expect(model.rows.count == 10)
    }

    // MARK: Delete by date (10.4)

    @Test func theDateCountFollowsTheDatesFromTheStartOfTheFirstDayToTheEndOfTheLast() async throws {
        try insert(.intake, at: start, value: 1)
        try insert(.intake, at: start - 2 * day, value: 2)
        try insert(readings: [start - 2 * day, start - 3 * day])
        let model = DeleteByDateModel(database: fixture.storage.database, log: fixture.log, now: start, zone: { .gmt })
        #expect(model.counting == nil, "nothing is read until the page appears")
        model.recount()
        await model.counting?.value
        #expect(model.counted?.count == 1)
        #expect(model.interval == DateInterval(start: start - 8 * 3600, duration: day))

        model.from = start - 2 * day
        await model.counting?.value
        #expect(model.counted?.count == 3)

        // The to date is no earlier than the from date.
        model.to = start - 3 * day
        model.from = start - 2 * day
        await model.counting?.value
        #expect(model.to == model.from)
        #expect(model.counted?.count == 2)
    }

    // MARK: Helpers

    private func model() -> RecordsModel {
        RecordsModel(database: fixture.storage.database, log: fixture.log, deletion: fixture.deletion, defaults: defaults, zone: { .gmt })
    }

    @discardableResult
    private func insert(_ type: EventType, at time: Date, value: Double) throws -> Event {
        try fixture.insert(EventDraft(type: type, time: time, value: value))
    }

    private func insert(readings times: [Date]) throws {
        let drafts = times.map { ReadingDraft(time: $0, value: 6.2, kind: "cgm", mark: "sensor") }
        _ = try fixture.storage.database.write { try fixture.log.insert(drafts, in: $0) }
    }

    /// A write that does not go through the log, so nothing is announced; what is shown is then
    /// out of date until it is read again.
    private func changeEveryValueUnannounced() throws {
        try fixture.storage.database.write { try $0.execute(sql: "UPDATE event SET value = 99") }
    }

    /// The change the log announces for `write`.
    private func change(_ write: () throws -> Void) async throws -> EventChange {
        var changes = fixture.log.changes().makeAsyncIterator()
        try write()
        return try #require(await changes.next())
    }

    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}

private extension TimelineRow {
    var run: Run? {
        if case .run(let run) = self { run } else { nil }
    }

    var time: Date {
        switch self {
        case .record(let event): event.time
        case .reading(let reading, _): reading.time
        case .run(let run): run.last
        }
    }

    var value: Double? {
        switch self {
        case .record(let event): event.value
        case .reading(let reading, _): reading.value
        case .run: nil
        }
    }
}
