@testable import Medata
import Platform
import Testing

@MainActor struct AboutTests {
    private static let cofid = LicenceRecord.Source(
        name: "CoFID", kind: .dataset, version: "2021", licence: "OGL v3",
        attribution: "CoFID — McCance & Widdowson, Food Standards Agency. Crown Copyright, Open Government Licence v3.")
    private static let nutrition5k = LicenceRecord.Source(
        name: "Nutrition5k", kind: .dataset, version: "1", licence: "CC BY 4.0",
        attribution: "Nutrition5k — Google Research, CC BY 4.0. Values adapted: the reconstruction model and "
            + "portion-volume calibration factors are derived from the dataset.")
    private static let remote = RemoteEstimationStatus(isOn: true, provider: "Anthropic", model: "claude-opus-5-5")

    private func about(_ records: [LicenceRecord] = [], _ status: RemoteEstimationStatus = .off) -> AboutPage {
        AboutPage(records: records, status: status)
    }

    @Test func showsEachSuppliedAttributionInFullAndNoOther() {
        let records = [
            LicenceRecord(sources: [Self.nutrition5k], strictest: ["CC BY 4.0"]),
            LicenceRecord(sources: [Self.cofid], strictest: ["OGL v3"])
        ]
        #expect(about(records).attributions == [Self.nutrition5k.attribution, Self.cofid.attribution])
    }

    @Test func noRecordsShowNoAttribution() {
        #expect(about().attributions.isEmpty)
    }

    @Test func aSourceTwoRecordsShareIsShownOnce() {
        let records = [
            LicenceRecord(sources: [Self.cofid], strictest: ["OGL v3"]),
            LicenceRecord(sources: [Self.cofid, Self.nutrition5k], strictest: ["CC BY 4.0"])
        ]
        #expect(about(records).attributions == [Self.cofid.attribution, Self.nutrition5k.attribution])
    }

    @Test func aSourceWithNoAttributionIsShownByItsNameAndLicence() {
        let source = LicenceRecord.Source(
            name: "Some weights", kind: .weights, version: "3", licence: "Custom Licence 2", attribution: "")
        #expect(
            about([LicenceRecord(sources: [source], strictest: ["Custom Licence 2"])]).attributions
                == ["Some weights — Custom Licence 2"])
    }

    @Test func aRecordThatSaysLicenceNotRecordedShowsThatLine() {
        let record = LicenceRecord(sources: [], strictest: [], note: "licence not recorded")
        #expect(about([record]).attributions == ["licence not recorded"])
    }

    @Test func remoteEstimationOffSaysProcessingIsOnDevice() {
        #expect(about().processingLine == "All processing is on-device where possible.")
    }

    @Test func remoteEstimationOnNamesTheProviderAndModelInstead() {
        let line = about([], Self.remote).processingLine
        #expect(line == "Meal photos are sent to Anthropic (claude-opus-5-5) when estimating.")
        #expect(!line.contains("on-device"))
    }

    @Test func methodParagraphAddsTheRemoteSentenceOnlyWhileRemoteEstimationIsOn() {
        let off = about().method
        let on = about([], Self.remote).method
        #expect(off.contains("A ranking measured on weighed meals picks which volume is used"))
        #expect(!off.localizedCaseInsensitiveContains("remote"))
        #expect(on.hasPrefix(off))
        #expect(on.contains("claude-opus-5-5"))
    }

    @Test func notAMedicalDeviceAndTheStampAreShown() {
        #expect(AboutPage.notMedicalDevice == "Not a medical device")
        #expect(AboutPage.stamp == BuildInfo.stamp)
    }
}
