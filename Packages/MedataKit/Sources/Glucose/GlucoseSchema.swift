import Foundation
import GRDB

/// Glucose's tables (glucose design, Data Models).
public enum GlucoseSchema {
    /// - `glucose_reading`: a row only for a `bgl` reading that came from Apple Health, or a
    ///   reading marked disputed, so the sensor's readings have none. It goes with its reading (7.4).
    /// - `glucose_state`: one row, about the sources and not about any reading.
    /// - `glucose_health_writer`: the apps and devices whose Apple Health samples have been read (4.5).
    public static func schema(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE glucose_reading (
                reading_seq      INTEGER PRIMARY KEY REFERENCES reading(seq) ON DELETE CASCADE,
                health_sample_id TEXT,
                disputed         INTEGER NOT NULL DEFAULT 0
            );
            CREATE UNIQUE INDEX glucose_reading_health_sample ON glucose_reading (health_sample_id)
                WHERE health_sample_id IS NOT NULL;

            CREATE TABLE glucose_state (
                id                    INTEGER PRIMARY KEY CHECK (id = 1),
                cgm_delivered_through INTEGER,
                exempt_next_delivery  INTEGER NOT NULL DEFAULT 0,
                health_anchor         BLOB
            );
            INSERT INTO glucose_state (id) VALUES (1);

            CREATE TABLE glucose_health_writer (
                bundle_id  TEXT PRIMARY KEY,
                name       TEXT NOT NULL,
                provenance TEXT NOT NULL
            );
            """)
    }
}

/// The one row of `glucose_state`: what the sources remember between deliveries.
struct GlucoseState: Equatable, Sendable {
    /// The latest time of a `cgm` reading the user has deleted, in stored milliseconds (7.1). Its
    /// column is `cgm_delivered_through`: renaming a column erases the records of a phone.
    var cgmDeletedThrough: Int64?
    /// Set when the user connects LibreLinkUp, pairs a sensor or changes the `cgm` connection;
    /// the next delivery from either is then stored whatever its times (7.2).
    var exemptNextDelivery: Bool
    /// Apple Health's anchor: the next read returns what was added after it (4.2).
    var healthAnchor: Data?

    static func read(_ db: Database) throws -> GlucoseState {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM glucose_state WHERE id = 1") else {
            return GlucoseState(cgmDeletedThrough: nil, exemptNextDelivery: false, healthAnchor: nil)
        }
        return GlucoseState(
            cgmDeletedThrough: row["cgm_delivered_through"], exemptNextDelivery: row["exempt_next_delivery"],
            healthAnchor: row["health_anchor"]
        )
    }

    static func exemptNextDelivery(_ db: Database) throws {
        try db.execute(sql: "UPDATE glucose_state SET exempt_next_delivery = 1 WHERE id = 1")
    }

    /// How many stored readings are marked disputed (2.3).
    static func disputedCount(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT count(*) FROM glucose_reading WHERE disputed = 1") ?? 0
    }
}
