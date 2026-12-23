@testable import Medata
import Platform
import Testing

/// What About says (platform 8.2–8.4).
@MainActor
struct AboutPageTests {
    private let foodSeg = LicenceRecord.Source(
        name: "FoodSeg103", kind: "dataset", version: "1", licence: "Apache 2.0",
        attribution: "FoodSeg103 — Wu et al., Apache 2.0."
    )
    private let nutrition5k = LicenceRecord.Source(
        name: "Nutrition5k", kind: "dataset", version: "1", licence: "CC BY 4.0",
        attribution: "Nutrition5k — Google Research, CC BY 4.0. Values adapted: the reconstruction model and "
            + "portion-volume calibration factors are derived from the dataset."
    )
    private let cofid = LicenceRecord.Source(
        name: "CoFID", kind: "dataset", version: "2021", licence: "OGL v3",
        attribution: "CoFID — McCance & Widdowson, Food Standards Agency. Crown Copyright, Open Government Licence v3."
    )
    private let remote = RemoteEstimationStatus.on(provider: "Example AI", modelTag: "example-model-2", modelName: "Example Model 2")

    @Test func showsEverySuppliedAttributionInFullAndNoOther() {
        let lines = AboutPage.attributions(
            models: [record(foodSeg, nutrition5k)],
            foodDatabase: [record(cofid)]
        )

        #expect(lines == [foodSeg.attribution, nutrition5k.attribution, cofid.attribution])
    }

    @Test func showsNoAttributionWhenNoneIsSupplied() {
        #expect(AboutPage.attributions(models: [], foodDatabase: []).isEmpty)
    }

    @Test func aSourceInMoreThanOneRecordIsShownOnce() {
        let lines = AboutPage.attributions(models: [record(nutrition5k)], foodDatabase: [record(cofid, nutrition5k)])

        #expect(lines == [nutrition5k.attribution, cofid.attribution])
    }

    @Test func aRecordWithNoLicenceRecordedSaysSoForItsModelOrDatabase() {
        let none = LicenceRecord(sources: [], strictest: [], note: "licence not recorded")

        #expect(AboutPage.attributions(models: [none], foodDatabase: [none]) == [
            "Model — licence not recorded", "Food database — licence not recorded",
        ])
    }

    @Test func aSourceWithNoAttributionTextShowsItsNameAndLicence() {
        let weights = LicenceRecord.Source(name: "SomeWeights", kind: "weights", version: "3", licence: "not recorded", attribution: "")

        #expect(AboutPage.attributions(models: [record(weights)], foodDatabase: []) == ["SomeWeights — not recorded"])
    }

    @Test func remoteOffSaysProcessingIsOnDevice() {
        #expect(AboutPage.legalLines(.off) == ["Not a medical device", "All processing is on-device where possible."])
    }

    @Test func remoteOnNamesTheProviderAndModelInPlaceOfTheOnDeviceLine() {
        let lines = AboutPage.legalLines(remote)

        #expect(lines == ["Not a medical device", "Meal photos are sent to Example AI (example-model-2) when estimating."])
        #expect(!lines.contains { $0.contains("on-device") })
    }

    @Test func theMethodParagraphNamesTheRemoteModelOnlyWhileRemoteEstimationIsOn() {
        let off = AboutPage.method(.off)
        let on = AboutPage.method(remote)

        #expect(off.hasPrefix("The phone outlines the foods"))
        #expect(!off.lowercased().contains("remote"))
        #expect(on.hasPrefix(off))
        #expect(on.contains("Example AI") && on.contains("example-model-2"))
    }

    private func record(_ sources: LicenceRecord.Source...) -> LicenceRecord {
        LicenceRecord(sources: sources, strictest: [])
    }
}
