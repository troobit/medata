import Foundation
import GRDB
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

    /// Readings of runs the user opened and has not closed since; in memory only (9.4).
    private var opened: Set<Int64> = []
    /// Whether the oldest listed record is in a loaded day.
    private var reachedEnd = false
    private var lastRead: Task<Void, Never>?

    private let database: any DatabaseReader
    private let eventLog: EventLog
    private let defaults: UserDefaults
    private let zone: () -> TimeZone
    private let log = Log(category: "records")

    init(
        database: any DatabaseReader, log: EventLog, defaults: UserDefaults = .standard,
        zone: @escaping () -> TimeZone = { .current }
    ) {
        self.database = database
        eventLog = log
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
        await read { reader in
            try Self.pages(before: .distantFuture, reader)
        } then: { model, read in
            model.days = read.days
            model.reachedEnd = read.reachedEnd
            model.isLoaded = true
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
                let error = error as NSError
                log.error("timeline_read_failed", .code("\(error.domain).\(error.code)"))
            }
        }
        lastRead = task
        await task.value
    }
}
