import Foundation
import GRDB
import MedataKit
import Observation
import Platform
import Records

/// What the Records page shows: the loaded day pages, newest first, and the rows built from them
/// (records design, Timeline). Days are read off the main actor, one read at a time.
@MainActor
@Observable
final class RecordsModel {
    /// The `UserDefaults` key holding the streams switched off (9.2).
    static let filterKey = "records.filterOff"
    /// The filter's items, in the order shown.
    static let streams: [(title: String, stream: Records.Stream)] = [
        ("Meals", .meal), ("Carbs", .intake), ("Insulin", .insulin), ("bgl", .bgl), ("cgm", .cgm), ("Activity", .activity),
    ]
    /// The first load, and each later one, reads days until it has built this many rows (9.8).
    nonisolated static let pageRows = 50

    nonisolated struct Day: Equatable, Sendable {
        let page: TimelineDay
        var rows: [TimelineRow]
    }

    private(set) var days: [Day] = [] {
        didSet { rows = days.flatMap(\.rows) }
    }
    private(set) var rows: [TimelineRow] = []
    /// The streams switched off in the filter; none at first use (9.2).
    private(set) var filterOff: Set<Records.Stream>
    /// False until the first load has returned, so the empty state does not flash before it.
    private(set) var isLoaded = false

    /// Whether `Select` is on: a tap then marks a row (10.2).
    private(set) var isSelecting = false
    /// The marked rows by stream; the stream says which table a `seq` is in (10.2).
    private(set) var marks: [Records.Stream: Set<Int64>] = [:]
    /// True while a deletion runs.
    private(set) var isDeleting = false
    /// Set when a deletion threw; the page then says `Delete failed` (10.11).
    var deleteFailed = false

    /// Readings of runs the user opened and has not closed since; in memory only (9.4).
    private var opened: Set<Int64> = []
    /// Whether the oldest listed record is in a loaded day.
    private var reachedEnd = false
    private var lastRead: Task<Void, Never>?

    private let database: any DatabaseReader
    private let eventLog: EventLog
    private let deletion: RecordDeletion
    private let defaults: UserDefaults
    private let zone: () -> TimeZone
    private let log = Log(category: "records")

    init(
        database: any DatabaseReader, log: EventLog, deletion: RecordDeletion, defaults: UserDefaults = .standard,
        zone: @escaping () -> TimeZone = { .current }
    ) {
        self.database = database
        eventLog = log
        self.deletion = deletion
        self.defaults = defaults
        self.zone = zone
        filterOff = Set((defaults.stringArray(forKey: Self.filterKey) ?? []).map(Records.Stream.init(rawValue:)))
    }

    var listed: Set<Records.Stream> {
        Set(Self.streams.map(\.stream)).subtracting(filterOff)
    }

    // MARK: Loading

    /// Loads the first rows, then applies each change to the log for as long as the task lives (1.4).
    func observe() async {
        // Subscribed before the first read, so no change between the two is missed.
        let changes = eventLog.changes()
        await load()
        for await change in changes {
            await apply(change)
        }
    }

    /// Reads the newest days afresh, replacing every loaded day. Also what a change of zone or of
    /// the filter needs, since both move every day's contents.
    func load() async {
        let start = ContinuousClock.now
        await read { reader in
            try Self.pages(before: .distantFuture, reader)
        } then: { model, read in
            model.days = read.days
            model.reachedEnd = read.reachedEnd
            model.isLoaded = true
            // The first rows' bound (9.8).
            model.log.info("timeline_loaded", .ms(since: start), .count(model.rows.count))
        }
    }

    /// Reads older days, as the list nears its end.
    func loadMore() async {
        await read { reader in
            guard !reader.reachedEnd, let oldest = reader.oldest else { return nil }
            return try Self.pages(before: oldest, reader)
        } then: { model, read in
            model.days += read.days
            model.reachedEnd = read.reachedEnd
        }
    }

    /// Reloads each loaded day the change's span touches, and loads a touched day that is newer
    /// than the oldest loaded one; an older one is found by paging (records design, Timeline).
    func apply(_ change: EventChange) async {
        guard !change.streams.isDisjoint(with: listed) else { return }
        guard let span = change.span else { return await load() }
        await read { reader in
            guard let oldest = reader.oldest else { return try Self.pages(before: .distantFuture, reader) }
            let calendar = reader.calendar
            let from = calendar.startOfDay(for: reader.reachedEnd ? span.lowerBound : max(span.lowerBound, oldest))
            let to = calendar.dateInterval(of: .day, for: span.upperBound)?.end ?? span.upperBound
            guard from < to else { return nil }
            var touched: [Day] = []
            var before = to
            while let time = try reader.latestListedTime(before: before), time >= from {
                let day = try reader.day(containing: time)
                touched.append(day)
                before = day.page.interval.start
            }
            let kept = reader.loaded.filter { $0 < from || $0 >= to }
            return Pages(days: touched, reachedEnd: reader.reachedEnd, keeping: Set(kept))
        } then: { model, read in
            guard let keeping = read.keeping else {
                model.days = read.days
                model.reachedEnd = read.reachedEnd
                return
            }
            let kept = model.days.filter { keeping.contains($0.page.interval.start) }
            model.days = (kept + read.days).sorted { $0.page.interval.start > $1.page.interval.start }
        }
        // A deletion can leave fewer rows than fill the list, which would then never ask for more.
        if days.isEmpty {
            await load()
        } else if rows.count < Self.pageRows {
            await loadMore()
        }
    }

    // MARK: Filter and runs

    /// Switches a stream on or off and keeps the choice, at once; the task it returns rebuilds
    /// every day page (9.2).
    @discardableResult
    func setListed(_ stream: Records.Stream, _ isListed: Bool) -> Task<Void, Never> {
        if isListed {
            filterOff.remove(stream)
        } else {
            filterOff.insert(stream)
            marks[stream] = nil
        }
        defaults.set(filterOff.map(\.rawValue).sorted(), forKey: Self.filterKey)
        return Task { await load() }
    }

    /// Opens a collapsed run, or closes an open one (9.4).
    func toggle(_ run: Run) {
        if run.isOpen {
            opened.subtract(run.seqs)
        } else {
            opened.formUnion(run.seqs)
        }
        guard let index = days.firstIndex(where: { $0.page.interval.contains(run.first) }) else { return }
        days[index].rows = Timeline.rows(days[index].page, opened: opened)
    }

    // MARK: Marks and deletion

    var markedCount: Int {
        marks.values.reduce(0) { $0 + $1.count }
    }

    /// The marked rows as a deletion names them.
    var markedScope: DeletionScope {
        var events: Set<Int64> = []
        var readings: Set<Int64> = []
        for (stream, seqs) in marks {
            if stream.isReading {
                readings.formUnion(seqs)
            } else {
                events.formUnion(seqs)
            }
        }
        return .rows(events: events, readings: readings)
    }

    /// Turns `Select` on or off; turning it off clears the marks.
    func setSelecting(_ isSelecting: Bool) {
        self.isSelecting = isSelecting
        marks = [:]
    }

    /// A run is marked while every reading in it is.
    func isMarked(_ row: TimelineRow) -> Bool {
        switch row {
        case .record(let event): marks[event.stream]?.contains(event.seq) ?? false
        case .reading(let reading, _): marks[reading.stream]?.contains(reading.seq) ?? false
        case .run(let run): marks[.cgm]?.isSuperset(of: run.seqs) ?? false
        }
    }

    /// Marks a row, or clears its mark. A run stands for the readings it holds at this moment (10.2).
    func toggleMark(_ row: TimelineRow) {
        let (stream, seqs): (Records.Stream, [Int64]) = switch row {
        case .record(let event): (event.stream, [event.seq])
        case .reading(let reading, _): (reading.stream, [reading.seq])
        case .run(let run): (.cgm, run.seqs)
        }
        if isMarked(row) {
            marks[stream]?.subtract(seqs)
        } else {
            marks[stream, default: []].formUnion(seqs)
        }
    }

    /// Marks every record of the listed streams, read from each stream's index (10.2).
    func selectAll() async {
        let (eventLog, streams) = (eventLog, listed)
        do {
            let all = try await database.read { db in
                try Dictionary(uniqueKeysWithValues: streams.map { ($0, try eventLog.seqs(in: $0, in: db)) })
            }
            // A stream switched off while the read ran keeps no marks.
            marks = all.filter { listed.contains($0.key) && !$0.value.isEmpty }
        } catch {
            logFailure("select_all_failed", error)
        }
    }

    func deselectAll() {
        marks = [:]
    }

    /// Every record stored at this moment, and how many there are (10.5).
    func everyRecord() async -> (scope: DeletionScope, count: Int)? {
        let eventLog = eventLog
        do {
            return try await database.read { db in
                let scope = DeletionScope.all(upTo: try eventLog.highWater(in: db))
                return (scope, try eventLog.count(scope, in: db))
            }
        } catch {
            logFailure("count_failed", error)
            return nil
        }
    }

    /// Deletes the scope's records. A throw removes nothing and sets `deleteFailed` (10.11).
    func delete(_ scope: DeletionScope) async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            let start = ContinuousClock.now
            let count = try await deletion.delete(scope)
            // The bound of `Delete All Records…` (10.12).
            log.info("records_deleted", .ms(since: start), .count(count))
            // No swipe is offered in `Select`, so a deletion made there is of the marks or of everything.
            marks = [:]
            isSelecting = false
        } catch {
            logFailure("delete_failed", error)
            deleteFailed = true
        }
    }

    private func logFailure(_ event: StaticString, _ error: any Error) {
        let error = error as NSError
        log.error(event, .code("\(error.domain).\(error.code)"))
    }

    // MARK: Reading

    /// What a read returns: days to show, and for a change the starts of the loaded days to keep.
    private nonisolated struct Pages: Sendable {
        var days: [Day]
        var reachedEnd: Bool
        var keeping: Set<Date>?
    }

    /// The model's state as one read sees it, with the database it reads.
    private nonisolated struct Reader {
        let db: Database
        let eventLog: EventLog
        let streams: Set<Records.Stream>
        let calendar: Calendar
        let opened: Set<Int64>
        /// The starts of the loaded days, newest first.
        let loaded: [Date]
        let reachedEnd: Bool

        var oldest: Date? { loaded.last }

        func latestListedTime(before: Date) throws -> Date? {
            try eventLog.latestListedTime(before: before, streams: streams, in: db)
        }

        func day(containing time: Date) throws -> Day {
            let page = try eventLog.timelineDay(containing: time, streams: streams, calendar: calendar, in: db)
            return Day(page: page, rows: Timeline.rows(page, opened: opened))
        }
    }

    /// Days older than `before`, newest first, until `pageRows` rows are built or history ends.
    /// Paging seeks the latest day holding a listed record, so empty days are never read.
    private nonisolated static func pages(before: Date, _ reader: Reader) throws -> Pages {
        var days: [Day] = []
        var count = 0
        var before = before
        while count < pageRows {
            guard let time = try reader.latestListedTime(before: before) else {
                return Pages(days: days, reachedEnd: true)
            }
            let day = try reader.day(containing: time)
            days.append(day)
            count += day.rows.count
            before = day.page.interval.start
        }
        return Pages(days: days, reachedEnd: false)
    }

    /// Runs one read after any read already asked for, in one database snapshot, and hands its
    /// result to `then` on the main actor. A read that throws leaves what is shown; the next
    /// change reads again (records design, Error Handling).
    private func read(
        _ work: @escaping @Sendable (Reader) throws -> Pages?, then: @escaping (RecordsModel, Pages) -> Void
    ) async {
        let previous = lastRead
        let task = Task {
            await previous?.value
            let (eventLog, streams, calendar, opened) = (eventLog, listed, Calendar.medata(zone: zone()), opened)
            let (loaded, reachedEnd) = (days.map(\.page.interval.start), reachedEnd)
            do {
                let pages = try await database.read { db in
                    try work(Reader(
                        db: db, eventLog: eventLog, streams: streams, calendar: calendar, opened: opened, loaded: loaded,
                        reachedEnd: reachedEnd
                    ))
                }
                if var pages {
                    // A run toggled while the read ran is shown as the user left it.
                    if self.opened != opened {
                        pages.days = pages.days.map { Day(page: $0.page, rows: Timeline.rows($0.page, opened: self.opened)) }
                    }
                    then(self, pages)
                }
            } catch {
                logFailure("timeline_read_failed", error)
            }
        }
        lastRead = task
        await task.value
    }
}
