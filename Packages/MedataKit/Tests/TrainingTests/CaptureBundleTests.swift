import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Platform
import Testing
import UniformTypeIdentifiers
@testable import Estimation
@testable import Training

/// `CaptureBundle`: what a bundle holds and what its reader refuses (training 11.2, 11.3, 11.7).
final class CaptureBundleTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "CaptureBundleTests-\(UUID())", directoryHint: .isDirectory)
    private let record = TestAttempt.record()

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func file(_ name: String = UUID().uuidString) -> URL {
        directory.appending(path: name)
    }

    private func written(_ record: AttemptRecord) throws -> URL {
        let file = file()
        try CaptureBundle.write(record, to: file)
        return file
    }

    // MARK: what it holds

    @Test func everyRowOfTheDesignsTableIsAnEntryWithTheBytesTheAttemptHeld() throws {
        let (manifest, entries) = try CaptureBundle.unpack(try written(record))
        let (input, outputs) = (record.input, try #require(record.modelOutputs))
        let oblique = try #require(input.oblique)

        #expect(manifest.entries.map(\.name) == [
            "input.json",
            "blobs/oblique.depth.confidence", "blobs/oblique.depth.millimetres", "blobs/oblique.photo",
            "blobs/top.depth.confidence", "blobs/top.depth.millimetres", "blobs/top.photo",
            "outputs.json",
            "outputs/foods-oblique.tensors", "outputs/foods-top.tensors", "outputs/segmenter-oblique.tensors", "outputs/segmenter-top.tensors",
            "outputs/volume/completion", "outputs/volume/reconstruction", "outputs/volume/stereo",
            "food-database.json", "estimate-order.json", "result.json",
        ])
        #expect(entries["blobs/top.photo"] == input.top.photo && entries["blobs/oblique.photo"] == oblique.photo)
        #expect(entries["blobs/top.depth.millimetres"] == input.top.depth?.millimetres)
        #expect(entries["blobs/oblique.depth.confidence"] == oblique.depth?.confidence)
        for (name, blob) in try #require(outputs.volume).blobs {
            #expect(entries["outputs/volume/\(name)"] == blob, "\(name)")
        }
        #expect(entries["food-database.json"] == record.context.foodDatabase)

        let scores = try TensorFile(#require(entries["outputs/segmenter-top.tensors"]))
        #expect(scores.tensors.map(\.name) == ["scores"])
        #expect(scores.tensor("scores")?.type == .float16)
        #expect(scores.tensor("scores")?.shape == [FoodList.classCount, TestAttempt.mapSize.height, TestAttempt.mapSize.width])
        #expect(scores.tensor("scores")?.halves == outputs.top.scores)
        let mask = try TensorFile(#require(entries["outputs/foods-oblique.tensors"])).tensor("classes")
        #expect(mask?.type == .uint8 && mask?.shape == [TestAttempt.mapSize.height, TestAttempt.mapSize.width])
        #expect(mask?.bytes == outputs.foods.oblique?.classes)
    }

    @Test func theManifestNamesTheAttemptItsVersionsAndEveryEntrysSizeAndChecksum() throws {
        let (manifest, entries) = try CaptureBundle.unpack(try written(record))
        #expect(manifest.format == 1 && manifest.attempt == record.input.attempt && manifest.time == TestAttempt.takenAt)
        #expect(manifest.buildStamp == record.context.buildStamp && manifest.path == .twoView && manifest.result == .estimate)
        #expect(manifest.models == [
            RecordedModel(.segmenter, .bundled, "seg-1"), RecordedModel(.reconstruction, .bundled, "rec-2"), RecordedModel(.depthCompletion, .bundled, "pda-3"),
        ])
        #expect(manifest.foodListVersion == FoodList.version && manifest.foodDatabaseEdition == "edition-7")

        #expect(Set(manifest.entries.map(\.name)) == Set(entries.keys))
        for entry in manifest.entries {
            let data = try #require(entries[entry.name])
            #expect(entry.bytes == data.count, "\(entry.name)")
            #expect(entry.sha256 == SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), "\(entry.name)")
        }
    }

    @Test func aBundleReadsBackAsTheAttemptsInputOutputsDatabaseOrderAndResult() throws {
        let read = try CaptureBundle(contentsOf: try written(record))
        #expect(read.input == record.input)
        #expect(read.modelOutputs == record.modelOutputs)
        #expect(read.outcome == record.outcome)
        #expect(read.foodDatabase == record.context.foodDatabase)
        #expect(read.order == record.context.order)
    }

    @Test func aRefusalAndAnErrorAreBundlesToo() throws {
        let refused = TestAttempt.record { .refused(.noScale, partial: $0) }
        let first = try CaptureBundle(contentsOf: try written(refused))
        #expect(first.manifest.result == .refusal && first.outcome == refused.outcome && first.modelOutputs == refused.modelOutputs)

        // A 1-view attempt with no depth whose model stage failed: the photo is its one binary input.
        var failed = TestAttempt.record { _ in .failed(kind: "segmenter.failed", partial: nil) }
        failed.modelOutputs = nil
        failed.input.path = .oneView
        failed.input.oblique = nil
        failed.input.card = nil
        failed.input.top.depth = nil
        let second = try CaptureBundle(contentsOf: try written(failed))
        #expect(second.manifest.result == .error && second.manifest.models.isEmpty)
        #expect(second.manifest.entries.map(\.name) == ["input.json", "blobs/top.photo", "food-database.json", "estimate-order.json", "result.json"])
        #expect(second.input == failed.input && second.modelOutputs == nil && second.outcome == failed.outcome)
    }

    /// A kept input, and a capture sent to the phone runner (11.8, 18.1).
    @Test func aBundleOfAnInputAloneHasItsContextNoModelOutputAndTheErrorInterrupted() throws {
        let file = file()
        try CaptureBundle.write(record.input, context: record.context, to: file)
        let read = try CaptureBundle(contentsOf: file)
        #expect(read.input == record.input && read.context == record.context)
        #expect(read.modelOutputs == nil && read.outcome == .failed(kind: "interrupted", partial: nil))
        #expect(read.manifest.attempt == record.input.attempt && read.manifest.result == .error && read.manifest.models.isEmpty)
        #expect(!read.manifest.entries.contains { $0.name.hasPrefix("outputs") })
    }

    /// 11.2: with no other file, the estimate worked out again is the phone's.
    @Test func aReplayFromTheBundleAloneGivesTheRecordedResult() async throws {
        let size = PixelSize(width: 64, height: 48)
        let context = try #require(CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let photo = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(photo, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        let lens = LensParameters(fx: 47, fy: 47, cx: 32, cy: 24, size: size)
        // Food 20 mm high where the stub segmenter sees its disc, on a surface 350 mm away.
        let distances = (0..<size.count).map { index in
            hypot(Double(index % size.width) - 31.5, Double(index / size.width) - 23.5) < 12 ? Float(330) : 350
        }
        let input = CaptureInput(
            attempt: UUID(), path: .oneView,
            top: CapturedFrame(
                role: .topDown, takenAt: TestAttempt.takenAt, photo: photo as Data, size: size, lens: lens,
                pose: CameraPose(worldFromCamera: .rotation(about: Vector3(1, 0, 0), degrees: 90, translation: Vector3(0, 350, 0))),
                depth: DepthMap(size: size, lens: lens, millimetres: distances, confidence: Array(repeating: 2, count: size.count)),
                sessionGeneration: 1, displayOrientation: .right
            ),
            oblique: nil, card: nil, settings: CaptureSettings(path: .oneView, hasDepthSensor: true, obliqueTiltUnlocked: false)
        )
        let made = await Estimator(models: StubModels(), foodDatabase: TestFoods.database, order: .default).run(input)
        guard case .estimate = made.outcome else {
            Issue.record("the attempt gave no estimate to replay: \(made.outcome)")
            return
        }

        let bundle = try CaptureBundle(contentsOf: try written(made))
        let replay = Estimator(models: StubModels(), foodDatabase: try FoodDatabase.decode(bundle.foodDatabase), order: bundle.order)
        #expect(replay.estimate(bundle.input, try #require(bundle.modelOutputs)) == made.outcome)
        #expect(bundle.outcome == made.outcome)
    }

    // MARK: what it does not hold (11.7)

    @Test func nothingInABundleOfAFullAttemptIsACredentialAGlucoseValueOrAnInsulinValue() throws {
        let (manifest, entries) = try CaptureBundle.unpack(try written(record))
        func keys(in value: Any) -> [String] {
            switch value {
            case let object as [String: Any]: object.flatMap { [$0.key] + keys(in: $0.value) }
            case let list as [Any]: list.flatMap(keys)
            default: []
            }
        }
        var found = try keys(in: JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)))
        for (name, data) in entries where name.hasSuffix(".json") {
            found += try keys(in: JSONSerialization.jsonObject(with: data))
        }
        // The walk reaches the keys within the entries.
        #expect(Set(["attempt", "sessionGeneration", "chosenMethod", "segmenterInputSide"]).isSubset(of: found))
        let barred = ["glucose", "mmol", "insulin", "dose", "units", "bolus", "credential", "password", "secret", "token", "apikey", "email", "account", "pairing"]
        for key in Set(found) {
            #expect(!barred.contains { key.lowercased().contains($0) }, "\(key)")
        }
        // The remote request's record, with its answer, stays out too.
        #expect(!entries.values.contains { $0.range(of: Data("anthropic".utf8)) != nil })
    }

    // MARK: what the reader refuses

    @Test func aBundleCutShortAnywhereIsRefused() throws {
        let whole = try Data(contentsOf: try written(record))
        for length in [0, 1, 40, whole.count / 4, whole.count / 2, whole.count - 200, whole.count - 1] {
            let cut = file()
            try whole.prefix(length).write(to: cut)
            #expect(throws: (any Error).self, "\(length) of \(whole.count) bytes") { try CaptureBundle(contentsOf: cut) }
        }
    }

    @Test func anArchiveThatIsNotWhatItsManifestListsIsRefused() throws {
        let (listed, held) = try CaptureBundle.unpack(try written(record))
        let entries = listed.entries.map { CaptureBundle.Entry(name: $0.name, pieces: [held[$0.name] ?? Data()]) }
        let manifest = CaptureBundle.Entry(name: "manifest.json", pieces: [try JSONEncoder().encode(listed)])
        func read(_ entries: [CaptureBundle.Entry]) throws -> CaptureBundle {
            let file = file()
            try CaptureBundle.pack(entries, to: file)
            return try CaptureBundle(contentsOf: file)
        }
        // The same entries, packed the same way, are read.
        #expect(try read([manifest] + entries).input == record.input)

        for index in entries.indices {
            var changed = entries
            // One bit, so that the size is the listed one.
            changed[index].pieces[0][changed[index].pieces[0].startIndex] ^= 1
            #expect(throws: CaptureBundle.Malformed.self, "\(entries[index].name) changed") { try read([manifest] + changed) }
            var missing = entries
            missing.remove(at: index)
            #expect(throws: CaptureBundle.Malformed.self, "\(entries[index].name) missing") { try read([manifest] + missing) }
        }
        var longer = entries
        longer[1].pieces.append(Data([0]))
        #expect(throws: CaptureBundle.Malformed.self) { try read([manifest] + longer) }
        #expect(throws: CaptureBundle.Malformed.self) { try read([manifest] + entries + [.init(name: "more", pieces: [Data([1])])]) }
        #expect(throws: CaptureBundle.Malformed.self) { try read(entries) }

        var later = listed
        later.format = 2
        #expect(throws: CaptureBundle.Malformed.self) { try read([.init(name: "manifest.json", pieces: [try JSONEncoder().encode(later)])] + entries) }
    }

    // MARK: writing

    @Test func aFileThatIsThereIsNotWrittenOver() throws {
        let file = try written(record)
        let before = try Data(contentsOf: file)
        #expect(throws: (any Error).self) { try CaptureBundle.write(TestAttempt.record(), to: file) }
        #expect(try Data(contentsOf: file) == before)
    }

    /// Time that runs out in the background ends a write by cancelling its task (11.5).
    @Test func aCancelledTaskEndsTheWrite() async throws {
        let (record, file) = (record, file())
        let write = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try CaptureBundle.write(record, to: file)
        }
        await #expect(throws: CancellationError.self) { try await write.value }
        #expect(throws: (any Error).self) { try CaptureBundle(contentsOf: file) }
    }
}
