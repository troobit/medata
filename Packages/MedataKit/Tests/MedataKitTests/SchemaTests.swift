import Foundation
import Platform
import Testing
@testable import MedataKit

/// The list of every module's schema (platform 1.1, 1.4).
struct SchemaTests {
    @Test func theSchemaListCreatesTheRecordsTables() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SchemaTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory, schema: Schema.all)
        #expect(try storage.database.read { try $0.tableExists("event") && $0.tableExists("reading") })
        try storage.database.close()
    }
}
