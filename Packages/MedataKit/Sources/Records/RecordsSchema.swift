// Records: the event log and hand-entered records. May depend on Platform and GRDB.
import GRDB

/// The `event` and `reading` tables and their indices (records design, Data Models). `type`,
/// `kind` and `mark` are text with no `CHECK`, so a build that adds an event type creates the same
/// schema and opens the stored database untouched (1.2).
public enum RecordsSchema {
    public static func create(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE event (
                seq         INTEGER PRIMARY KEY AUTOINCREMENT, -- insertion order; never reused
                id          TEXT    NOT NULL UNIQUE,           -- UUID text; the target of other modules' foreign keys
                type        TEXT    NOT NULL,                  -- meal | intake | insulin | activity
                time        INTEGER NOT NULL,                  -- milliseconds since 1970-01-01 UTC
                zone        TEXT    NOT NULL,                  -- IANA name at the write, e.g. Europe/Dublin
                zone_offset INTEGER NOT NULL,                  -- minutes east of UTC at the write
                value       REAL,
                kind        TEXT,
                mark        TEXT,
                detail      TEXT                               -- JSON object, or NULL
            );
            CREATE INDEX event_stream_time ON event (type, time, seq, value);
            CREATE INDEX event_time        ON event (time, seq);

            CREATE TABLE reading (
                seq         INTEGER PRIMARY KEY AUTOINCREMENT, -- the reading's identity; the target of foreign keys
                time        INTEGER NOT NULL,
                value       REAL    NOT NULL,                  -- mmol/L
                kind        TEXT    NOT NULL,                  -- cgm | bgl
                mark        TEXT    NOT NULL,                  -- manual, or the source's name
                zone        TEXT    NOT NULL,
                zone_offset INTEGER NOT NULL
            );
            CREATE INDEX reading_kind_time ON reading (kind, time, seq, value);
            """)
    }
}
