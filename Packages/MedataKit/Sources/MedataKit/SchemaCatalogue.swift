/// Every table of the database and what kind of thing it holds (records design, Deletion and
/// Export). A module that adds a table lists it here; a test fails while one is missing.
public enum SchemaCatalogue {
    public enum Category: Sendable {
        /// Records and what belongs to them. Each such table names its owner with a cascading
        /// foreign key, so a deletion empties it (records 10.8).
        case records
        /// Settings, which no deletion touches (records 10.10) and the export archive takes.
        case settings
        /// What developer mode collected, which the export archive leaves out (records 12.4).
        case developer
        /// Bookkeeping that is not the user's data; left out of the export archive.
        case `internal`
    }

    public static let tables: [String: Category] = [
        "event": .records,
        "reading": .records,
        "glucose_reading": .records,
        "glucose_state": .internal,
        "glucose_health_writer": .internal,
        "insulin_schedule_link": .records,
        "dose_snapshot": .records,
        "dose_snapshot_name": .records,
        "low_dismissal": .records,
        "meal": .records,
        "meal_model": .records,
        "meal_factor": .records,
        "meal_food": .records,
        "meal_food_method": .records,
        "meal_food_other": .records,
        "meal_correction": .records,
        "meal_remote": .records,
        "estimation_log": .developer,
        "weighed_record": .developer,
        "bundle": .developer,
        "training_meta": .developer,
        "grdb_migrations": .internal,
    ]

    public static func tables(_ category: Category) -> [String] {
        tables.filter { $0.value == category }.keys.sorted()
    }
}
