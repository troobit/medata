import Foundation
import Testing
@testable import MedataKit

@Test func schemaListOpensAStorage() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "MedataTests-\(UUID().uuidString)")

    _ = try Storage(directory: directory, schema: moduleSchemas)

    #expect(FileManager.default.fileExists(atPath: directory.appending(path: "medata.sqlite").path))
}
