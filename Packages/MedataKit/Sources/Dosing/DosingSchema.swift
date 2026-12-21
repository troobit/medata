// Dosing: the dose calculation with its settings, scheduled doses and tables. Depends on Platform
// and Records (dosing design, Module).
import GRDB

/// Dosing's tables (dosing design, Data Models). Each holds only what belongs to a record and
/// names it with a cascading foreign key, so a deletion needs no call into this module (13.1, 13.4).
public enum DosingSchema {
    /// - `insulin_schedule_link`: the schedule and due time kept beside an insulin event (11.5).
    ///   `schedule_id` is not a foreign key, so the row outlives its schedule (13.3).
    /// - `dose_snapshot`: the working a bolus was saved from, as JSON, written once (9.1, 9.4).
    /// - `dose_snapshot_name`: one row per record a snapshot holds the identity of. Deleting one
    ///   removes the row by cascade, and the trigger then removes the snapshot whole (13.4).
    /// - `low_dismissal`: one `noeat` choice, keyed by the low's first reading (15.4).
    ///
    /// Instants are whole milliseconds in UTC and identities are UUID text.
    public static func create(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE insulin_schedule_link (
                event_id    TEXT PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
                schedule_id TEXT NOT NULL,
                due         INTEGER NOT NULL
            );

            CREATE TABLE dose_snapshot (
                event_id        TEXT PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
                reading_seq     INTEGER REFERENCES reading(seq) ON DELETE CASCADE,
                rule_version    INTEGER NOT NULL,
                reference_time  INTEGER NOT NULL,
                suggested_units INTEGER NOT NULL,
                working         TEXT NOT NULL
            );
            CREATE INDEX dose_snapshot_reading ON dose_snapshot(reading_seq);

            CREATE TABLE dose_snapshot_name (
                snapshot_id TEXT NOT NULL REFERENCES dose_snapshot(event_id) ON DELETE CASCADE,
                event_id    TEXT NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                PRIMARY KEY (snapshot_id, event_id)
            ) WITHOUT ROWID;
            CREATE INDEX dose_snapshot_name_event ON dose_snapshot_name(event_id);

            CREATE TRIGGER dose_snapshot_named_deleted AFTER DELETE ON dose_snapshot_name
            BEGIN DELETE FROM dose_snapshot WHERE event_id = OLD.snapshot_id; END;

            CREATE TABLE low_dismissal (
                reading_seq INTEGER PRIMARY KEY REFERENCES reading(seq) ON DELETE CASCADE,
                time        INTEGER NOT NULL
            );
            """)
    }
}
