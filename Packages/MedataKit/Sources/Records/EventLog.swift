import Foundation
import GRDB
import Platform
import Synchronization

/// What one committed transaction wrote: the streams it touched and the span of the times it wrote
/// or moved from (1.4).
public struct EventChange: Equatable, Sendable {
    public let streams: Set<RecordStream>
    /// Nil: everything.
    public let span: ClosedRange<Date>?

    init(streams: Set<RecordStream>, span: ClosedRange<Date>?) {
        self.streams = streams
        self.span = span
    }

    /// `times` must not be empty.
    init(streams: Set<RecordStream>, times: [Date]) {
        self.init(streams: streams, span: times.min()! ... times.max()!)
    }

    func widened(by other: EventChange) -> EventChange {
        guard let span, let otherSpan = other.span else {
            return EventChange(streams: streams.union(other.streams), span: nil)
        }
        let widened = min(span.lowerBound, otherSpan.lowerBound) ... max(span.upperBound, otherSpan.upperBound)
        return EventChange(streams: streams.union(other.streams), span: widened)
    }
}

/// Every insert, update and read of an event or a reading (records design, Event log). Each call
/// runs on the `db` of a write or read the caller has open, so a caller that writes several things
/// does so in one transaction (1.5). `MedataApp` creates one and gives it to every writer.
public struct EventLog: Sendable {
    /// The storage every `db` passed in belongs to.
    public let storage: Storage
    private let currentZone: @Sendable () -> TimeZone
    private let announcer = Announcer()

    public init(storage: Storage, zone: @escaping @Sendable () -> TimeZone = { .current }) {
        self.storage = storage
        currentZone = zone
    }

    /// One `EventChange` per committed transaction that wrote through this log; none for one rolled
    /// back (1.4, 1.5).
    public func changes() -> AsyncStream<EventChange> {
        announcer.subscribe()
    }

    // MARK: Events

    /// Stores the draft with its time floored to the millisecond and the device's zone at this
    /// instant (1.3, 1.7).
    @discardableResult
    public func insert(_ draft: EventDraft, in db: Database) throws -> Event {
        let zone = stamp()
        let time = draft.time.milliseconds
        let detail = try Self.encode(draft.detail)
        announcer.add(EventChange(streams: [RecordStream(rawValue: draft.type.rawValue)], times: [Date(milliseconds: time)]), in: db)
        try db.cachedStatement(sql: """
            INSERT INTO event (id, type, time, zone, zone_offset, value, kind, mark, detail)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """).execute(arguments: [
                draft.id.uuidString, draft.type.rawValue, time, zone.name, zone.offset, draft.value, draft.kind, draft.mark, detail,
            ])
        return Event(
            seq: db.lastInsertedRowID, id: draft.id, type: draft.type, time: Date(milliseconds: time), zone: zone.name,
            zoneOffset: zone.offset, value: draft.value, kind: draft.kind, mark: draft.mark, detail: draft.detail
        )
    }

    public func insert(_ drafts: [EventDraft], in db: Database) throws {
        for draft in drafts {
            try insert(draft, in: db)
        }
    }

    /// Writes the event's `time`, `value`, `kind` and `detail` to the stored event with its `id`. The
    /// other fields cannot change (8.2, 1.7). Throws `RecordError.recordNotFound` when no event has
    /// that `id`.
    public func update(_ event: Event, in db: Database) throws {
        let stored = try storedEvent(event.id, in: db)
        let time = event.time.milliseconds
        let detail = try Self.encode(event.detail)
        announcer.add(EventChange(streams: [stored.stream], times: [stored.time, Date(milliseconds: time)]), in: db)
        try db.cachedStatement(sql: "UPDATE event SET time = ?, value = ?, kind = ?, detail = ? WHERE id = ?")
            .execute(arguments: [time, event.value, event.kind, detail, event.id.uuidString])
    }

    /// Announces the event as changed without writing it, for a module that changes what the event's
    /// row shows through its own tables. Throws `RecordError.recordNotFound` when no event has
    /// that `id`.
    public func touch(_ id: UUID, in db: Database) throws {
        let stored = try storedEvent(id, in: db)
        announcer.add(EventChange(streams: [stored.stream], times: [stored.time]), in: db)
    }

    public func event(_ id: UUID, in db: Database) throws -> Event? {
        try Row.fetchOne(db, sql: "SELECT \(Self.eventColumns) FROM event WHERE id = ?", arguments: [id.uuidString])
            .map(Event.init(row:))
    }

    /// The events of `streams` with times in `[from, to)`, oldest first; events at one instant in
    /// `seq` order (9.1).
    public func events(in streams: Set<RecordStream>, from: Date, to: Date, in db: Database) throws -> [Event] {
        guard !streams.isEmpty else { return [] }
        var arguments = StatementArguments(streams.map(\.rawValue))
        arguments += [from.milliseconds, to.milliseconds]
        return try Row.fetchAll(db, sql: """
            SELECT \(Self.eventColumns) FROM event
            WHERE type IN (\(databaseQuestionMarks(count: streams.count))) AND time >= ? AND time < ?
            ORDER BY time, seq
            """, arguments: arguments).map(Event.init(row:))
    }

    /// The newest event of `stream` with a time before `before`.
    public func latest(in stream: RecordStream, before: Date, in db: Database) throws -> Event? {
        try Row.fetchOne(db, sql: """
            SELECT \(Self.eventColumns) FROM event
            WHERE type = ? AND time < ?
            ORDER BY time DESC, seq DESC LIMIT 1
            """, arguments: [stream.rawValue, before.milliseconds]).map(Event.init(row:))
    }

    // MARK: Readings

    /// Stores the drafts in order, each with its time floored to the millisecond and the device's
    /// zone at this instant (1.3, 1.7).
    @discardableResult
    public func insert(_ drafts: [ReadingDraft], in db: Database) throws -> [Reading] {
        guard !drafts.isEmpty else { return [] }
        let zone = stamp()
        let times = drafts.map(\.time.milliseconds)
        let streams = Set(drafts.map { RecordStream(rawValue: $0.kind) })
        announcer.add(EventChange(streams: streams, times: times.map(Date.init(milliseconds:))), in: db)
        let statement = try db.cachedStatement(sql: """
            INSERT INTO reading (time, value, kind, mark, zone, zone_offset) VALUES (?, ?, ?, ?, ?, ?)
            """)
        return try zip(drafts, times).map { draft, time in
            try statement.execute(arguments: [time, draft.value, draft.kind, draft.mark, zone.name, zone.offset])
            return Reading(
                seq: db.lastInsertedRowID, time: Date(milliseconds: time), value: draft.value, kind: draft.kind, mark: draft.mark,
                zone: zone.name, zoneOffset: zone.offset
            )
        }
    }

    /// Writes the reading's `time` and `value` to the stored reading with its `seq`. Throws
    /// `RecordError.recordNotFound` when no reading has that `seq`.
    public func update(_ reading: Reading, in db: Database) throws {
        guard let stored = try Row.fetchOne(db, sql: "SELECT kind, time FROM reading WHERE seq = ?", arguments: [reading.seq]) else {
            throw RecordError.recordNotFound(databaseTableName: "reading", key: ["seq": reading.seq.databaseValue])
        }
        let time = reading.time.milliseconds
        let times = [Date(milliseconds: stored["time"]), Date(milliseconds: time)]
        announcer.add(EventChange(streams: [RecordStream(rawValue: stored["kind"])], times: times), in: db)
        try db.cachedStatement(sql: "UPDATE reading SET time = ?, value = ? WHERE seq = ?")
            .execute(arguments: [time, reading.value, reading.seq])
    }

    /// The readings of `kind`, or of every kind when nil, with times in `[from, to)`, oldest first;
    /// readings at one instant in `seq` order (9.1).
    public func readings(kind: String?, from: Date, to: Date, in db: Database) throws -> [Reading] {
        let filter = Self.kindFilter(kind)
        return try Row.fetchAll(db, sql: """
            SELECT \(Self.readingColumns) FROM reading
            WHERE time >= ? AND time < ?\(filter.sql)
            ORDER BY time, seq
            """, arguments: [from.milliseconds, to.milliseconds] + filter.arguments).map(Reading.init(row:))
    }

    /// The newest reading of `kind`, or of every kind when nil, with a time before `before`.
    public func latestReading(kind: String?, before: Date, in db: Database) throws -> Reading? {
        let filter = Self.kindFilter(kind)
        return try Row.fetchOne(db, sql: """
            SELECT \(Self.readingColumns) FROM reading
            WHERE time < ?\(filter.sql)
            ORDER BY time DESC, seq DESC LIMIT 1
            """, arguments: [before.milliseconds] + filter.arguments).map(Reading.init(row:))
    }

    // MARK: Internals

    /// Adds `change` to what the open transaction announces when it commits. Called before the
    /// write it describes.
    func announce(_ change: EventChange, in db: Database) {
        announcer.add(change, in: db)
    }

    static let eventColumns = "seq, id, type, time, zone, zone_offset, value, kind, mark, detail"
    static let readingColumns = "seq, time, value, kind, mark, zone, zone_offset"

    /// The device's zone, by name and by its offset at this instant in minutes east of UTC (1.7).
    private func stamp() -> (name: String, offset: Int) {
        let zone = currentZone()
        return (zone.identifier, zone.secondsFromGMT(for: Date()) / 60)
    }

    private func storedEvent(_ id: UUID, in db: Database) throws -> (stream: RecordStream, time: Date) {
        guard let row = try Row.fetchOne(db, sql: "SELECT type, time FROM event WHERE id = ?", arguments: [id.uuidString]) else {
            throw RecordError.recordNotFound(databaseTableName: "event", key: ["id": id.uuidString.databaseValue])
        }
        return (RecordStream(rawValue: row["type"]), Date(milliseconds: row["time"]))
    }

    /// The clause for an optional kind, written out rather than as `? IS NULL OR kind = ?` so that
    /// `reading_kind_time` serves it.
    private static func kindFilter(_ kind: String?) -> (sql: String, arguments: StatementArguments) {
        guard let kind else { return ("", []) }
        return (" AND kind = ?", [kind])
    }

    static func encode(_ detail: Detail) throws -> String? {
        guard !detail.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(detail), as: UTF8.self)
    }

    static func decode(_ detail: String?) throws -> Detail {
        guard let detail else { return [:] }
        return try JSONDecoder().decode(Detail.self, from: Data(detail.utf8))
    }
}

extension Event {
    init(row: Row) throws {
        let id: String = row["id"]
        guard let uuid = UUID(uuidString: id) else {
            throw DatabaseError(resultCode: .SQLITE_MISMATCH, message: "event.id is not a UUID: \(id)")
        }
        self.init(
            seq: row["seq"], id: uuid, type: EventType(rawValue: row["type"]), time: Date(milliseconds: row["time"]),
            zone: row["zone"], zoneOffset: row["zone_offset"], value: row["value"], kind: row["kind"], mark: row["mark"],
            detail: try EventLog.decode(row["detail"])
        )
    }
}

extension Reading {
    init(row: Row) {
        self.init(
            seq: row["seq"], time: Date(milliseconds: row["time"]), value: row["value"], kind: row["kind"], mark: row["mark"],
            zone: row["zone"], zoneOffset: row["zone_offset"]
        )
    }
}

/// Keeps one pending `EventChange` while a write transaction is open, widened by each write, and
/// sends it to every subscriber when the transaction commits; a rollback drops it (1.4, 1.5). A
/// `DatabasePool` has one writer, so one transaction is open at a time.
private final class Announcer: Sendable {
    private struct State {
        var pending: EventChange?
        var subscribers: [UUID: AsyncStream<EventChange>.Continuation] = [:]
    }

    private let state = Mutex(State())

    func subscribe() -> AsyncStream<EventChange> {
        let (stream, continuation) = AsyncStream<EventChange>.makeStream()
        let key = UUID()
        state.withLock { $0.subscribers[key] = continuation }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.subscribers.removeValue(forKey: key) }
        }
        return stream
    }

    /// Called before the write it describes, so that a statement outside an explicit transaction,
    /// which commits as it runs, is the transaction the handlers follow.
    func add(_ change: EventChange, in db: Database) {
        let isFirst = state.withLock { state in
            guard let pending = state.pending else {
                state.pending = change
                return true
            }
            state.pending = pending.widened(by: change)
            return false
        }
        guard isFirst else { return }
        db.afterNextTransaction(onCommit: { _ in self.send() }, onRollback: { _ in self.drop() })
    }

    private func send() {
        let (change, subscribers) = state.withLock { state in
            defer { state.pending = nil }
            return (state.pending, Array(state.subscribers.values))
        }
        guard let change else { return }
        for subscriber in subscribers {
            subscriber.yield(change)
        }
    }

    private func drop() {
        state.withLock { $0.pending = nil }
    }
}
