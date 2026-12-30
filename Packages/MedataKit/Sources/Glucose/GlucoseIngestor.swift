import Foundation
import GRDB
import LibreLinkUp
import Platform
import Records
import WidgetShared

/// One reading as a source hands it over.
public struct IncomingReading: Sendable {
    public let point: GlucosePoint
    /// Apple Health only: the sample the reading was read from (2.5).
    public let healthSampleID: UUID?

    public init(point: GlucosePoint, healthSampleID: UUID? = nil) {
        self.point = point
        self.healthSampleID = healthSampleID
    }
}

/// An app or device that writes glucose samples to Apple Health (4.5).
public struct HealthWriter: Sendable, Equatable {
    public let bundleID: String
    public let name: String
    /// What its readings are stored as when it is first seen.
    public let provenance: Provenance

    public init(bundleID: String, name: String, provenance: Provenance) {
        self.bundleID = bundleID
        self.name = name
        self.provenance = provenance
    }
}

/// What one read of a source produced. A source writes nothing itself (glucose design, Data flow).
public struct Delivery: Sendable {
    public let source: SourceID
    public let readings: [IncomingReading]
    /// Apple Health only: the anchor that follows this batch.
    public let healthAnchor: Data?
    public let healthWriters: [HealthWriter]

    public init(source: SourceID, readings: [IncomingReading], healthAnchor: Data? = nil, healthWriters: [HealthWriter] = []) {
        self.source = source
        self.readings = readings
        self.healthAnchor = healthAnchor
        self.healthWriters = healthWriters
    }
}

/// What became of a delivery's readings: stored, refused because already held, and how many
/// stored readings a refusal newly marked disputed. Readings dropped under 7.1 are in none.
public struct IngestResult: Sendable, Equatable {
    public let stored, refused, disputed: Int
}

public enum IngestError: Error, Equatable {
    /// A reading's value or time is not one a reading can have (3.3).
    case unrecognised
}

/// The one writer of readings other than hand entry (glucose design, Ingestion). It only inserts
/// readings and marks a stored one disputed; it changes and deletes none (1.4), and keeps nothing
/// about a reading it refused.
public struct GlucoseIngestor: Sendable {
    private let storage: Storage
    private let eventLog: EventLog
    private let log: Log

    /// `eventLog` is the app's one `EventLog`, so every stored reading is announced.
    public init(storage: Storage, eventLog: EventLog, log: Log = Log(category: "glucose")) {
        self.storage = storage
        self.eventLog = eventLog
        self.log = log
    }

    /// Stores a delivery in one transaction: whole, or on a throw not at all, and with it what the
    /// source remembers (the health anchor, the exemption).
    @discardableResult
    public func ingest(_ delivery: Delivery) throws -> IngestResult {
        let start = ContinuousClock.now
        let result = try storage.database.write { db in try ingest(delivery, in: db) }
        log.info(GlucoseLog.ingest(
            source: delivery.source.rawValue, stored: result.stored, refused: result.refused, disputed: result.disputed,
            duration: ContinuousClock.now - start
        ))
        return result
    }

    /// Exempts the next LibreLinkUp or sensor delivery from the rule of deleted readings: set when
    /// the user connects LibreLinkUp, pairs a sensor or changes the `cgm` connection (7.2).
    public func exemptNextDelivery() throws {
        try storage.database.write { db in try GlucoseState.exemptNextDelivery(db) }
    }

    /// Called in the transaction of every deletion, before it: LibreLinkUp and the sensor store
    /// nothing timed at or before the latest `cgm` reading deleted, so none comes back (7.1).
    public static func noteDeletion(of scope: DeletionScope, log: EventLog, in db: Database) throws {
        guard let latest = try log.latest(of: .cgm, in: scope, in: db).map(GlucoseRules.milliseconds(of:)) else { return }
        try db.execute(
            sql: "UPDATE glucose_state SET cgm_delivered_through = max(coalesce(cgm_delivered_through, ?), ?) WHERE id = 1",
            arguments: [latest, latest]
        )
    }

    /// The `cgm` points the app does not hold and would store: those later than the latest
    /// deletion whose minute holds no reading (2.1, 7.1).
    public func missing(from points: [GlucosePoint]) throws -> [GlucosePoint] {
        try storage.database.read { db in
            let through = try GlucoseState.read(db).cgmDeletedThrough
            return try points.filter { point in
                if let through, GlucoseRules.milliseconds(of: point.time) <= through { return false }
                return try storedCgm(inMinuteOf: point.time, in: db) == nil
            }
        }
    }

    // MARK: What Apple Health remembers (4.2, 4.5)

    /// The anchor stored with the last Apple Health delivery; nil before the first, and after `clearHealthAnchor`.
    public func healthAnchor() throws -> Data? {
        try storage.database.read { db in try GlucoseState.read(db).healthAnchor }
    }

    /// Forgets the anchor, so the next Apple Health read is a first read (4.6).
    public func clearHealthAnchor() throws {
        try storage.database.write { db in try db.execute(sql: "UPDATE glucose_state SET health_anchor = NULL WHERE id = 1") }
    }

    /// Every app or device whose Apple Health samples have been read, by name (4.5).
    public func healthWriters() throws -> [HealthWriter] {
        try storage.database.read { db in
            try Row.fetchAll(db, sql: "SELECT bundle_id, name, provenance FROM glucose_health_writer ORDER BY name, bundle_id").map { row in
                HealthWriter(bundleID: row["bundle_id"], name: row["name"], provenance: Provenance(rawValue: row["provenance"]) ?? .cgm)
            }
        }
    }

    /// What a writer's samples are stored as from now on. Stored readings stay as they are (4.5).
    public func setProvenance(_ provenance: Provenance, ofHealthWriter bundleID: String) throws {
        try storage.database.write { db in
            try db.execute(sql: "UPDATE glucose_health_writer SET provenance = ? WHERE bundle_id = ?", arguments: [provenance.rawValue, bundleID])
        }
    }

    private func ingest(_ delivery: Delivery, in db: Database) throws -> IngestResult {
        // 1. One reading that cannot be a reading fails the delivery (3.3).
        guard delivery.readings.allSatisfy({ Self.isValid($0.point) }) else { throw IngestError.unrecognised }

        // 2. LibreLinkUp and the sensor store nothing at or before the latest deletion, so a reading
        //    the user deleted does not come back (7.1); the delivery after a connection is exempt (7.2).
        let heldToDeletions = (delivery.source == .libreLinkUp || delivery.source == .sensor) && !delivery.readings.isEmpty
        var readings = delivery.readings
        if heldToDeletions {
            let state = try GlucoseState.read(db)
            if !state.exemptNextDelivery, let through = state.cgmDeletedThrough {
                readings.removeAll { GlucoseRules.milliseconds(of: $0.point.time) <= through }
            }
        }

        // 3, 4. Oldest first; readings of one time stay in the order they arrived.
        let ordered = readings.enumerated().sorted { ($0.element.point.time, $0.offset) < ($1.element.point.time, $1.offset) }
        var (stored, refused, disputed) = (0, 0, 0)
        for (_, reading) in ordered {
            switch reading.point.provenance {
            case .cgm:
                if let held = try storedCgm(inMinuteOf: reading.point.time, in: db) {
                    refused += 1
                    if abs(GlucoseRules.tenths(held.value) - GlucoseRules.tenths(reading.point.mmol)) > 3 {
                        disputed += try markDisputed(held.seq, in: db) ? 1 : 0
                    }
                } else {
                    try insert(reading.point, from: delivery.source, in: db)
                    stored += 1
                }
            case .bgl:
                // A `bgl` reading is stored at its own time and never matched against `cgm` (2.4);
                // one from Apple Health is stored once per sample (2.5).
                let sample = delivery.source == .appleHealth ? reading.healthSampleID?.uuidString : nil
                if let sample, try Bool.fetchOne(db, sql: "SELECT 1 FROM glucose_reading WHERE health_sample_id = ?", arguments: [sample]) != nil {
                    refused += 1
                    continue
                }
                let seq = try insert(reading.point, from: delivery.source, in: db)
                if let sample {
                    try db.execute(sql: "INSERT INTO glucose_reading (reading_seq, health_sample_id) VALUES (?, ?)", arguments: [seq, sample])
                }
                stored += 1
            }
        }

        // 5. The exemption is for one delivery (7.2).
        if heldToDeletions {
            try db.execute(sql: "UPDATE glucose_state SET exempt_next_delivery = 0 WHERE id = 1")
        }

        // 6. The anchor moves only with the readings it follows (4.2). A writer already listed
        //    keeps the provenance the user set (4.5).
        if delivery.source == .appleHealth {
            if let anchor = delivery.healthAnchor {
                try db.execute(sql: "UPDATE glucose_state SET health_anchor = ? WHERE id = 1", arguments: [anchor])
            }
            for writer in delivery.healthWriters {
                try db.execute(
                    sql: """
                        INSERT INTO glucose_health_writer (bundle_id, name, provenance) VALUES (?, ?, ?)
                        ON CONFLICT (bundle_id) DO UPDATE SET name = excluded.name
                        """,
                    arguments: [writer.bundleID, writer.name, writer.provenance.rawValue]
                )
            }
        }
        return IngestResult(stored: stored, refused: refused, disputed: disputed)
    }

    /// Finite, above 0, and at a time a stored reading can have.
    private static func isValid(_ point: GlucosePoint) -> Bool {
        let seconds = point.time.timeIntervalSince1970
        return point.mmol.isFinite && point.mmol > 0 && seconds.isFinite && abs(seconds) < 1e11
    }

    /// The stored `cgm` reading whose minute is that of `time` (2.1). The minute is worked out
    /// here and stored nowhere; the readings of the two minutes either side are read from
    /// `reading_kind_time`.
    private func storedCgm(inMinuteOf time: Date, in db: Database) throws -> Reading? {
        let minute = GlucoseRules.minute(of: time)
        return try eventLog.readings(kind: Provenance.cgm.rawValue, from: time - 120, to: time + 120, in: db)
            .first { GlucoseRules.minute(of: $0.time) == minute }
    }

    @discardableResult
    private func insert(_ point: GlucosePoint, from source: SourceID, in db: Database) throws -> Int64 {
        let draft = ReadingDraft(time: point.time, value: point.mmol, kind: point.provenance.rawValue, mark: source.rawValue)
        return try eventLog.insert([draft], in: db)[0].seq
    }

    /// Marks a stored reading disputed (2.3). False when it already was.
    private func markDisputed(_ seq: Int64, in db: Database) throws -> Bool {
        try db.execute(
            sql: """
                INSERT INTO glucose_reading (reading_seq, disputed) VALUES (?, 1)
                ON CONFLICT (reading_seq) DO UPDATE SET disputed = 1 WHERE disputed = 0
                """,
            arguments: [seq]
        )
        return db.changesCount > 0
    }
}
