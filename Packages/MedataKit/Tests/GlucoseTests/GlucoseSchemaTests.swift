import Foundation
import GRDB
import MedataKit
import Testing
@testable import Glucose

/// Glucose's tables (glucose design, Data Models).
struct GlucoseSchemaTests {
    private let database: GlucoseDatabase

    init() throws {
        database = try GlucoseDatabase()
    }

    @Test func theThreeTablesExist() throws {
        for table in ["glucose_reading", "glucose_state", "glucose_health_writer"] {
            #expect(try database.read { try $0.tableExists(table) }, "\(table)")
        }
    }

    @Test func theStateTableHoldsOneRow() throws {
        #expect(try database.read { try Int64.fetchAll($0, sql: "SELECT id FROM glucose_state") } == [1])
        #expect(try database.state() == GlucoseState(cgmDeliveredThrough: nil, exemptNextDelivery: false, healthAnchor: nil))
        #expect(throws: DatabaseError.self) {
            try database.write { try $0.execute(sql: "INSERT INTO glucose_state (id) VALUES (2)") }
        }
    }

    @Test func theCatalogueMarksTheReadingsTableRecordsAndTheOthersInternal() {
        #expect(SchemaCatalogue.tables["glucose_reading"] == .records)
        #expect(SchemaCatalogue.tables["glucose_state"] == .internal)
        #expect(SchemaCatalogue.tables["glucose_health_writer"] == .internal)
    }

    @Test func aReadingsRowGoesWithItsReading() throws {
        let owners = try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM pragma_foreign_key_list('glucose_reading')").map { row in
                "\(row["table"] as String).\(row["to"] as String) \(row["on_delete"] as String)"
            }
        }
        #expect(owners == ["reading.seq CASCADE"])
    }

    @Test func aHealthSampleIsHeldOnceAndManyRowsHoldNone() throws {
        try database.ingest(.sensor, [cgm(6.0, at: base), cgm(6.1, at: base + 60), cgm(6.2, at: base + 120)])
        let seqs = try database.readings().map(\.seq)
        try database.write { db in
            try db.execute(sql: "INSERT INTO glucose_reading (reading_seq, disputed) VALUES (?, 1), (?, 1)", arguments: [seqs[0], seqs[1]])
            try db.execute(sql: "UPDATE glucose_reading SET health_sample_id = 'a' WHERE reading_seq = ?", arguments: [seqs[0]])
        }
        #expect(throws: DatabaseError.self) {
            try database.write { try $0.execute(sql: "UPDATE glucose_reading SET health_sample_id = 'a' WHERE reading_seq = ?", arguments: [seqs[1]]) }
        }
    }
}
