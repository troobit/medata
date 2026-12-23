import Foundation
import GRDB

/// Training's tables (training design, Phone: tables). A log entry and a weighed record belong to
/// a meal event and a bundle's row to its log entry, each by a cascade, so a deletion of the meal
/// needs no call into this module (9.5). Times are whole milliseconds, as an event's is.
public enum TrainingSchema {
    public static func create(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE estimation_log (
                attempt        TEXT    PRIMARY KEY,
                meal           TEXT    REFERENCES event(id) ON DELETE CASCADE,
                time           INTEGER NOT NULL,
                result         TEXT    NOT NULL,
                carbohydrate   REAL,
                path           TEXT    NOT NULL,
                models_bundled INTEGER NOT NULL,
                bundle         TEXT    NOT NULL,
                entry          TEXT    NOT NULL
            );
            CREATE INDEX estimation_log_meal ON estimation_log (meal);

            CREATE TABLE weighed_record (
                meal             TEXT    PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
                entered_at       INTEGER NOT NULL,
                database_edition TEXT    NOT NULL,
                complete         INTEGER NOT NULL,
                foods            TEXT    NOT NULL
            );

            CREATE TABLE bundle (
                attempt    TEXT    PRIMARY KEY REFERENCES estimation_log(attempt) ON DELETE CASCADE,
                bytes      INTEGER NOT NULL,
                sha256     TEXT    NOT NULL,
                written_at INTEGER NOT NULL
            );

            CREATE TABLE training_meta (
                database_id TEXT NOT NULL
            );
            """)
        // One row: which database a pull was taken from (training 15.8).
        try db.execute(sql: "INSERT INTO training_meta (database_id) VALUES (?)", arguments: [UUID().uuidString])
    }
}

/// Sorted keys, so the same value always gives the same text.
func json(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}
