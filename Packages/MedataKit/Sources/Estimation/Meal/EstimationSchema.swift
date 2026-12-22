import GRDB

/// Estimation's tables (estimation design, Data Models). Each belongs to a meal event: its
/// `event` column references `event(id)` with a cascade and is first in the primary key, so a
/// deletion needs no call into this module and each cascade is an index lookup (8.8).
///
/// A column with no value is `NULL`, never 0. Methods, models and confidence factors are rows,
/// so the schema fixes the number of none of them. Rows of one meal are read back in the order
/// they were written.
public enum EstimationSchema {
    /// The six tables written once by `MealStore.insert`, for which the module holds no update (8.6).
    public static let asEstimated = ["meal", "meal_model", "meal_factor", "meal_food", "meal_food_method", "meal_food_other"]
    public static let tables = asEstimated + ["meal_correction", "meal_remote"]

    public static func create(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE meal (
                event                  TEXT    PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE,
                path                   TEXT    NOT NULL,
                chosen_method          TEXT,
                estimate_order         TEXT    NOT NULL,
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
                segmenter_input_side   INTEGER NOT NULL,
                photo_width            INTEGER NOT NULL,
                photo_height           INTEGER NOT NULL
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
                event    TEXT    NOT NULL REFERENCES event(id) ON DELETE CASCADE,
                sequence INTEGER NOT NULL,
                id       TEXT    NOT NULL UNIQUE,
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
