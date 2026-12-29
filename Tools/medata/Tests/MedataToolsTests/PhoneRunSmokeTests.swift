import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import PhoneRun
@testable import Training

/// A whole run with a tiny reconstruction model and a made capture: on the phone `MEDATA_PHONE`
/// names, which `make phone-runner` has put the runner on, or on one that stands in.
struct PhoneRunSmokeTests {
    @Test func aWholeRun() async throws {
        let (folder, test) = try (TemporaryFolder(), TestCorpus())
        let input = try await TestCapture.input()
        try await test.add(TestCapture.record(input))
        let model = folder.url.appending(path: "rec-1.mlpackage")
        try await TestModelFile.package(TestModelFile.reconstruction(version: "rec-1", scale: 0.8, reliability: 0.4, in: folder.url), as: model)

        let named = ProcessInfo.processInfo.environment["MEDATA_PHONE"]
        let standIn = try StandInPhone()
        let lens = input.top.lens
        let dome = try await StubReconstruction().reconstruct(photo: Data(), lens: lens).depth
        try standIn.make(
            [.started, .loading, .loaded, .predicting(1), .predicted(1), .saving, .done].map(RunLine.init),
            .depth(DepthImage(size: dome.size, lens: dome.lens, millimetres: dome.distances.map { $0 * 0.8 }))
        )
        let phone = named.map { Devicectl(device: $0, app: PhoneRunner.app) } ?? standIn.phone
        let outcome = try await PhoneRunner(corpus: test.corpus, phone: phone)
            .run(model, as: .reconstruction, on: input.attempt, units: .cpu, macUnits: .cpu, predictions: 1, limit: 60)
        #expect(outcome.failure == nil)
        let report = try #require(try JSONSerialization.jsonObject(with: outcome.report.json()) as? [String: Any])
        let difference = try #require((report["difference"] as? [[String: Any]])?.first)
        // The model's distances are in metres and 32 bits, so a thousandth of a millimetre is rounding.
        #expect(try #require(difference["largest_difference"] as? Double) < 0.01)
        #expect((report["volumes"] as? [[String: Any]])?.count == 1)
    }
}
