import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata derive` (15.10) over captures that the phone's own code recorded and a pull brought.
@MainActor
struct DeriveTests {
    private static let model = "claude-sonnet-5-6"
    private static let rice = 0, chips = 7, chicken = 8, peas = 17

    private let phone: TestPhone
    private let folder: TemporaryFolder

    init() throws {
        phone = try TestPhone()
        folder = try TemporaryFolder()
    }

    /// The capture as the phone records it, with foods of these classes side by side.
    private func capture(_ foods: [Int]) async throws -> AttemptRecord {
        var input = try await TestCapture.input()
        // As a phone held upright writes it: turned to be shown, with the pixels as the sensor has them.
        input.top.photo = try PhotoEncoder.heic(PhotoDecoder.decode(input.top.photo).image(), orientation: .right)
        return await TestCapture.record(input, models: TestModels(segmenterModel: SplitSegmenter(foods: foods)))
    }

    /// Records it on the phone, with what the user and a remote model said of it.
    private func record(
        _ capture: AttemptRecord, hasBundle: Bool = true, weighed: [(String, Int?)] = [], remote: RemoteRecord? = nil, corrections: [Correction] = []
    ) async throws {
        var capture = capture
        capture.remote = remote
        let id = capture.input.attempt
        let entry = EstimationLogEntry(attempt: capture, remote: RemoteSummary(capture), bundle: .off)
        try phone.database.write { try phone.database.entries.insert(entry, in: $0) }
        if hasBundle { try await phone.bundles.write(capture) }
        let foods = weighed.map { WeighedRecord.Food(food: $0.0, grams: $0.1, carbohydrate: nil) }
        let record = foods.isEmpty ? nil : WeighedRecord(meal: id, enteredAt: TestAttempt.takenAt, databaseEdition: "edition-7", foods: foods)
        try await phone.record(id, weighed: record, remote: remote, corrections: corrections)
    }

    private func answer(_ foods: [RemoteFood] = [], added: [RemoteFood] = []) throws -> RemoteRecord {
        var record = TestAttempt.remote
        record.answer = String(decoding: try JSONEncoder().encode(RemoteAnswer(foods: foods, added: added)), as: UTF8.self)
        return record
    }

    private static func named(_ number: Int?, _ key: String?, outline: [PixelPoint]? = nil) -> RemoteFood {
        RemoteFood(number: number, name: "a food", closest: key, grams: 50, carbohydrate: 10, outline: outline)
    }

    private static func relabel(_ row: Int, _ key: String) -> Correction {
        Correction(change: .food(row: row, to: .listed(key), from: .allFoods))
    }

    @discardableResult
    private func derive(use: CaptureUse? = nil) async throws -> [String: Int] {
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)
        if let use { try corpus.execute("UPDATE captures SET use = '\(use.rawValue)'") }
        var derive = Derive(corpus: corpus.corpus, out: folder.url)
        let report = try derive.run()
        return Dictionary(uniqueKeysWithValues: report.skipped.filter { $0.count > 0 }.map { ($0.reason, $0.count) })
    }

    // MARK: What was written

    private func file(_ path: String) -> URL { folder.url.appending(path: path) }

    private struct LabelFile: Decodable {
        var capture: UUID
        var use: String?
        var foodListVersion: String
        var refusalReason: String?
        var regions: [[String: String]]
    }

    private func label(_ capture: AttemptRecord) throws -> LabelFile {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(LabelFile.self, from: Data(contentsOf: file("labels/\(capture.input.attempt)/label.json")))
    }

    private func sources(_ capture: AttemptRecord) throws -> [String: String] {
        try Dictionary(uniqueKeysWithValues: label(capture).regions.map { ($0["class"]!, $0["source"]!) })
    }

    /// The channels of `mask.png`, one for each pixel of the photo.
    private func mask(_ capture: AttemptRecord) throws -> [UInt8] {
        let png = try Data(contentsOf: file("labels/\(capture.input.attempt)/mask.png"))
        let mask = try MealArtefacts.mask(png: png, photo: TestCapture.size)
        #expect(mask.size == TestCapture.size)
        return mask.indices
    }

    /// The channel each class of the phone's mask is to have, at every pixel of the photo.
    private func expected(_ capture: AttemptRecord, _ channels: [Int: Int]) throws -> [UInt8] {
        let phone = try #require(capture.modelOutputs).foods.top
        #expect(phone.size == TestCapture.size)
        return phone.indices.map { UInt8(channels[Int($0)] ?? 255) }
    }

    private struct Sample: Decodable, Equatable {
        var capture: UUID
        var use: String?
        var split: String
        var source: String
        var path: String
        var food: String
        var grams: Double
        var volumes: [String: Double]
    }

    private func samples() throws -> [Sample] {
        try String(contentsOf: file("calibration-samples.jsonl"), encoding: .utf8).split(separator: "\n").map {
            try JSONDecoder().decode(Sample.self, from: Data($0.utf8))
        }
    }

    /// Every volume the phone measured for a row, before its factor, by method.
    private func measured(_ row: Int, _ capture: AttemptRecord) throws -> [String: Double] {
        guard case .estimate(let estimate) = capture.outcome else { throw Refusal("no estimate") }
        let food = try #require(estimate.foods.first { $0.number == row })
        return Dictionary(uniqueKeysWithValues: food.methods.compactMap { method in method.volume.map { (method.method.rawValue, $0) } })
    }

    // MARK: Labels

    @Test func aRelabelAWeighedFoodAndARemoteAnswerEachLabelTheirRegion() async throws {
        let capture = try await capture([Self.rice, Self.chips, Self.chicken, Self.peas])
        try await record(
            capture, weighed: [("white_rice", 150), ("peas", nil)],
            remote: answer([Self.named(1, "brown_rice"), Self.named(2, "nuts"), Self.named(3, "pork"), Self.named(4, nil)]),
            corrections: [Self.relabel(2, "pasta")]
        )
        let skipped = try await derive(use: .training)

        let label = try label(capture)
        #expect(label.capture == capture.input.attempt && label.use == "training" && label.refusalReason == nil)
        #expect(label.foodListVersion == FoodList.version)
        // The peas were listed and not weighed, and the model had no name for them.
        #expect(try sources(capture) == ["white_rice": "weighed", "pasta": "user", "pork": Self.model])
        #expect(try mask(capture) == expected(capture, [Self.rice: Self.rice, Self.chips: 2, Self.chicken: 10]))
        #expect(skipped.isEmpty)
    }

    @Test func theUsersFoodWinsOverTheWeighedRecordAndThatOverTheAnswer() async throws {
        let capture = try await capture([Self.rice, Self.chips])
        try await record(
            capture, weighed: [("pasta", 80), ("white_rice", 150)], remote: answer([Self.named(1, "white_rice"), Self.named(2, "pasta")]),
            corrections: [Self.relabel(2, "pasta")]
        )
        try await derive()
        #expect(try sources(capture) == ["pasta": "user", "white_rice": "weighed"])
        #expect(try label(capture).use == nil)
    }

    /// The model's names were applied, so they are what the meal shows and what was weighed.
    @Test func anAnswerThatWasAppliedNamesWhatTheUserLeft() async throws {
        let capture = try await capture([Self.rice, Self.chips, Self.peas])
        let foods = [Self.named(1, "brown_rice"), Self.named(2, "nuts"), Self.named(3, "lentils")]
        let applied = Correction(author: .model(identifier: Self.model), change: .remote(RemoteApplication(way: .named, tag: "sonnet5.6", foods: foods)))
        try await record(
            capture, weighed: [("lentils", 40)], remote: answer(foods), corrections: [applied, Correction(change: .keepEstimate(row: 2))]
        )
        try await derive()
        #expect(try sources(capture) == ["brown_rice": Self.model, "chips": "user", "lentils": "weighed"])
        #expect(try samples().map(\.volumes) == [measured(3, capture)])
    }

    @Test func aFoodOutsideTheFoodListGivesNoRegionAndNoSample() async throws {
        let capture = try await capture([Self.rice, Self.chips, Self.peas])
        let typed = Correction(change: .food(row: 2, to: .named("Haggis"), from: .allFoods))
        try await record(
            capture, weighed: [("cofid_13_669", 30), ("Haggis", 90), ("peas", 40)], remote: answer([Self.named(1, "nuts"), Self.named(2, "nuts"), Self.named(3, "nuts")]),
            corrections: [Self.relabel(1, "cofid_13_669"), typed]
        )
        try await derive()
        #expect(try sources(capture) == ["peas": "weighed"])
        #expect(try mask(capture) == expected(capture, [Self.peas: Self.peas]))
        #expect(try samples().map(\.food) == ["peas"])
    }

    @Test func aRemovedFoodHasNoLabel() async throws {
        let capture = try await capture([Self.rice, Self.chips, Self.peas])
        let changes: [Change] = [.remove(row: 1), .remove(row: 3), .restore(row: 3)]
        try await record(
            capture, remote: answer([Self.named(1, "nuts"), Self.named(2, "nuts"), Self.named(3, "lentils")]),
            corrections: changes.map { Correction(change: $0) } + [Self.relabel(2, "pasta")]
        )
        try await derive()
        #expect(try sources(capture) == ["pasta": "user", "lentils": Self.model])
    }

    @Test func aCaptureNobodyNamedHasNoLabels() async throws {
        let capture = try await capture([Self.rice, Self.chips])
        try await record(capture, corrections: [Correction(change: .amount(row: 1, grams: 90)), Correction(change: .portion(.half))])
        #expect(try await derive() == ["no food to label": 1])
        #expect(!file("labels").isThere && file("shape/\(capture.input.attempt)/shape.json").isThere)
        #expect(try samples().isEmpty)
    }

    /// The photo is as the models saw it: its pixels in the sensor's place, with nothing that turns them.
    @Test func thePhotoHasThePixelsThePhonesModelsHad() async throws {
        let capture = try await capture([Self.rice])
        try await record(capture, weighed: [("white_rice", 150)])
        try await derive()
        for output in ["labels", "shape"] {
            let photo = try Data(contentsOf: file("\(output)/\(capture.input.attempt)/photo.png"))
            #expect(try PhotoDecoder.decode(photo) == PhotoDecoder.decode(capture.input.top.photo))
            #expect(Orientation(ofPhoto: photo) == .up && Orientation(ofPhoto: capture.input.top.photo) == .right)
        }
    }

    // MARK: After a refusal

    @Test func aRefusedCaptureRecordedFromAnAnswerIsLabelledFromItsOutlines() async throws {
        var capture = try await capture([Self.rice, Self.chips])
        guard case .estimate(let estimate) = capture.outcome else { throw Refusal("no estimate") }
        capture.outcome = .refused(.unevenSurface, partial: estimate)
        func square(_ from: Double, _ to: Double) -> [PixelPoint] {
            [PixelPoint(x: from, y: from), PixelPoint(x: to, y: from), PixelPoint(x: to, y: to), PixelPoint(x: from, y: to)]
        }
        let foods = [
            // Peas in the middle of the rice, an egg that was weighed, one the user named and one that is of no food of the list.
            Self.named(1, "peas", outline: square(0.25, 0.5)), Self.named(2, "white_rice", outline: square(0, 0.75)),
            Self.named(3, "egg", outline: square(0.8, 0.9)), Self.named(4, "chips", outline: square(0.9, 1)), Self.named(5, nil, outline: square(0.75, 0.8)),
        ]
        let applied = Correction(author: .model(identifier: Self.model), change: .remote(RemoteApplication(way: .whole, tag: "sonnet5.6", foods: foods)))
        try await record(
            capture, weighed: [("egg", 50), ("white_rice", nil)], remote: answer(added: foods), corrections: [applied, Self.relabel(4, "pasta")]
        )
        try await derive()

        let label = try label(capture)
        #expect(label.refusalReason == "unevenSurface")
        #expect(try sources(capture) == ["peas": Self.model, "white_rice": Self.model, "egg": "weighed", "pasta": "user"])
        let mask = try mask(capture)
        func channel(_ x: Int, _ y: Int) -> UInt8 { mask[y * TestCapture.size.width + x] }
        // The photo is 160 × 120, so the peas are from 40 to 80 across and 30 to 60 down.
        #expect(channel(40, 30) == 17 && channel(79, 59) == 17)
        #expect(channel(39, 30) == 0 && channel(80, 59) == 0 && channel(79, 60) == 0 && channel(0, 0) == 0 && channel(119, 89) == 0)
        #expect(channel(120, 89) == 255 && channel(119, 90) == 255 && channel(122, 92) == 255)
        #expect(channel(130, 100) == 12 && channel(150, 115) == 2)
        #expect(mask.count { $0 == 17 } == 40 * 30)
        // No volume of a refused capture is a sample's.
        #expect(try samples().map(\.food) == ["egg"] && samples().allSatisfy { $0.volumes.isEmpty })
    }

    // MARK: Samples

    @Test func aPartialRecordGivesALineForEachWeighedFoodAlone() async throws {
        let capture = try await capture([Self.rice, Self.chips, Self.peas])
        try await record(capture, weighed: [("white_rice", 150), ("chips", nil), ("peas", 40)])
        try await derive(use: .evaluation)
        let id = capture.input.attempt
        #expect(try samples() == [
            Sample(capture: id, use: "evaluation", split: "fit", source: "weighed", path: "oneView", food: "white_rice", grams: 150, volumes: measured(1, capture)),
            Sample(capture: id, use: "evaluation", split: "fit", source: "weighed", path: "oneView", food: "peas", grams: 40, volumes: measured(3, capture)),
        ])
        // Every method the phone worked out, and the volume before the factor of 1.5.
        #expect(try Set(measured(1, capture).keys) == ["depth", "scaled", "own", "fused"])
    }

    @Test(arguments: CalibrationSplit.allCases) func aLineSaysWhichSideOfTheSplitItsCaptureIsOn(_ side: CalibrationSplit) async throws {
        var capture = try await capture([Self.rice])
        capture.input.attempt = TestFoods.attempt(on: side)
        try await record(capture, weighed: [("white_rice", 150)])
        try await derive()
        #expect(try samples().map(\.split) == [side.rawValue])
    }

    @Test func rowsOfOneFoodAreOneSample() async throws {
        let capture = try await capture([Self.rice, Self.chips, Self.peas])
        let corrections = [Self.relabel(2, "white_rice"), Self.relabel(3, "nuts")]
        try await record(capture, weighed: [("white_rice", 150), ("white_rice", 30), ("nuts", 20), ("egg", 50)], corrections: corrections)
        try await derive()
        let (first, second) = try (measured(1, capture), measured(2, capture))
        let found = try Dictionary(uniqueKeysWithValues: samples().map { ($0.food, $0) })
        #expect(found.keys.sorted() == ["egg", "nuts", "white_rice"])
        #expect(found["white_rice"]?.grams == 180 && found["white_rice"]?.volumes == first.merging(second, uniquingKeysWith: +))
        #expect(try found["nuts"]?.volumes == measured(3, capture))
        // It was added by hand, so nothing was measured for it.
        #expect(found["egg"]?.volumes == [:])
    }

    /// The weighed-mass sheet lists a food once, merged or split.
    @Test func aFoodOfTwoRegionsWeighedOnceIsOneSampleOfBoth() async throws {
        let capture = try await capture([Self.rice, Self.chips])
        let corrections = [Self.relabel(2, "white_rice"), Correction(change: .split(rows: [1, 2])), Correction(change: .merge(rows: [1, 2]))]
        try await record(capture, weighed: [("white_rice", 180)], corrections: corrections)
        try await derive()
        let volumes = try measured(1, capture).merging(measured(2, capture), uniquingKeysWith: +)
        #expect(try samples().map(\.grams) == [180])
        #expect(try samples().map(\.volumes) == [volumes])
    }

    /// Nothing says which of the two the grams are of.
    @Test func aFoodInTwoRowsOfWhichOneWasWeighedIsNoSample() async throws {
        let capture = try await capture([Self.rice, Self.chips])
        try await record(capture, weighed: [("white_rice", 150), ("white_rice", nil)], corrections: [Self.relabel(2, "white_rice")])
        try await derive()
        #expect(try samples().isEmpty)
    }

    // MARK: Shape pairs

    @Test func aCaptureWithDepthGivesItsMeasuredShape() async throws {
        var capture = try await capture([Self.rice, Self.chips])
        var depth = try #require(capture.input.top.depth)
        var (distances, confidences) = (depth.distances, depth.confidences)
        (distances[0], confidences[1]) = (.nan, 1)
        depth = DepthMap(size: depth.size, lens: depth.lens, millimetres: distances, confidence: confidences)
        capture.input.top.depth = depth
        try await record(capture)
        try await derive(use: .evaluation)

        let folder = "shape/\(capture.input.attempt)"
        let description = try JSONSerialization.jsonObject(with: Data(contentsOf: file("\(folder)/shape.json"))) as? NSDictionary
        #expect(description == ["capture": capture.input.attempt.uuidString, "use": "evaluation", "food_list_version": FoodList.version])

        let tensors = try TensorFile(Data(contentsOf: file("\(folder)/shape.tensors")))
        #expect(Set(tensors.tensors.map(\.name)) == ["depth", "confidence", "food", "plane", "lens"])
        let metres = try #require(tensors.tensor("depth"))
        #expect(metres.shape == [60, 80] && metres.floats == distances.map { $0.isNaN ? 0 : $0 / 1000 })
        // The dome is 30 mm high on a surface 350 mm away.
        #expect(abs((metres.floats?.filter { $0 > 0 }.min() ?? 0) - 0.32) < 0.001)
        let confidence = try #require(tensors.tensor("confidence"))
        #expect(confidence.shape == [60, 80] && [UInt8](confidence.bytes) == [0, 1] + [UInt8](repeating: 2, count: 4798))
        let food = try #require(tensors.tensor("food"))
        #expect(food.shape == [120, 160] && food.bytes == capture.modelOutputs?.foods.top.classes)
        let plane = try #require(tensors.tensor("plane")?.floats)
        #expect(zip(plane, [0, 0, -1, 0.35]).allSatisfy { abs($0 - $1) < 1e-4 })
        #expect(tensors.tensor("lens")?.floats == [58, 58, 40, 30])
    }

    @Test func aCaptureWithNoUsableDepthGivesNoShape() async throws {
        var (without, doubtful) = (try await capture([Self.rice]), try await capture([Self.rice]))
        without.input.top.depth = nil
        doubtful.input.top.depth?.confidence = Data(repeating: 1, count: TestCapture.depthSize.count)
        for capture in [without, doubtful] { try await record(capture, weighed: [("white_rice", 150)]) }
        #expect(try await derive() == ["no usable depth": 2])
        #expect(!file("shape").isThere && file("labels/\(without.input.attempt)/photo.png").isThere)
    }

    // MARK: What is left out

    @Test func aStubsCaptureIsLeftOut() async throws {
        for index in 0..<3 {
            var sources = [ModelSource](repeating: .bundled, count: 3)
            sources[index] = .stub
            let id = UUID()
            try await phone.attempt(id, weighed: TestFoods.weighed(id, carbohydrate: 30), sources: sources)
        }
        #expect(try await derive() == ["stub model": 3])
        #expect(try samples().isEmpty && !file("labels").isThere && !file("shape").isThere)
    }

    @Test func aCaptureWithALabelSourceAndNoBundleIsCounted() async throws {
        let capture = try await capture([Self.rice, Self.chips])
        func again() -> AttemptRecord {
            var capture = capture
            capture.input.attempt = UUID()
            return capture
        }
        let weighed = again()
        try await record(weighed, hasBundle: false, weighed: [("white_rice", 150)])
        try await record(again(), hasBundle: false, corrections: [Self.relabel(1, "pasta")])
        try await record(again(), hasBundle: false, remote: answer([Self.named(1, "nuts"), Self.named(2, nil)]))
        // Nothing to label from: no source, and an answer that never came.
        try await record(again(), hasBundle: false)
        var late = TestAttempt.remote
        (late.outcome, late.answer) = (.timeout, nil)
        try await record(again(), hasBundle: false, remote: late)
        #expect(try await derive() == ["missing bundle": 3])
        // The log entry has the volumes, so the sample needs no bundle.
        #expect(try samples().map(\.capture) == [weighed.input.attempt])
        #expect(try samples().first?.volumes == measured(1, capture))
    }

    @Test func aDamagedBundleLeavesTheOthers() async throws {
        let (damaged, whole) = (try await capture([Self.rice]), try await capture([Self.rice]))
        for capture in [damaged, whole] { try await record(capture, weighed: [("white_rice", 150)]) }
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)
        try Data("no bundle".utf8).write(to: corpus.corpus[Corpus.bundle(damaged.input.attempt)])
        var derive = Derive(corpus: corpus.corpus, out: folder.url)
        let report = try derive.run()
        #expect(report.skipped.filter { $0.count > 0 }.map(\.reason) == ["damaged bundle"])
        #expect(try label(whole).regions.count == 1 && !file("labels/\(damaged.input.attempt)").isThere)
    }

    @Test func aSecondRunReplacesWhatTheFirstWrote() async throws {
        try await record(capture([Self.rice]), weighed: [("white_rice", 150)])
        for old in ["labels/old/label.json", "shape/old/shape.json", "calibration-samples.jsonl", "mine.txt"] {
            try FileManager.default.createDirectory(at: file(old).deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("old".utf8).write(to: file(old))
        }
        try await derive()
        #expect(!file("labels/old").isThere && !file("shape/old").isThere && file("mine.txt").isThere)
        #expect(try samples().count == 1)
    }

    // MARK: Its readers

    /// The Python tools the outputs are for, on this Mac's own `uv`, with no dataset but the corpus.
    @Test func theTrainingToolsReadWhatIsWritten() async throws {
        let (training, evaluation) = (try await capture([Self.rice, Self.chips]), try await capture([Self.rice, Self.peas]))
        for capture in [training, evaluation] { try await record(capture, weighed: [("white_rice", 150)], corrections: [Self.relabel(2, "pasta")]) }
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)
        for (capture, use) in [(training, CaptureUse.training), (evaluation, .evaluation)] {
            try corpus.execute("UPDATE captures SET use = '\(use.rawValue)' WHERE attempt = '\(capture.input.attempt)'")
        }
        var derive = Derive(corpus: corpus.corpus, out: folder.url)
        _ = try derive.run()

        for (tool, arguments) in [
            ("segmenter", ["--sources", "foodrec2022", "--corpus-labels"]), ("shape", ["--kind", "completion", "--sources", "nutrition5k", "--corpus-pairs"]),
        ] {
            let set = file("prepared-\(tool)")
            let said = try PythonTool.run("\(tool)/prepare.py", arguments + [folder.url.path(), "--split-seed", "1", "--out", set.path()], data: file("no data"))
            let lines = try String(contentsOf: set.appending(path: "images.jsonl"), encoding: .utf8).split(separator: "\n")
            // The two photos are the same picture, so the held-out one is left out as a copy, by the leak rule.
            #expect(lines.count == 1 && lines[0].contains("train/images/corpus_\(training.input.attempt).png"), "\(said)")
            #expect(said.contains("left out heldout/images/corpus_\(evaluation.input.attempt).png"))
            #expect(said.contains(/unreadable photo or \w+ +0/), "\(said)")
        }
        let mask = try Data(contentsOf: file("prepared-segmenter/train/masks/corpus_\(training.input.attempt).png"))
        #expect(try MealArtefacts.mask(png: mask, photo: TestCapture.size).indices == expected(training, [Self.rice: Self.rice, Self.chips: 2]))
        let target = try TensorFile(Data(contentsOf: file("prepared-shape/train/targets/corpus_\(training.input.attempt).tensors")))
        #expect(target.tensor("coarse")?.shape == [60, 80] && target.tensor("readings")?.bytes == Data(repeating: 1, count: 4800))
        // The target is one the estimator measures, with the phone's own volume.
        let volumes = try ShapeTarget(target).volumes
        #expect(try abs((volumes[Self.rice] ?? 0) - #require(measured(1, training)["depth"])) < 0.5)
    }
}
