// Dosing: the suggested dose, the insulin settings, scheduled doses and lows. Depends on Platform and Records (dosing design).
import GRDB

/// Dosing's tables (dosing design, Data Models). They hold only what belongs to a record, and each
/// names its owner with a cascading foreign key, so a deletion needs no call into this module.
public enum DosingSchema {
    /// - `insulin_schedule_link`: the schedule and due time a dose was logged against (11.5). It
    ///   goes with its dose and outlives its schedule.
    /// - `dose_snapshot`: the calculation a bolus was saved from, written once (9.1, 9.4).
    /// - `dose_snapshot_name`: one row for each event a snapshot names. Deleting that event removes
    ///   the row, and the trigger then removes the snapshot whole (13.4).
    /// - `low_dismissal`: one row for each `noeat` choice, on the low's first reading (15.4).
    public static func create(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE insulin_schedule_link (
                event_id    TEXT    PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
                schedule_id TEXT    NOT NULL,
                due         INTEGER NOT NULL
            );

            CREATE TABLE dose_snapshot (
                event_id        TEXT    PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
                reading_seq     INTEGER REFERENCES reading(seq) ON DELETE CASCADE,
                rule_version    INTEGER NOT NULL,
                reference_time  INTEGER NOT NULL,
                suggested_units INTEGER NOT NULL,
                working         TEXT    NOT NULL
            );
            CREATE INDEX dose_snapshot_reading ON dose_snapshot(reading_seq);

            CREATE TABLE dose_snapshot_name (
                snapshot_id TEXT NOT NULL REFERENCES dose_snapshot(event_id) ON DELETE CASCADE,
                event_id    TEXT NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                PRIMARY KEY (snapshot_id, event_id)
            ) WITHOUT ROWID;
            CREATE INDEX dose_snapshot_name_event ON dose_snapshot_name(event_id);
            CREATE TRIGGER dose_snapshot_named_deleted AFTER DELETE ON dose_snapshot_name
            BEGIN
                DELETE FROM dose_snapshot WHERE event_id = OLD.snapshot_id;
            END;

            CREATE TABLE low_dismissal (
                reading_seq INTEGER PRIMARY KEY REFERENCES reading(seq) ON DELETE CASCADE,
                time        INTEGER NOT NULL
            );
            """)
    }
}
