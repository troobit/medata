import GRDB

/// Estimation's tables (estimation design, Data Models). Each names its meal's event with a
/// cascading foreign key, first in its primary key, so deleting the event removes every row of the
/// meal by an index lookup (8.8). A value that is absent is NULL, never 0 (product rule 10).
///
/// The meal as estimated is written once and has no update statement (8.6); corrections are only
/// ever added (10.1); the remote record is written once (12.9). Rows of a table are read back in the
/// order they were written, by `rowid`, where no column orders them.
public enum EstimationSchema {
    /// Every table, for `SchemaCatalogue`.
    public static let tables = [
        "meal", "meal_model", "meal_factor", "meal_food", "meal_food_method", "meal_food_other", "meal_correction", "meal_remote",
    ]

    /// - `meal`: the meal as estimated, one row (8.2), with how its top-down photo is turned to be
    ///   drawn upright (`display_orientation`).
    /// - `meal_model`: each model's source and version (15.1).
    /// - `meal_factor`: each named confidence factor (6.2).
    /// - `meal_food`: each food as estimated, with the density and composition used.
    /// - `meal_food_method`: each food's volume by every method worked out, with the factor (4.10).
    /// - `meal_food_other`: each food's other foods of 3.8, by rank from 1.
    /// - `meal_correction`: the corrections in order, from 0; `payload` is the `Change` as JSON.
    /// - `meal_remote`: the remote request's record (12.9).
    public static func create(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE meal (
                event                  TEXT    PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
                path                   TEXT    NOT NULL,
                chosen_method          TEXT,
                estimate_order         TEXT,
                carbohydrate           REAL,
                plate_mass             REAL,
                fat                    REAL,
                confidence             REAL,
                tier                   TEXT,
                segmentation_factor    REAL,
                geometry_factor        REAL,
                tilt_deviation_top     REAL    NOT NULL,
                tilt_deviation_oblique REAL,
                tier_bound             REAL,
                surface_kind           TEXT,
                surface_source         TEXT,
                surface_residual       REAL,
                depth_coverage         REAL,
                depth_scale_factor     REAL,
                own_scale              REAL,
                own_scale_reliability  REAL,
                stereo_points          INTEGER,
                degraded               TEXT,
                unsupported_liquid     INTEGER NOT NULL,
                stub                   INTEGER NOT NULL,
                food_list_version      TEXT    NOT NULL,
                food_database_edition  TEXT    NOT NULL,
                build_stamp            TEXT    NOT NULL,
                segmenter_input_side   INTEGER,
                photo_width            INTEGER NOT NULL,
                photo_height           INTEGER NOT NULL,
                display_orientation    TEXT    NOT NULL
            );

            CREATE TABLE meal_model (
                event   TEXT NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                role    TEXT NOT NULL,
                source  TEXT NOT NULL,
                version TEXT NOT NULL,
                PRIMARY KEY (event, role)
            );

            CREATE TABLE meal_factor (
                event TEXT NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                name  TEXT NOT NULL,
                value REAL NOT NULL,
                PRIMARY KEY (event, name)
            );

            CREATE TABLE meal_food (
                event        TEXT    NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                number       INTEGER NOT NULL,
                origin       TEXT    NOT NULL,
                food         TEXT,
                name         TEXT    NOT NULL,
                kind         TEXT    NOT NULL,
                volume       REAL,
                mass         REAL,
                carbohydrate REAL,
                protein      REAL,
                fat          REAL,
                fibre        REAL,
                energy       REAL,
                density      REAL,
                composition  TEXT,
                note         TEXT,
                PRIMARY KEY (event, number)
            );

            CREATE TABLE meal_food_method (
                event           TEXT    NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                number          INTEGER NOT NULL,
                method          TEXT    NOT NULL,
                volume          REAL,
                factor          REAL    NOT NULL,
                status          TEXT,
                device_verified INTEGER,
                PRIMARY KEY (event, number, method)
            );

            CREATE TABLE meal_food_other (
                event       TEXT    NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                number      INTEGER NOT NULL,
                rank        INTEGER NOT NULL,
                food        TEXT    NOT NULL,
                thousandths INTEGER NOT NULL,
                PRIMARY KEY (event, number, rank)
            );

            CREATE TABLE meal_correction (
                id       TEXT    NOT NULL UNIQUE,
                event    TEXT    NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                sequence INTEGER NOT NULL,
                at       INTEGER NOT NULL,
                author   TEXT    NOT NULL,
                kind     TEXT    NOT NULL,
                row      INTEGER,
                payload  TEXT    NOT NULL,
                PRIMARY KEY (event, sequence)
            );

            CREATE TABLE meal_remote (
                event            TEXT    PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
                provider         TEXT    NOT NULL,
                model_identifier TEXT    NOT NULL,
                tag              TEXT    NOT NULL,
                wording_version  TEXT    NOT NULL,
                sent_at          INTEGER NOT NULL,
                duration_ms      INTEGER NOT NULL,
                input_tokens     INTEGER,
                output_tokens    INTEGER,
                answer           TEXT,
                outcome          TEXT    NOT NULL,
                applied          TEXT,
                way              TEXT,
                reason           TEXT
            );
            """)
    }
}
