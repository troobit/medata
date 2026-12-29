import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata outside-check`: photos of weighed food from outside the corpus, and what the segmenter
/// and a remote model name of them (training 2.8).
struct OutsideCheckTests {
    private let folder: TemporaryFolder
    private let datasets: Datasets
    /// The food the test segmenter finds on every photo.
    private let found = FoodList.foods[0].key

    init() throws {
        folder = try TemporaryFolder()
        datasets = Datasets(descriptions: folder.url.appending(path: "descriptions"), data: folder.url.appending(path: "data"))
    }

    private static let labels = """
        image,food,portion
        001.jpg,Rice,100.0
        001.jpg,"Bread, sliced",58.0
        001.jpg,Mystery stew,200.0
        002.jpg,Rice,150.0

        """

    /// The description and mapping, and with `hasFiles` the two photos and their labels.
    private func describe(hasFiles: Bool = true, foodList: String = FoodList.version) throws {
        let description = datasets.descriptions.appending(path: "vlm_food_benchmark")
        try FileManager.default.createDirectory(at: description, withIntermediateDirectories: true)
        try Data("""
            { "id": "vlm_food_benchmark", "name": "Outside", "version": "1", "licence": "CC BY 4.0", "attribution": "Outside.",
              "files": [ { "path": "vlm_food_benchmark/photos/", "bytes": 1, "sha256": "of a folder" },
                         { "path": "vlm_food_benchmark/labels_flat.csv", "bytes": 1, "sha256": "\(Data(Self.labels.utf8).sha256)" } ] }
            """.utf8).write(to: description.appending(path: "dataset.json"))
        try Data("""
            { "version": "1", "dataset": "vlm_food_benchmark", "source_classes_sha256": "s", "food_list_version": "\(foodList)",
              "map": { "Rice": "\(found)", "Bread, sliced": "white_bread" } }
            """.utf8).write(to: description.appending(path: "mapping.json"))
        guard hasFiles else { return }
        let photos = datasets.data.appending(path: "vlm_food_benchmark/photos")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data(Self.labels.utf8).write(to: datasets.data.appending(path: "vlm_food_benchmark/labels_flat.csv"))
        for name in ["001.jpg", "002.jpg"] { try TestCapture.photo().write(to: photos.appending(path: name)) }
    }

    private func check(_ client: TestRemote? = nil, segmenterFails: Bool = false) -> OutsideCheck {
        OutsideCheck(
            datasets: datasets, models: GivenModels(segmenter: TestSegmenter(fails: segmenterFails)), foodDatabase: TestCapture.database(),
            remote: client.map { (TestRemote.model, $0) }
        )
    }

    /// Three weighed foods are of the food list, and the segmenter finds the rice of each photo.
    @Test func theShareOfWeighedFoodsTheSegmenterNamedHasItsCount() async throws {
        try describe()
        let report = try await check().report()
        #expect(report.tables.map(\.title) == ["dataset", "segmenter"])
        let dataset = try #require(try report.rows("dataset").first)
        #expect(dataset["status"] as? String == "read" && dataset["photos"] as? Int == 2)
        #expect(dataset["weighed_foods"] as? Int == 4 && dataset["of_the_food_list"] as? Int == 3)
        let segmenter = try #require(try report.rows("segmenter").first)
        #expect(segmenter["version"] as? String == "seg-1" && segmenter["foods"] as? Int == 3 && segmenter["named"] as? Int == 2)
        #expect(segmenter["share"] as? Double == 2.0 / 3)
    }

    /// The first photo's answer has its rice 20 g over and its bread 8 g under; the second's is not valid.
    @Test func aRemoteModelsShareAndItsErrorInGramsHaveTheirCounts() async throws {
        try describe()
        let found = found
        let answers = TestRemote.Answers([
            #"{"foods":[],"added":[{"name":"Rice","closest":"\#(found)","grams":120,"carbohydrate":30,"outline":[{"x":0.1,"y":0.1},{"x":0.5,"y":0.1},{"x":0.5,"y":0.5}]},{"name":"Toast","closest":"white_bread","grams":50,"carbohydrate":20,"outline":[{"x":0.6,"y":0.6},{"x":0.9,"y":0.6},{"x":0.9,"y":0.9}]}]}"#,
            "not an answer",
        ])
        let remote = TestRemote { _ in answers.next() }
        let report = try await check(remote).report()
        #expect(report.tables.map(\.title) == ["dataset", "segmenter", "remote"])
        #expect(remote.sent.count == 2 && remote.sent.allSatisfy { $0.foods.isEmpty && $0.scaleAtSurface == nil })
        let row = try #require(try report.rows("remote").first)
        #expect(row["model"] as? String == "claude-sonnet-5-6" && row["answers"] as? Int == 2 && row["invalid"] as? Int == 1)
        #expect(row["foods"] as? Int == 2 && row["named"] as? Int == 2 && row["share"] as? Double == 1)
        #expect(row["weighed"] as? Int == 2 && row["mean_absolute_error_grams"] as? Double == 14)
    }

    /// A failure here is this Mac's own, and each request is paid for.
    @Test func aPhotoTheSegmenterFailsOnIsNotSent() async throws {
        try describe()
        let remote = TestRemote()
        let report = try await check(remote, segmenterFails: true).report()
        #expect(remote.sent.isEmpty)
        #expect(report.skips == ["nothing to send": 2])
    }

    /// 2.8: nothing else stops, and the report says so.
    @Test func anAbsentDatasetIsReported() async throws {
        try describe(hasFiles: false)
        let remote = TestRemote()
        let report = try await check(remote).report()
        #expect(report.tables.map(\.title) == ["dataset"] && remote.sent.isEmpty)
        #expect(try report.rows("dataset").first?["status"] as? String == "absent")
    }

    /// The report is of the dataset alone: it takes no corpus, and none of its tables is a corpus figure's.
    @Test func theReportHoldsNoCorpusFigure() async throws {
        try describe()
        let report = try await check(TestRemote()).report()
        #expect(Set(report.tables.map(\.title)).isDisjoint(with: ["figures", "tiers", "captures", "naming", "answers", "foods_missed", "depth_agreement"]))
        #expect(report.statement == nil)
    }

    @Test func aMappingForAnotherFoodListAndChangedLabelsAreRefused() async throws {
        try describe(foodList: "another")
        await #expect(throws: Refusal.self) { try await check().report() }
        try describe()
        try Data("image,food,portion\n".utf8).write(to: datasets.data.appending(path: "vlm_food_benchmark/labels_flat.csv"))
        await #expect(throws: Refusal.self) { try await check().report() }
    }

    @Test func aBuildWithNoSegmenterIsRefused() async throws {
        try describe()
        let none = OutsideCheck(datasets: datasets, models: GivenModels(), foodDatabase: TestCapture.database(), remote: nil)
        await #expect(throws: Refusal.self) { try await none.report() }
    }
}
