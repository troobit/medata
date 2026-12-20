import GRDB

/// Glucose's tables (glucose design, Data Models). The readings themselves are Records' `reading`
/// rows; these hold only what glucose adds.
public enum GlucoseSchema {
    /// - `glucose_reading`: a row only for a `bgl` reading from Apple Health, or a reading marked
    ///   disputed, so most sensor readings have none. It goes with its reading (7.4).
    /// - `glucose_state`: one row, `id` 1. It describes the sources, not any reading.
    /// - `glucose_health_writer`: each app or device that has written a sample read (4.5).
    public static func create(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE glucose_reading (
                reading_seq      INTEGER PRIMARY KEY REFERENCES reading(seq) ON DELETE CASCADE,
                health_sample_id TEXT,
                disputed         INTEGER NOT NULL DEFAULT 0
            );
            CREATE UNIQUE INDEX glucose_reading_health_sample ON glucose_reading (health_sample_id)
                WHERE health_sample_id IS NOT NULL;

            CREATE TABLE glucose_state (
                id                    INTEGER PRIMARY KEY,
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
