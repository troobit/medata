import Foundation
import GRDB
import MedataKit
import Observation
import Platform
import Records

/// What the Records page shows: the loaded day pages and their rows, the filter, the open runs and
/// the marks of `Select` (records design, Timeline and Deletion). Reads run on a pool reader, and the
/// operations that read run one at a time, so a change, a later load and a filter change never
/// interleave.
@MainActor @Observable
final class RecordsModel {
    /// The streams switched off, as their raw values. Absent at first use, so every type is on (9.2).
    static let filterKey = "records.filterOff"
    /// Rows the first load builds and each later load adds (9.8).
    static let pageRows = 50

    struct FilterItem: Identifiable {
        let stream: RecordStream
        let title: String
        var id: String { stream.rawValue }
    }

    /// The filter menu, in its order (9.2).
    static let filterItems = [
        FilterItem(stream: .meal, title: "Meals"), FilterItem(stream: .intake, title: "Carbs"),
        FilterItem(stream: .insulin, title: "Insulin"), FilterItem(stream: .bgl, title: "bgl"),
        FilterItem(stream: .cgm, title: "cgm"), FilterItem(stream: .activity, title: "Activity"),
    ]

    /// Every loaded day's rows, newest first.
    private(set) var rows: [TimelineRow] = []
    /// False until the first load has run, so the empty state does not show before it (9.7).
    private(set) var isLoaded = false
    private(set) var filterOff: Set<RecordStream>
    /// The readings of open runs; in memory only, so every run is collapsed after a relaunch (9.4).
    private(set) var opened: Set<Int64> = []
    /// True while `Select` is on.
    private(set) var isSelecting = false
    /// The marked records' `seq`s by stream; the stream says which table a `seq` is in (10.2).
    private(set) var marks: [RecordStream: Set<Int64>] = [:]
    /// True while a deletion runs, for the progress indicator.
    private(set) var isDeleting = false
    /// Set when a deletion fails; the page says so and clears it (10.11).
    var deleteFailed = false

    /// Loaded day pages, newest first. Days with nothing listed are never loaded.
    @ObservationIgnored private var days: [TimelineDay] = []
    /// True once no older day holds a listed record.
    @ObservationIgnored private var historyEnded = false
    @ObservationIgnored private var isLoadingMore = false
    @ObservationIgnored private var calendar: Calendar
    /// The last operation queued; each one waits for the one before it.
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?
    private let log: EventLog
    private let deletion: RecordDeletion
    private let defaults: UserDefaults
    private let zone: () -> TimeZone
    private let logger = Log(category: "records")

    init(log: EventLog, deletion: RecordDeletion, defaults: UserDefaults = .standard, zone: @escaping () -> TimeZone = { .current }) {
        self.log = log
        self.deletion = deletion
        self.defaults = defaults
        self.zone = zone
        calendar = .medata(zone: zone())
        filterOff = Set((defaults.stringArray(forKey: Self.filterKey) ?? []).map(RecordStream.init(rawValue:)))
    }

    /// The streams switched on.
    var listed: Set<RecordStream> {
        Set(Self.filterItems.map(\.stream)).subtracting(filterOff)
    }

    func isListed(_ stream: RecordStream) -> Bool {
        !filterOff.contains(stream)
    }

    /// Loads the first rows, then follows every write to the event log for as long as the model
    /// exists, whether or not the page is showing (1.4).
    func start() {
        guard following == nil else { return }
        let changes = log.changes()
        following = Task { [weak self] in
            await self?.load()
            for await change in changes {
                guard let self else { return }
                await apply(change)
            }
        }
    }

    /// The first load: day pages from the newest until 50 rows are built or history ends (9.8).
    func load() async {
        await serially {
            await self.extend(to: Self.pageRows)
            self.isLoaded = true
        }
    }

    /// Loads older days as the list nears its end.
    func loadMore() async {
        guard isLoaded, !historyEnded, !isLoadingMore else { return }
        isLoadingMore = true
        await serially { await self.extend(to: self.rows.count + Self.pageRows) }
        isLoadingMore = false
    }

    /// Reads again each loaded day the change's span touches, and loads a touched day that lies
    /// between the loaded days or is newer than all of them. A day older than every loaded day is
    /// left to a later load, unless history has already been read to its end (1.4, 9.5).
    func apply(_ change: EventChange) async {
        await serially { await self.refresh(change) }
    }

    /// Switches a stream on or off, keeps the choice and rebuilds every day page (9.2). Switching a
    /// stream off drops its marks (10.2). The filter changes at once, for the menu's checkmark; the
    /// returned task rebuilds the rows.
    @discardableResult
    func setListed(_ stream: RecordStream, _ on: Bool) -> Task<Void, Never> {
        if on {
            filterOff.remove(stream)
        } else {
            filterOff.insert(stream)
            marks[stream] = nil
        }
        defaults.set(filterOff.map(\.rawValue).sorted(), forKey: Self.filterKey)
        return Task { await reload() }
    }

    /// Reads every day page again from the newest, with the calendar of the device's zone now: after
    /// a filter change, a new day or a change of time zone (1.6).
    func reload() async {
        await serially {
            self.calendar = .medata(zone: self.zone())
            guard let read = await self.read(before: .distantFuture, stop: nil, rows: Self.pageRows) else { return }
            self.days = read.days
            self.historyEnded = read.ended
            self.rebuildRows()
        }
    }

    /// Opens a collapsed run or collapses an open one (9.4). A run is open while any reading in it
    /// is in `opened`, so it stays open as readings join it and each part stays open when it splits.
    func toggle(_ run: Run) {
        if run.isOpen {
            opened.subtract(run.seqs)
        } else {
            opened.formUnion(run.seqs)
        }
        rebuildRows()
    }

    // MARK: Select and delete (10.1–10.5, 10.11)

    /// The number of marked records, for `Delete (n)`.
    var markCount: Int {
        marks.values.reduce(0) { $0 + $1.count }
    }

    /// The marked records, as the scope `Delete (n)` deletes (10.3).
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

    /// Turns `Select` on or off; either way no row is marked.
    func setSelecting(_ on: Bool) {
        isSelecting = on
        marks = [:]
    }

    /// A run is marked while every reading it holds is.
    func isMarked(_ row: TimelineRow) -> Bool {
        let (stream, seqs) = Self.records(row)
        return marks[stream].map { $0.isSuperset(of: seqs) } ?? false
    }

    /// Marks an unmarked row and unmarks a marked one. A run marks or unmarks the readings it holds
    /// at that moment (10.2).
    func toggleMark(_ row: TimelineRow) {
        let (stream, seqs) = Self.records(row)
        if isMarked(row) {
            marks[stream]?.subtract(seqs)
        } else {
            marks[stream, default: []].formUnion(seqs)
        }
    }

    /// Marks every stored record of the listed streams, read from their indices, loaded or not (10.2).
    func markAll() async {
        let log = log
        let listed = listed
        do {
            marks = try await log.storage.database.read { db in
                try Dictionary(uniqueKeysWithValues: listed.map { ($0, Set(try log.seqs(in: $0, in: db))) }).filter { !$0.value.isEmpty }
            }
        } catch {
            logger.error("records_read_failed")
        }
    }

    func deselectAll() {
        marks = [:]
    }

    /// Every record of every type, whatever the filter, for `Delete All Records…` (10.5, 10.6). Nil
    /// when the read throws.
    func countAll() async -> PendingDeletion? {
        await count { log, db in .all(upTo: try log.highWater(in: db)) }
    }

    /// Every record of every type from the start of the day holding `from` to the end of the day
    /// holding `through`, for `Delete by Date…` (10.4, 10.6). Nil when the read throws.
    func countDays(from: Date, through: Date) async -> PendingDeletion? {
        let calendar = calendar
        return await count { log, db in
            .days(from: from, through: through, calendar: calendar, upTo: try log.highWater(in: db))
        }
    }

    /// Deletes the scope in one transaction. The rows change through the change the deletion
    /// announces; a deletion that throws removes nothing and sets `deleteFailed` (10.11). A
    /// deletion made while selecting ends `Select`.
    func delete(_ scope: DeletionScope) async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await deletion.delete(scope)
            if isSelecting {
                setSelecting(false)
            }
        } catch {
            logger.error("records_delete_failed")
            deleteFailed = true
        }
    }

    // MARK: Internals

    /// The stream and the `seq`s a row stands for: one record, or the readings a run holds.
    private static func records(_ row: TimelineRow) -> (stream: RecordStream, seqs: [Int64]) {
        switch row {
        case .record(let event): (event.stream, [event.seq])
        case .reading(let reading, _): (reading.stream, [reading.seq])
        case .run(let run): (.cgm, run.seqs)
        }
    }

    /// Reads the scope `make` gives and counts it, in one snapshot.
    private func count(_ make: @escaping @Sendable (EventLog, Database) throws -> DeletionScope) async -> PendingDeletion? {
        let log = log
        do {
            return try await log.storage.database.read { db in
                let scope = try make(log, db)
                return PendingDeletion(scope: scope, count: try log.count(scope, in: db))
            }
        } catch {
            logger.error("records_read_failed")
            return nil
        }
    }

    /// Runs `operation` after every operation queued before it.
    private func serially(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = queue
        let current = Task { @MainActor in
            await previous?.value
            await operation()
        }
        queue = current
        await current.value
    }

    /// Loads older days until the rows number `target` or history ends.
    private func extend(to target: Int) async {
        guard !historyEnded, rows.count < target else { return }
        let before = days.last?.interval.start ?? .distantFuture
        guard let read = await read(before: before, stop: nil, rows: target - rows.count) else { return }
        days += read.days
        historyEnded = read.ended
        rebuildRows()
    }

    private func refresh(_ change: EventChange) async {
        if change.span != nil, change.streams.isDisjoint(with: listed) { return }
        guard let oldest = days.last?.interval.start else {
            historyEnded = false
            await extend(to: Self.pageRows)
            return
        }
        let upper = change.span.map { day(containing: $0.upperBound).end } ?? .distantFuture
        var lower = change.span.map { day(containing: $0.lowerBound).start } ?? .distantPast
        if !historyEnded {
            lower = max(lower, oldest)
        }
        guard upper > lower, let read = await read(before: upper, stop: lower, rows: nil) else { return }
        let kept = days.filter { $0.interval.start >= upper || $0.interval.start < lower }
        days = (kept + read.days).sorted { $0.interval.start > $1.interval.start }
        if read.ended {
            historyEnded = true
        }
        rebuildRows()
        await extend(to: Self.pageRows)
    }

    /// Day pages before `before`, newest first, in one snapshot: every day down to `stop` where it
    /// is given, else until they hold `rows` rows. Nil when the read throws; the page then keeps
    /// what it shows and reads again at the next change (design, Error Handling).
    private func read(before: Date, stop: Date?, rows: Int?) async -> (days: [TimelineDay], ended: Bool)? {
        let reader = DayReader(log: log, streams: listed, calendar: calendar, opened: opened)
        do {
            return try await log.storage.database.read { db in
                try reader.days(before: before, stop: stop, rows: rows, in: db)
            }
        } catch {
            logger.error("records_read_failed")
            return nil
        }
    }

    private func rebuildRows() {
        rows = days.flatMap { Timeline.rows($0, opened: opened) }
    }

    private func day(containing date: Date) -> DateInterval {
        // A Gregorian calendar always has a day around any date.
        calendar.dateInterval(of: .day, for: date)!
    }
}

/// A deletion counted for its confirmation: the scope shown is the scope deleted (10.7).
struct PendingDeletion: Equatable, Sendable {
    let scope: DeletionScope
    let count: Int
}

/// Reads day pages newest first by seeking each listed stream's latest time before the oldest day
/// read so far (records design, Timeline: Paging). Nonisolated, as it runs on a pool reader.
private nonisolated struct DayReader: Sendable {
    let log: EventLog
    let streams: Set<RecordStream>
    let calendar: Calendar
    let opened: Set<Int64>

    /// `ended` is true when no older day holds a listed record.
    func days(before: Date, stop: Date?, rows: Int?, in db: Database) throws -> (days: [TimelineDay], ended: Bool) {
        var days: [TimelineDay] = []
        var count = 0
        var before = before
        while true {
            guard let time = try log.latestListedTime(before: before, streams: streams, in: db) else { return (days, true) }
            if let stop, time < stop { return (days, false) }
            let day = try log.timelineDay(containing: time, streams: streams, calendar: calendar, in: db)
            days.append(day)
            before = day.interval.start
            count += Timeline.rows(day, opened: opened).count
            if let rows, count >= rows { return (days, false) }
        }
    }
}
