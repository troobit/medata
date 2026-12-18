import Foundation
import Platform
import Testing

/// `LicenceRecord` reads the record training's tools write (training design, Licence record).
struct LicenceRecordTests {
    @Test func decodesARecordWithSources() throws {
        let json = """
            { "sources": [ { "name": "Nutrition5k", "kind": "dataset", "version": "1.0", "licence": "CC BY 4.0",
                             "attribution": "Nutrition5k — Google Research, CC BY 4.0." } ],
              "strictest": ["CC BY 4.0"] }
            """
        let record = try JSONDecoder().decode(LicenceRecord.self, from: Data(json.utf8))

        #expect(record == LicenceRecord(
            sources: [.init(
                name: "Nutrition5k", kind: "dataset", version: "1.0", licence: "CC BY 4.0",
                attribution: "Nutrition5k — Google Research, CC BY 4.0."
            )],
            strictest: ["CC BY 4.0"]
        ))
    }

    @Test func decodesTheRecordOfAModelWithNoLicenceRecorded() throws {
        let json = #"{"sources": [], "strictest": [], "note": "licence not recorded"}"#
        let record = try JSONDecoder().decode(LicenceRecord.self, from: Data(json.utf8))

        #expect(record == LicenceRecord(sources: [], strictest: [], note: "licence not recorded"))
    }
}
