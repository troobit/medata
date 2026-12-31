import Foundation
import GRDB
import Platform
import Synchronization

/// The one way events and readings are written, changed and read (records 1.1–1.5, 1.7).
///
/// The app creates one and gives it to every writer; copies share their subscribers. Every
/// function runs on the `Database` the caller supplies, and a function that writes must be called
/// inside a transaction, so that several writes are one change: all applied, or none (1.5).
public struct EventLog: Sendable {
    let storage: Storage
    private let zone: @Sendable () -> TimeZone
    let announcer = Announcer()

    /// `zone` gives the device's time zone at each write (1.7).
    public init(storage: Storage, zone: @escaping @Sendable () -> TimeZone = { .current }) {
        self.storage = storage
        self.zone = zone
    }

    // MARK: Schema

    /// Creates the two tables and three indices (records design, Data Models). `type`, `kind` and
    /// `mark` carry no `CHECK`, so a build that adds a type creates the same schema (1.2).
    public static func schema(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE event (
                seq         INTEGER PRIMARY KEY AUTOINCREMENT,
                id          TEXT    NOT NULL UNIQUE,
                type        TEXT    NOT NULL,
                time        INTEGER NOT NULL,
                zone        TEXT    NOT NULL,
                zone_offset INTEGER NOT NULL,
                value       REAL,
                kind        TEXT,
                mark        TEXT,
                detail      TEXT
            );
            CREATE INDEX event_stream_time ON event (type, time, seq, value);
            CREATE INDEX event_time        ON event (time, seq);

            CREATE TABLE reading (
                seq         INTEGER PRIMARY KEY AUTOINCREMENT,
                time        INTEGER NOT NULL,
                value       REAL    NOT NULL,
                kind        TEXT    NOT NULL,
                mark        TEXT    NOT NULL,
                zone        TEXT    NOT NULL,
                zone_offset INTEGER NOT NULL
            );
            CREATE INDEX reading_kind_time ON reading (kind, time, seq, value);
            """)
    }

    // MARK: Events

    @discardableResult
    public func insert(_ draft: EventDraft, in db: Database) throws -> Event {
        let (zone, offset) = zoneNow()
        let event = try insert(draft, zone: zone, offset: offset, in: db)
        let time = event.time.milliseconds
        announcer.note([event.stream], time...time, in: db)
        return event
    }

    public func insert(_ drafts: [EventDraft], in db: Database) throws {
        guard !drafts.isEmpty else { return }
        let (zone, offset) = zoneNow()
        var touched = Touched()
        for draft in drafts {
            let event = try insert(draft, zone: zone, offset: offset, in: db)
            touched.add(event.stream, event.time.milliseconds)
        }
        announcer.note(touched, in: db)
    }

    /// Writes `time`, `value`, `kind` and `detail` for the event with this identity; nothing else
    /// of an event can change (8.2). Throws `EventLogError.notFound` when it is not stored.
    public func update(_ event: Event, in db: Database) throws {
        let stored = try storedEvent(event.id, in: db)
        let time = event.time.milliseconds
        try db.execute(
            sql: "UPDATE event SET time = ?, value = ?, kind = ?, detail = ? WHERE id = ?",
            arguments: [time, event.value, event.kind, try event.detail.json, event.id.uuidString]
        )
        announcer.note([stored.stream], min(stored.time, time)...max(stored.time, time), in: db)
    }

    /// Announces a change to an event whose own columns did not change, for a module that changed
    /// what its row shows.
    public func touch(_ id: UUID, in db: Database) throws {
        let stored = try storedEvent(id, in: db)
        announcer.note([stored.stream], stored.time...stored.time, in: db)
    }

    public func event(_ id: UUID, in db: Database) throws -> Event? {
        try Row.fetchOne(db, sql: "SELECT * FROM event WHERE id = ?", arguments: [id.uuidString]).map(Event.init(row:))
    }

    /// The events of `streams` with `from <= time < to`, oldest first; same-instant events in
    /// `seq` order.
    public func events(in streams: Set<RecordStream>, from: Date, to: Date, in db: Database) throws -> [Event] {
        guard !streams.isEmpty else { return [] }
        let types = streams.map(\.rawValue)
        return try Row.fetchAll(
            db,
            sql: """
                SELECT * FROM event WHERE type IN (\(Self.marks(types.count))) AND time >= ? AND time < ?
                ORDER BY time, seq
                """,
            arguments: StatementArguments(types) + [from.milliseconds, to.milliseconds]
        ).map(Event.init(row:))
    }

    /// The newest event of `stream` with `time < before`.
    public func latest(in stream: RecordStream, before: Date, in db: Database) throws -> Event? {
        try Row.fetchOne(
            db,
            sql: "SELECT * FROM event WHERE type = ? AND time < ? ORDER BY time DESC, seq DESC LIMIT 1",
            arguments: [stream.rawValue, before.milliseconds]
        ).map(Event.init(row:))
    }

    /// The newest intake whose `detail`, as it is stored, holds `text`, and that `isWanted` takes. The rows are read
    /// one at a time from the newest, so the read ends at the one found.
    public func newestIntake(
        holding text: String, in db: Database, where isWanted: (Event) throws -> Bool = { _ in true }
    ) throws -> Event? {
        let escaped = text.replacing(/[\\%_]/) { "\\\($0.output)" }
        let rows = try Row.fetchCursor(
            db,
            sql: "SELECT * FROM event WHERE type = ? AND detail LIKE ? ESCAPE '\\' ORDER BY time DESC, seq DESC",
            arguments: [EventType.intake.rawValue, "%\(escaped)%"]
        )
        while let row = try rows.next() {
            let event = try Event(row: row)
            if try isWanted(event) { return event }
        }
        return nil
    }

    // MARK: Readings

    @discardableResult
    public func insert(_ readings: [ReadingDraft], in db: Database) throws -> [Reading] {
        guard !readings.isEmpty else { return [] }
        let (zone, offset) = zoneNow()
        let statement = try db.cachedStatement(sql: """
            INSERT INTO reading (time, value, kind, mark, zone, zone_offset) VALUES (?, ?, ?, ?, ?, ?)
            """)
        var touched = Touched()
        let written = try readings.map { draft in
            let time = draft.time.milliseconds
            try statement.execute(arguments: [time, draft.value, draft.kind, draft.mark, zone, offset])
            let reading = Reading(
                seq: db.lastInsertedRowID, time: Date(milliseconds: time), value: draft.value, kind: draft.kind,
                mark: draft.mark, zone: zone, zoneOffset: offset
            )
            touched.add(reading.stream, time)
            return reading
        }
        announcer.note(touched, in: db)
        return written
    }

    /// Writes `time` and `value` for the reading with this `seq`; nothing else of a reading can
    /// change. Throws `EventLogError.notFound` when it is not stored.
    public func update(_ reading: Reading, in db: Database) throws {
        guard let stored = try Row.fetchOne(db, sql: "SELECT kind, time FROM reading WHERE seq = ?", arguments: [reading.seq]) else {
            throw EventLogError.notFound
        }
        let storedTime: Int64 = stored["time"]
        let time = reading.time.milliseconds
        try db.execute(sql: "UPDATE reading SET time = ?, value = ? WHERE seq = ?", arguments: [time, reading.value, reading.seq])
        announcer.note([RecordStream(rawValue: stored["kind"])], min(storedTime, time)...max(storedTime, time), in: db)
    }

    /// The readings of `kind`, or of every kind for nil, with `from <= time < to`, oldest first;
    /// same-instant readings in `seq` order.
    public func readings(kind: String?, from: Date, to: Date, in db: Database) throws -> [Reading] {
        let kinds = try kind.map { [$0] } ?? storedKinds(in: db)
        guard !kinds.isEmpty else { return [] }
        return try Row.fetchAll(
            db,
            sql: """
                SELECT * FROM reading WHERE kind IN (\(Self.marks(kinds.count))) AND time >= ? AND time < ?
                ORDER BY time, seq
                """,
            arguments: StatementArguments(kinds) + [from.milliseconds, to.milliseconds]
        ).map(Reading.init(row:))
    }

    /// The reading with that `seq`; nil where none is stored.
    public func reading(_ seq: Int64, in db: Database) throws -> Reading? {
        try Row.fetchOne(db, sql: "SELECT * FROM reading WHERE seq = ?", arguments: [seq]).map(Reading.init(row:))
    }

    /// The newest reading of `kind`, or of any kind for nil, with `time < before`.
    public func latestReading(kind: String?, before: Date, in db: Database) throws -> Reading? {
        let kinds = try kind.map { [$0] } ?? storedKinds(in: db)
        let newest = try kinds.compactMap { kind in
            try Row.fetchOne(
                db,
                sql: "SELECT * FROM reading WHERE kind = ? AND time < ? ORDER BY time DESC, seq DESC LIMIT 1",
                arguments: [kind, before.milliseconds]
            ).map(Reading.init(row:))
        }
        return newest.max { ($0.time, $0.seq) < ($1.time, $1.seq) }
    }

    // MARK: Changes

    /// One `EventChange` for each committed transaction that wrote through this log, to every
    /// subscriber; a rolled-back transaction sends nothing (1.4, 1.5).
    public func changes() -> AsyncStream<EventChange> {
        announcer.subscribe()
    }

    // MARK: Private

    private func zoneNow() -> (name: String, offset: Int) {
        let zone = zone()
        return (zone.identifier, zone.secondsFromGMT(for: .now) / 60)
    }

    private func insert(_ draft: EventDraft, zone: String, offset: Int, in db: Database) throws -> Event {
        let time = draft.time.milliseconds
        let statement = try db.cachedStatement(sql: """
            INSERT INTO event (id, type, time, zone, zone_offset, value, kind, mark, detail)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """)
        try statement.execute(arguments: [
            draft.id.uuidString, draft.type.rawValue, time, zone, offset, draft.value, draft.kind, draft.mark,
            try draft.detail.json,
        ])
        return Event(
            seq: db.lastInsertedRowID, id: draft.id, type: draft.type, time: Date(milliseconds: time), zone: zone,
            zoneOffset: offset, value: draft.value, kind: draft.kind, mark: draft.mark, detail: draft.detail
        )
    }

    private func storedEvent(_ id: UUID, in db: Database) throws -> (stream: RecordStream, time: Int64) {
        guard let row = try Row.fetchOne(db, sql: "SELECT type, time FROM event WHERE id = ?", arguments: [id.uuidString]) else {
            throw EventLogError.notFound
        }
        return (RecordStream(rawValue: row["type"]), row["time"])
    }

    /// Every kind a reading is stored with, found by one index seek per kind. A read of every
    /// kind then names each, so it is answered from `reading_kind_time` and never scans the table.
    func storedKinds(in db: Database) throws -> [String] {
        var kinds: [String] = []
        var next = try String.fetchOne(db, sql: "SELECT min(kind) FROM reading")
        while let kind = next {
            kinds.append(kind)
            next = try String.fetchOne(db, sql: "SELECT min(kind) FROM reading WHERE kind > ?", arguments: [kind])
        }
        return kinds
    }

    static func marks(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }
}

extension Event {
    init(row: Row) throws {
        // Identities are stored as `uuidString` text (records design, Data flow).
        guard let id = UUID(uuidString: row["id"]) else { throw EventLogError.notFound }
        self.init(
            seq: row["seq"], id: id, type: EventType(rawValue: row["type"]), time: Date(milliseconds: row["time"]),
            zone: row["zone"], zoneOffset: row["zone_offset"], value: row["value"], kind: row["kind"], mark: row["mark"],
            detail: try Detail(json: row["detail"])
        )
    }
}

extension Reading {
    init(row: Row) {
        self.init(
            seq: row["seq"], time: Date(milliseconds: row["time"]), value: row["value"], kind: row["kind"],
            mark: row["mark"], zone: row["zone"], zoneOffset: row["zone_offset"]
        )
    }
}

/// The streams and the span of times that writes have touched, in stored milliseconds.
struct Touched {
    private(set) var streams: Set<RecordStream> = []
    private(set) var span: ClosedRange<Int64>?

    mutating func add(_ stream: RecordStream, _ time: Int64) {
        add([stream], time...time)
    }

    mutating func add(_ streams: Set<RecordStream>, _ times: ClosedRange<Int64>) {
        self.streams.formUnion(streams)
        span = span.map { min($0.lowerBound, times.lowerBound)...max($0.upperBound, times.upperBound) } ?? times
    }
}

/// Collects what the open transaction touched and sends it as one `EventChange` when the
/// transaction commits (records design, Event log: Changes).
///
/// The database has one writer at a time, so one pending change is enough.
final class Announcer: Sendable {
    private struct State {
        var pending: Touched?
        var subscribers: [UUID: AsyncStream<EventChange>.Continuation] = [:]
    }

    private let state = Mutex(State())

    func note(_ streams: Set<RecordStream>, _ times: ClosedRange<Int64>, in db: Database) {
        var touched = Touched()
        touched.add(streams, times)
        note(touched, in: db)
    }

    func note(_ touched: Touched, in db: Database) {
        guard let span = touched.span else { return }
        // Outside a transaction there is no commit to wait for, and a failed write could not be
        // taken back.
        precondition(db.isInsideTransaction, "EventLog writes inside a transaction")
        let isFirst = state.withLock { state in
            let isFirst = state.pending == nil
            state.pending = state.pending ?? Touched()
            state.pending?.add(touched.streams, span)
            return isFirst
        }
        guard isFirst else { return }
        db.afterNextTransaction(
            onCommit: { [self] _ in send() },
            onRollback: { [self] _ in state.withLock { $0.pending = nil } }
        )
    }

    func subscribe() -> AsyncStream<EventChange> {
        AsyncStream { continuation in
            let id = UUID()
            state.withLock { $0.subscribers[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.state.withLock { $0.subscribers[id] = nil }
            }
        }
    }

    private func send() {
        let (pending, subscribers) = state.withLock { state in
            defer { state.pending = nil }
            return (state.pending, Array(state.subscribers.values))
        }
        guard let pending, let span = pending.span else { return }
        let change = EventChange(
            streams: pending.streams,
            span: Date(milliseconds: span.lowerBound)...Date(milliseconds: span.upperBound)
        )
        for subscriber in subscribers {
            subscriber.yield(change)
        }
    }
}
