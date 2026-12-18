// MedataKit: the list of every module's schema, and operations that span modules. May depend on every module.
import GRDB
import Records

/// Every module's schema function, which `Storage` runs as its one migration (platform design,
/// Storage). Each module that defines tables adds its function here, after Records', whose tables
/// the others refer to, and lists its tables in `SchemaCatalogue`.
public enum Schema {
    public static let all: [@Sendable (Database) throws -> Void] = [RecordsSchema.create]
}

/// What each table in the database holds, for deletion and the export (records design, Deletion
/// and Export). Every table `Schema.all` creates is listed; a test fails when one is missing.
public enum SchemaCatalogue {
    public enum Role: Sendable {
        /// Records and what belongs to them: emptied by deleting every record, and exported.
        case records
        /// The user's settings: never touched by a deletion (10.10), and exported. Holds no
        /// foreign key to `event` or `reading`.
        case settings
        /// What developer mode collected: not exported (12.4).
        case developer
        /// Bookkeeping of SQLite and GRDB: not exported.
        case `internal`
    }

    public static let tables: [String: Role] = [
        "event": .records,
        "reading": .records,
        // `AUTOINCREMENT`'s greatest `seq` per table, kept after the rows are deleted.
        "sqlite_sequence": .internal,
        "grdb_migrations": .internal,
    ]
}
