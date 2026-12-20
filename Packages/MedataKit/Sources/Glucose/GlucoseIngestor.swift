import Foundation
import GRDB
import Platform
import Records
import WidgetShared

/// One reading as a source hands it over.
public struct IncomingReading: Sendable {
    public let point: GlucosePoint
    /// The Apple Health sample it came from; nil from any other source.
    public let healthSampleID: UUID?

    public init(point: GlucosePoint, healthSampleID: UUID? = nil) {
        self.point = point
        self.healthSampleID = healthSampleID
    }
}

/// An app or device that has written a glucose sample to Apple Health (glucose 4.5).
public struct HealthWriter: Sendable, Equatable {
    public let bundleID: String
    public let name: String
    /// The provenance its samples are read as; `cgm` when first seen.
    public let provenance: Provenance

    public init(bundleID: String, name: String, provenance: Provenance) {
        self.bundleID = bundleID
        self.name = name
        self.provenance = provenance
    }
}

/// What one read of one source delivers, stored whole or not at all.
public struct Delivery: Sendable {
    public let source: SourceID
    public let readings: [IncomingReading]
    /// Apple Health only: the anchor that follows this batch.
    public let healthAnchor: Data?
    /// Apple Health only.
    public let healthWriters: [HealthWriter]

    public init(source: SourceID, readings: [IncomingReading], healthAnchor: Data? = nil, healthWriters: [HealthWriter] = []) {
        self.source = source
        self.readings = readings
        self.healthAnchor = healthAnchor
        self.healthWriters = healthWriters
    }
}

public struct IngestResult: Sendable, Equatable {
    public let stored: Int
    /// Readings not stored because the minute or the Apple Health sample already held one (2.2,
    /// 2.5). Readings dropped under 7.1 are not counted.
    public let refused: Int
    /// Refused readings more than 0.3 mmol/L from the stored one (2.3).
    public let disputed: Int

    public init(stored: Int, refused: Int, disputed: Int) {
        self.stored = stored
        self.refused = refused
        self.disputed = disputed
    }
}

/// The one writer of readings other than hand entry (glucose design, Ingestion). It only inserts
/// readings and marks a stored one disputed; it has no update or delete of a reading (1.4).
public struct GlucoseIngestor: Sendable {
    private let storage: Storage
    private let eventLog: EventLog
    private let log: Log

    /// `eventLog` is the app's one `EventLog`, so a stored reading is announced as any write is.
    public init(storage: Storage, eventLog: EventLog, log: Log = Log(category: "glucose")) {
        self.storage = storage
        self.eventLog = eventLog
        self.log = log
    }

    /// Stores `delivery` in one write transaction: any throw rolls all of it back, so nothing a
    /// source remembers (the health anchor, the delivered-through time) moves without the readings.
    /// Throws `SourceFailure.unrecognised`, storing nothing, when one reading is not a glucose value
    /// at a valid time (3.3). Logs the source and duration, then each count on its own line, as
    /// a log line holds one count.
    @discardableResult
    public func ingest(_ delivery: Delivery) throws -> IngestResult {
        // Step 1.
        guard delivery.readings.allSatisfy(Self.isRecognised) else {
            log.error("delivery_unrecognised", .code(delivery.source.rawValue))
            throw SourceFailure.unrecognised
        }
        let start = ContinuousClock.now
        let result = try storage.database.write { db in try ingest(delivery, in: db) }
        let source = LogField.code(delivery.source.rawValue)
        log.info("ingest", source, .ms(since: start))
        log.info("ingest_stored", source, .count(result.stored))
        log.info("ingest_refused", source, .count(result.refused))
        log.info("ingest_disputed", source, .count(result.disputed))
        return result
    }

    /// Exempts the next delivery from LibreLinkUp or the sensor from the delivered-through time
    /// (7.2). Called when the user connects LibreLinkUp, pairs a sensor or changes the `cgm`
    /// connection.
    public func exemptNextDelivery() throws {
        try storage.database.write { db in
            try db.execute(sql: "UPDATE glucose_state SET exempt_next_delivery = 1 WHERE id = 1")
        }
    }

    /// The latest reading time LibreLinkUp or the sensor has delivered (7.1); nil before any.
    public func deliveredThrough() throws -> Date? {
        try storage.database.read { db in
            try Int64.fetchOne(db, sql: "SELECT cgm_delivered_through FROM glucose_state WHERE id = 1").map(Date.init(milliseconds:))
        }
    }

    // MARK: Apple Health

    /// The anchor stored with the last Apple Health delivery; nil before the first read.
    public func healthAnchor() throws -> Data? {
        try storage.database.read { try Data.fetchOne($0, sql: "SELECT health_anchor FROM glucose_state WHERE id = 1") }
    }

    /// Clears the Apple Health anchor, so the next read is a first read (4.1, 4.6).
    public func clearHealthAnchor() throws {
        try storage.database.write { try $0.execute(sql: "UPDATE glucose_state SET health_anchor = NULL WHERE id = 1") }
    }

    /// Every app or device that has written a sample read, with the provenance its samples are
    /// read as (4.5).
    public func healthWriters() throws -> [HealthWriter] {
        try storage.database.read { db in
            try Row.fetchAll(db, sql: "SELECT bundle_id, name, provenance FROM glucose_health_writer ORDER BY name").compactMap { row in
                Provenance(rawValue: row["provenance"]).map { HealthWriter(bundleID: row["bundle_id"], name: row["name"], provenance: $0) }
            }
        }
    }

    /// Sets the provenance one writer's samples are read as from now on; only its row changes,
    /// and stored readings stay as they are (4.5).
    public func setHealthWriter(_ bundleID: String, provenance: Provenance) throws {
        try storage.database.write { db in
            try db.execute(sql: "UPDATE glucose_health_writer SET provenance = ? WHERE bundle_id = ?", arguments: [provenance.rawValue, bundleID])
        }
    }

    // MARK: Steps

    private static func isRecognised(_ reading: IncomingReading) -> Bool {
        reading.point.mmol.isFinite && reading.point.mmol > 0 && reading.point.time.timeIntervalSince1970.isFinite
    }

    /// Steps 2 to 6 of the design, inside the caller's transaction.
    private func ingest(_ delivery: Delivery, in db: Database) throws -> IngestResult {
        let state = try Row.fetchOne(db, sql: "SELECT cgm_delivered_through, exempt_next_delivery FROM glucose_state WHERE id = 1")
        let deliveredThrough: Int64? = state?["cgm_delivered_through"]
        let exempt: Bool = state?["exempt_next_delivery"] ?? false
        let extendsForward = delivery.source == .libreLinkUp || delivery.source == .sensor

        // Step 2: LibreLinkUp and the sensor only extend the history forward (7.1).
        var readings = delivery.readings
        if extendsForward, !exempt, let deliveredThrough {
            readings.removeAll { $0.point.time.milliseconds <= deliveredThrough }
        }

        // Steps 3 and 4, oldest first, so of two readings for one minute the earlier is kept.
        var stored = 0
        var refused = 0
        var disputed = 0
        for reading in readings.sorted(by: { $0.point.time < $1.point.time }) {
            switch reading.point.provenance {
            case .cgm:
                if let existing = try storedCgm(minuteOf: reading.point.time, in: db) {
                    refused += 1
                    if abs(Self.tenths(existing.value) - Self.tenths(reading.point.mmol)) > 3 {
                        disputed += 1
                        try db.execute(
                            sql: """
                                INSERT INTO glucose_reading (reading_seq, disputed) VALUES (?, 1)
                                ON CONFLICT (reading_seq) DO UPDATE SET disputed = 1
                                """,
                            arguments: [existing.seq]
                        )
                    }
                } else {
                    try insert(reading.point, from: delivery.source, in: db)
                    stored += 1
                }
            case .bgl:
                // Never compared with `cgm` readings; an Apple Health sample is stored once (2.4, 2.5).
                if let sample = reading.healthSampleID {
                    let held = try Bool.fetchOne(
                        db, sql: "SELECT EXISTS (SELECT 1 FROM glucose_reading WHERE health_sample_id = ?)", arguments: [sample.uuidString]
                    ) ?? false
                    if held {
                        refused += 1
                        continue
                    }
                    let seq = try insert(reading.point, from: delivery.source, in: db)
                    try db.execute(
                        sql: "INSERT INTO glucose_reading (reading_seq, health_sample_id) VALUES (?, ?)", arguments: [seq, sample.uuidString]
                    )
                } else {
                    try insert(reading.point, from: delivery.source, in: db)
                }
                stored += 1
            }
        }

        // Step 5: the latest time in the delivery as it arrived, dropped and refused readings
        // included. A delivery with no reading leaves the exemption for the next.
        if extendsForward, let latest = delivery.readings.map(\.point.time.milliseconds).max() {
            try db.execute(
                sql: "UPDATE glucose_state SET cgm_delivered_through = ?, exempt_next_delivery = 0 WHERE id = 1",
                arguments: [max(deliveredThrough ?? latest, latest)]
            )
        }

        // Step 6. A writer already listed keeps the provenance the user set (4.5).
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

    /// The stored `cgm` reading of the same minute as `time`, read from `reading_kind_time` over
    /// the two minutes either side (2.1). A reading's minute is stored nowhere.
    private func storedCgm(minuteOf time: Date, in db: Database) throws -> Reading? {
        let minute = GlucoseRules.minute(of: time)
        return try eventLog.readings(
            kind: Provenance.cgm.rawValue, from: time.addingTimeInterval(-120), to: time.addingTimeInterval(120), in: db
        ).first { GlucoseRules.minute(of: $0.time) == minute }
    }

    @discardableResult
    private func insert(_ point: GlucosePoint, from source: SourceID, in db: Database) throws -> Int64 {
        let draft = ReadingDraft(time: point.time, value: point.mmol, kind: point.provenance.rawValue, mark: source.rawValue)
        // One draft per call, so a later reading of the delivery meets this one as stored.
        return try eventLog.insert([draft], in: db)[0].seq
    }

    /// Values compare in whole tenths, so 5.4 against 5.1 is 3 tenths, not 0.30000000000000071.
    private static func tenths(_ mmol: Double) -> Int {
        Int((mmol * 10).rounded())
    }
}
