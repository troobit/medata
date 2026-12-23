import Foundation
import GRDB
import MedataKit
import Platform
import Testing
@testable import Training

/// Training's tables (training design, Phone: tables).
struct TrainingSchemaTests {
    private let database: TrainingDatabase

    init() throws {
        database = try TrainingDatabase()
    }

    @Test(arguments: [
        ("estimation_log", ["attempt", "meal", "time", "result", "carbohydrate", "path", "models_bundled", "bundle", "entry"]),
        ("weighed_record", ["meal", "entered_at", "database_edition", "complete", "foods"]),
        ("bundle", ["attempt", "bytes", "sha256", "written_at"]),
        ("training_meta", ["database_id"]),
    ])
    func eachTableHasTheDesignsColumnsAndIsDevelopers(table: String, columns: [String]) throws {
        #expect(try database.read { try $0.columns(in: table).map(\.name) } == columns)
        #expect(SchemaCatalogue.tables[table] == .developer)
    }

    @Test func eachTableNamesItsOwnerWithACascadeThatSearchesAnIndex() throws {
        func owners(_ table: String) throws -> [String] {
            try database.read { db in
                try Row.fetchAll(db, sql: "SELECT * FROM pragma_foreign_key_list('\(table)')").map { row in
                    "\(row["from"] as String) → \(row["table"] as String).\(row["to"] as String) \(row["on_delete"] as String)"
                }
            }
        }
        #expect(try owners("estimation_log") == ["meal → event.id CASCADE"])
        #expect(try owners("weighed_record") == ["meal → event.id CASCADE"])
        #expect(try owners("bundle") == ["attempt → estimation_log.attempt CASCADE"])
        #expect(try owners("training_meta") == [])

        for (table, column) in [("estimation_log", "meal"), ("weighed_record", "meal"), ("bundle", "attempt")] {
            let plan = try database.read { try Row.fetchAll($0, sql: "EXPLAIN QUERY PLAN DELETE FROM \(table) WHERE \(column) = 'x'") }
            #expect(plan.allSatisfy { ($0["detail"] as String).contains(/USING (COVERING )?INDEX/) }, "\(table): \(plan)")
        }
    }

    @Test func theDatabaseHasOneIdentityMadeOnce() throws {
        let made = try database.read { try String.fetchAll($0, sql: "SELECT database_id FROM training_meta") }
        #expect(made.count == 1)
        #expect(made.first.flatMap(UUID.init(uuidString:)) != nil)

        // A relaunch finds the same schema, erases nothing and keeps the identity.
        try database.storage.database.close()
        let reopened = try Storage(directory: database.directory, schema: Schema.all)
        #expect(try reopened.database.read { try String.fetchAll($0, sql: "SELECT database_id FROM training_meta") } == made)
        try reopened.database.close()

        let other = try TrainingDatabase()
        #expect(try other.read { try String.fetchAll($0, sql: "SELECT database_id FROM training_meta") } != made)
    }
}
