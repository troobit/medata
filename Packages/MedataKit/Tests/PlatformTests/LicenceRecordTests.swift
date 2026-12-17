import Foundation
import Testing
@testable import Platform

@Test func licenceRecordDecodesTheShapeTheToolsWrite() throws {
    let json = """
        { "sources": [ { "name": "CoFID", "kind": "dataset", "version": "2021", "licence": "OGL v3",
                         "attribution": "CoFID — McCance & Widdowson" },
                       { "name": "Depth Pro", "kind": "weights", "version": "1", "licence": "Apple Sample Code",
                         "attribution": "Depth Pro — Apple" } ],
          "strictest": ["Apple Sample Code"] }
        """
    let record = try JSONDecoder().decode(LicenceRecord.self, from: Data(json.utf8))
    #expect(record.sources.map(\.name) == ["CoFID", "Depth Pro"])
    #expect(record.sources.map(\.kind) == [.dataset, .weights])
    #expect(record.strictest == ["Apple Sample Code"])
    #expect(record.note == nil)
}

@Test func licenceRecordDecodesTheNotRecordedRecord() throws {
    let json = #"{"sources": [], "strictest": [], "note": "licence not recorded"}"#
    let record = try JSONDecoder().decode(LicenceRecord.self, from: Data(json.utf8))
    #expect(record == LicenceRecord(sources: [], strictest: [], note: "licence not recorded"))
}

@Test func remoteEstimationIsOffUntilEstimationSuppliesIt() {
    #expect(RemoteEstimationStatus.off.isOn == false)
}
