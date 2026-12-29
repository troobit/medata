import CoreML
import CoreVideo
import Foundation
import Platform
import Testing
@testable import Estimation

/// The Core ML wrappers and the bundled provider (estimation design: Segmenter, Shape models,
/// Model sources). The models are made in the test: what each declares, and its answer to a
/// prediction.
struct CoreMLModelTests {
    // MARK: the segmenter

    @Test func theSegmentersInputSideIsReadFromTheModelsConstraint() throws {
        let segmenter = try CoreMLSegmenter(FakeModel.segmenter(side: 9))
        #expect(segmenter.inputSide == 9)
        #expect(try CoreMLSegmenter(FakeModel.segmenter(side: 641)).inputSide == 641)
    }

    @Test func aRowPaddedOutputIsReadThroughItsStrides() async throws {
        // Every class of 4 × 4, each row padded to 6 values, the padding filled with a score no class has.
        let (side, padded) = (4, 6)
        let recorded = Recorder<[String]>()
        let model = FakeModel.segmenter(side: side) { input in
            recorded.add(Array(input.featureNames).sorted())
            let output = try TestArray.make(
                shape: [1, FoodList.classCount, side, side], strides: [FoodList.classCount * side * padded, side * padded, padded, 1], fill: 999
            ) { index in
                Float(index[1]) + Float(index[2] * 4 + index[3]) / 16
            }
            return try MLDictionaryFeatureProvider(dictionary: ["scores": output])
        }
        let segmenter = try CoreMLSegmenter(model)
        // A photo twice as wide as it is high fills the top half of the square.
        let photo = DecodedPhoto(size: PixelSize(width: 8, height: 4), rgb: [UInt8](repeating: 50, count: 96))
        let scores = try await segmenter.scores(for: Letterbox.make(photo, side: side))

        #expect(recorded.all == [["input"]])
        #expect(scores.classes == FoodList.classCount)
        #expect(scores.size == PixelSize(width: 4, height: 2))
        #expect(scores.photo == photo.size)
        for index in 0..<FoodList.classCount {
            for y in 0..<2 {
                for x in 0..<4 {
                    #expect(scores.score(class: index, x: x, y: y) == Float16(index) + Float16(y * 4 + x) / 16)
                }
            }
        }
    }

    @Test func theSegmentersInputIsTheLetterboxedPhotoInTheDeclaredForm() async throws {
        let side = 4
        let seen = Recorder<[Float]>()
        let model = FakeModel.segmenter(side: side) { input in
            let array = try #require(input.featureValue(for: "input")?.multiArrayValue)
            seen.add((0..<array.count).map { array[$0].floatValue })
            return try MLDictionaryFeatureProvider(dictionary: ["scores": TestArray.make(shape: [1, FoodList.classCount, side, side]) { _ in 0 }])
        }
        let photo = DecodedPhoto(size: PixelSize(width: 8, height: 4), rgb: TestPhoto.gradient(width: 8, height: 4))
        let letterboxed = Letterbox.make(photo, side: side)
        _ = try await CoreMLSegmenter(model).scores(for: letterboxed)
        let values = try #require(seen.all.first)
        #expect(values.count == letterboxed.values.count)
        // The declared type is 16-bit float.
        #expect(values == letterboxed.values.map { Float(Float16($0)) })
    }

    @Test func aSegmenterWithNoVersionIsRefused() {
        var model = FakeModel.segmenter(side: 9)
        model.declared.metadata[ModelMetadata.version] = nil
        #expect(throws: ModelRefusal(role: .segmenter, reason: .noVersion)) { try CoreMLSegmenter(model) }
        model.declared.metadata[ModelMetadata.version] = ""
        #expect(throws: ModelRefusal(role: .segmenter, reason: .noVersion)) { try CoreMLSegmenter(model) }
    }

    @Test func aSegmenterWithOneClassTooFewIsRefused() {
        let model = FakeModel.segmenter(side: 9, classes: FoodList.classCount - 1)
        #expect(throws: ModelRefusal(role: .segmenter, reason: .classCount)) { try CoreMLSegmenter(model) }
    }

    @Test func aSegmenterForAnotherFoodListIsRefused() throws {
        var model = FakeModel.segmenter(side: 9)
        model.declared.metadata[ModelMetadata.foodListVersion] = "2026-01-01.1"
        #expect(throws: ModelRefusal(role: .segmenter, reason: .foodList)) { try CoreMLSegmenter(model) }
        model.declared.metadata[ModelMetadata.foodListVersion] = nil
        #expect(throws: ModelRefusal(role: .segmenter, reason: .foodList)) { try CoreMLSegmenter(model) }

        // The food list the build's food database was made for is checked as well.
        let current = FakeModel.segmenter(side: 9)
        #expect(throws: ModelRefusal(role: .segmenter, reason: .foodList)) {
            try CoreMLSegmenter(current, foodDatabaseFoodList: "2026-01-01.1")
        }
        _ = try CoreMLSegmenter(current, foodDatabaseFoodList: FoodList.version)
    }

    @Test func theSegmentersIdentityIsBundledWithTheVersionAndItsLicenceIsTheRecordItCarries() throws {
        let segmenter = try CoreMLSegmenter(FakeModel.segmenter(side: 9))
        #expect(segmenter.identity == ModelIdentity(source: .bundled, version: "a1b2c3d4e5f6"))
        #expect(segmenter.foodListVersion == FoodList.version)
        #expect(segmenter.licence == FakeModel.licence)
    }

    // MARK: the reconstruction model

    @Test func aReconstructionModelWithNoVersionNoThresholdOrNotOneDepthChannelIsRefused() {
        var model = FakeModel.reconstruction()
        model.declared.metadata[ModelMetadata.version] = nil
        #expect(throws: ModelRefusal(role: .reconstruction, reason: .noVersion)) { try CoreMLReconstruction(model) }

        model = FakeModel.reconstruction()
        model.declared.metadata[ModelMetadata.scaleThreshold] = nil
        #expect(throws: ModelRefusal(role: .reconstruction, reason: .noThreshold)) { try CoreMLReconstruction(model) }
        model.declared.metadata[ModelMetadata.scaleThreshold] = "high"
        #expect(throws: ModelRefusal(role: .reconstruction, reason: .noThreshold)) { try CoreMLReconstruction(model) }

        model = FakeModel.reconstruction()
        model.declared.outputs["depth"] = .array(shape: [1, 2, 4, 4], type: .float32)
        #expect(throws: ModelRefusal(role: .reconstruction, reason: .output)) { try CoreMLReconstruction(model) }
        model.declared.outputs["depth"] = nil
        #expect(throws: ModelRefusal(role: .reconstruction, reason: .output)) { try CoreMLReconstruction(model) }
    }

    @Test func theReconstructionIsInMillimetresAtTheOutputsSizeWithTheLensScaledToIt() async throws {
        // The photo is 8 × 4; the model takes 4 × 4 and answers at 2 × 2, so the photo's part is 2 × 1.
        let model = FakeModel.reconstruction(input: PixelSize(width: 4, height: 4)) { _ in
            try MLDictionaryFeatureProvider(dictionary: [
                "depth": TestArray.make(shape: [1, 1, 2, 2]) { index in [0.25, 0.5, 9, 9][index[2] * 2 + index[3]] },
                "reliability": TestArray.make(shape: [1]) { _ in 0.75 },
            ])
        }
        let reconstruction = try await CoreMLReconstruction(model).reconstruct(photo: TestPhoto.png(width: 8, height: 4), lens: Self.lens)
        #expect(reconstruction.depth.size == PixelSize(width: 2, height: 1))
        #expect(reconstruction.depth.lens == Self.lens.scaled(to: PixelSize(width: 2, height: 1)))
        #expect(reconstruction.depth.distances == [250, 500])
        #expect(reconstruction.reliability == 0.75)
    }

    @Test func focalIsGivenOnlyWhereTheModelDeclaresIt() async throws {
        let seen = Recorder<[String: Double]>()
        func model(focal: Bool) -> FakeModel {
            var model = FakeModel.reconstruction(input: PixelSize(width: 4, height: 4)) { input in
                var inputs: [String: Double] = [:]
                for name in input.featureNames {
                    inputs[name] = input.featureValue(for: name)?.multiArrayValue?[0].doubleValue ?? 0
                }
                seen.add(inputs)
                return try FakeModel.depthAnswer(side: 4, reliability: 1)
            }
            if !focal { model.declared.inputs["focal"] = nil }
            return model
        }
        _ = try await CoreMLReconstruction(model(focal: true)).reconstruct(photo: TestPhoto.png(width: 8, height: 4), lens: Self.lens)
        _ = try await CoreMLReconstruction(model(focal: false)).reconstruct(photo: TestPhoto.png(width: 8, height: 4), lens: Self.lens)
        // fx in pixels of the image the model takes: the photo's 6 at half its width.
        #expect(seen.all.map { $0.keys.sorted() } == [["focal", "image"], ["image"]])
        #expect(seen.all.first?["focal"] == 3)
    }

    @Test func reliabilityIsOneLessTheFocalLengthsShareOffFlooredAtZero() async throws {
        // As the exported package gives it: 1 − |f_model − f_phone| ÷ f_phone, from its own
        // estimate and the focal length it was given, which is 3 here.
        func reliability(modelFocal: Double) async throws -> Double {
            let model = FakeModel.reconstruction(input: PixelSize(width: 4, height: 4)) { input in
                let phone = try #require(input.featureValue(for: "focal")?.multiArrayValue)[0].doubleValue
                return try FakeModel.depthAnswer(side: 4, reliability: max(0, 1 - abs(modelFocal - phone) / phone))
            }
            return try await CoreMLReconstruction(model).reconstruct(photo: TestPhoto.png(width: 8, height: 4), lens: Self.lens).reliability
        }
        #expect(try await reliability(modelFocal: 3) == 1)
        #expect(abs(try await reliability(modelFocal: 2.4) - 0.8) < 1e-6)
        #expect(try await reliability(modelFocal: 6.6) == 0)
    }

    @Test func aReliabilityOutsideZeroToOneIsHeldToIt() async throws {
        for (given, kept) in [(-0.3, 0.0), (1.4, 1.0)] {
            let model = FakeModel.reconstruction(input: PixelSize(width: 4, height: 4)) { _ in try FakeModel.depthAnswer(side: 4, reliability: given) }
            #expect(try await CoreMLReconstruction(model).reconstruct(photo: TestPhoto.png(width: 8, height: 4), lens: Self.lens).reliability == kept)
        }
    }

    @Test func thePhotoIsScaledToTheInputWithItsAspectKeptAtTheTopLeftAndBlackElsewhere() async throws {
        let seen = Recorder<[[UInt8]]>()
        let model = FakeModel.reconstruction(input: PixelSize(width: 2, height: 2)) { input in
            let buffer = try #require(input.featureValue(for: "image")?.imageBufferValue)
            seen.add(TestPixels.rgb(buffer))
            return try FakeModel.depthAnswer(side: 2, reliability: 1)
        }
        // Four columns of grey 0, 100, 200, 60 halve to the means of each pair.
        let row: [UInt8] = [0, 100, 200, 60].flatMap { [$0, $0, $0] }
        let photo = try TestPhoto.encode(row + row, width: 4, height: 2, type: "public.png")
        let lens = LensParameters(fx: 3, fy: 3, cx: 2, cy: 1, size: PixelSize(width: 4, height: 2))
        _ = try await CoreMLReconstruction(model).reconstruct(photo: photo, lens: lens)

        let pixels = try #require(seen.all.first)
        #expect(pixels.count == 4)
        #expect(pixels[0] == [50, 50, 50])
        #expect(pixels[1] == [130, 130, 130])
        #expect(pixels[2] == [0, 0, 0])
        #expect(pixels[3] == [0, 0, 0])
    }

    @Test func theReconstructionModelsIdentityThresholdAndLicenceComeFromItsMetadata() throws {
        let model = try CoreMLReconstruction(FakeModel.reconstruction())
        #expect(model.identity == ModelIdentity(source: .bundled, version: "a1b2c3d4e5f6"))
        #expect(model.scaleThreshold == 0.62)
        #expect(model.licence == FakeModel.licence)
    }

    // MARK: the depth-completion model

    @Test func aDepthCompletionModelWithNoVersionIsRefused() {
        var model = FakeModel.depthCompletion()
        model.declared.metadata[ModelMetadata.version] = nil
        #expect(throws: ModelRefusal(role: .depthCompletion, reason: .noVersion)) { try CoreMLDepthCompletion(model) }
    }

    @Test func thePromptIsTheSensorsDepthInMetresAtItsOwnSizeEveryReadingWhateverItsConfidence() async throws {
        let seen = Recorder<(shape: [Int], values: [Float])>()
        let model = FakeModel.depthCompletion(input: PixelSize(width: 4, height: 4)) { input in
            let prompt = try #require(input.featureValue(for: "prompt")?.multiArrayValue)
            seen.add((prompt.shape.map(\.intValue), (0..<prompt.count).map { prompt[$0].floatValue }))
            return try MLDictionaryFeatureProvider(dictionary: ["depth": TestArray.make(shape: [1, 1, 4, 4]) { _ in 0.4 }])
        }
        let depthSize = PixelSize(width: 3, height: 2)
        let depth = DepthMap(
            size: depthSize, lens: Self.lens.scaled(to: depthSize), millimetres: [300, 310, 320, 330, 340, 350], confidence: [2, 1, 0, 2, 0, 1]
        )
        let image = try await CoreMLDepthCompletion(model).complete(photo: TestPhoto.png(width: 8, height: 4), lens: Self.lens, depth: depth)

        let prompt = try #require(seen.all.first)
        #expect(prompt.shape == [1, 1, 2, 3])
        #expect(zip(prompt.values, [0.30, 0.31, 0.32, 0.33, 0.34, 0.35]).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(image.size == PixelSize(width: 4, height: 2))
        #expect(image.lens == Self.lens.scaled(to: PixelSize(width: 4, height: 2)))
        #expect(image.distances.allSatisfy { abs($0 - 400) < 1e-3 })
    }

    @Test func theDepthCompletionModelsIdentityAndLicenceComeFromItsMetadata() throws {
        let model = try CoreMLDepthCompletion(FakeModel.depthCompletion())
        #expect(model.identity == ModelIdentity(source: .bundled, version: "a1b2c3d4e5f6"))
        #expect(model.licence == FakeModel.licence)
    }

    // MARK: the provider

    @Test func aShapeModelWithNoFileIsNoneAndThatIsNoFailure() throws {
        let provider = BundledModels(
            segmenter: Self.file("Segmenter"), reconstruction: nil, depthCompletion: nil, foodDatabaseFoodList: FoodList.version, load: Self.load([:])
        )
        #expect(try provider.reconstruction() == nil)
        #expect(try provider.depthCompletion() == nil)
        #expect(try provider.segmenter().identity.source == .bundled)
    }

    @Test func aModelThatFailsItsChecksAndAMissingSegmenterAreThrowsFromTheirCalls() {
        var noVersion = FakeModel.reconstruction()
        noVersion.declared.metadata[ModelMetadata.version] = nil
        var completionNoVersion = FakeModel.depthCompletion()
        completionNoVersion.declared.metadata[ModelMetadata.version] = nil
        let failing = BundledModels(
            segmenter: Self.file("Segmenter"), reconstruction: Self.file("Reconstruction"), depthCompletion: Self.file("DepthCompletion"),
            foodDatabaseFoodList: FoodList.version,
            load: Self.load(["Segmenter": FakeModel.segmenter(side: 9, classes: FoodList.classCount - 1), "Reconstruction": noVersion, "DepthCompletion": completionNoVersion])
        )
        #expect(throws: ModelRefusal(role: .segmenter, reason: .classCount)) { try failing.segmenter() }
        #expect(throws: ModelRefusal(role: .reconstruction, reason: .noVersion)) { try failing.reconstruction() }
        #expect(throws: ModelRefusal(role: .depthCompletion, reason: .noVersion)) { try failing.depthCompletion() }

        let missing = BundledModels(segmenter: nil, reconstruction: nil, depthCompletion: nil, foodDatabaseFoodList: nil, load: Self.load([:]))
        #expect(throws: ModelRefusal(role: .segmenter, reason: .missing)) { try missing.segmenter() }
    }

    @Test func theSegmenterIsLoadedOnceAndEachShapeModelAtEachCallWithItsOwnComputeUnits() throws {
        let loads = Recorder<(String, MLComputeUnits)>()
        let provider = BundledModels(
            segmenter: Self.file("Segmenter"), reconstruction: Self.file("Reconstruction"), depthCompletion: Self.file("DepthCompletion"),
            foodDatabaseFoodList: FoodList.version
        ) { url, configuration in
            loads.add((url.deletingPathExtension().lastPathComponent, configuration.computeUnits))
            return try Self.load([:])(url, configuration)
        }
        _ = try provider.segmenter()
        _ = try provider.segmenter()
        _ = try provider.reconstruction()
        _ = try provider.reconstruction()
        _ = try provider.depthCompletion()
        #expect(loads.all.map(\.0) == ["Segmenter", "Reconstruction", "Reconstruction", "DepthCompletion"])
        #expect(loads.all[0].1 == CoreMLSegmenter.configuration.computeUnits)
        #expect(loads.all[1].1 == CoreMLReconstruction.configuration.computeUnits)
        #expect(loads.all[3].1 == CoreMLDepthCompletion.configuration.computeUnits)
    }

    /// On every unit Depth Pro takes more memory than iOS gives the app (estimation Q71).
    @Test func theReconstructionModelRunsOnTheCPUAlone() {
        #expect(CoreMLReconstruction.configuration.computeUnits == .cpuOnly)
    }

    /// Its package is in 32 bits, and loaded at each estimate it is quickest there (training Q82).
    @Test func theDepthCompletionModelRunsOnTheCPUAlone() {
        #expect(CoreMLDepthCompletion.configuration.computeUnits == .cpuOnly)
    }

    /// What the launch line names.
    @Test func theModelsThereAreAreNamedByTheVersionsInTheirMetadata() {
        func model(_ model: FakeModel, _ version: String?) -> FakeModel {
            var model = model
            model.declared.metadata[ModelMetadata.version] = version
            return model
        }
        func identities(_ models: [String: FakeModel]) -> [RecordedModel] {
            func file(_ name: String) -> URL? { models[name] == nil ? nil : Self.file(name) }
            return BundledModels(
                segmenter: file("Segmenter"), reconstruction: file("Reconstruction"), depthCompletion: file("DepthCompletion"),
                foodDatabaseFoodList: FoodList.version, load: Self.load(models)
            ).identities
        }
        let segmenter = model(.segmenter(side: 9), "seg-1")
        #expect(identities([:]) == [])
        #expect(identities(["Segmenter": segmenter]) == [RecordedModel(.segmenter, .bundled, "seg-1")])
        #expect(identities(["Segmenter": segmenter, "Reconstruction": model(.reconstruction(), "rec-2"), "DepthCompletion": model(.depthCompletion(), "pda-3")])
            == [RecordedModel(.segmenter, .bundled, "seg-1"), RecordedModel(.reconstruction, .bundled, "rec-2"), RecordedModel(.depthCompletion, .bundled, "pda-3")])
        #expect(identities(["Segmenter": model(.segmenter(side: 9), nil), "Reconstruction": model(.reconstruction(), "rec-2")])
            == [RecordedModel(.reconstruction, .bundled, "rec-2")])
    }

    @Test func theSegmenterIsCheckedAgainstTheFoodDatabasesFoodList() {
        let provider = BundledModels(
            segmenter: Self.file("Segmenter"), reconstruction: nil, depthCompletion: Self.file("DepthCompletion"), foodDatabaseFoodList: "2026-01-01.1",
            load: Self.load([:])
        )
        #expect(throws: ModelRefusal(role: .segmenter, reason: .foodList)) { try provider.segmenter() }
    }

    // MARK: support

    private static let lens = LensParameters(fx: 6, fy: 6, cx: 4, cy: 2, size: PixelSize(width: 8, height: 4))

    private static func file(_ name: String) -> URL {
        URL(filePath: "/models/\(name).mlmodelc")
    }

    /// Gives the named fake for a file, or a model that passes its checks.
    private static func load(_ models: [String: FakeModel]) -> BundledModels.Load {
        { url, _ in
            let name = url.deletingPathExtension().lastPathComponent
            if let model = models[name] { return model }
            switch name {
            case "Segmenter": return FakeModel.segmenter(side: 9)
            case "Reconstruction": return FakeModel.reconstruction()
            default: return FakeModel.depthCompletion()
            }
        }
    }
}

/// A Core ML model made in a test: what it declares, and its answer to each prediction.
struct FakeModel: CoreMLModel {
    var declared: DeclaredModel
    var answer: @Sendable (any MLFeatureProvider) throws -> any MLFeatureProvider

    func prediction(from input: any MLFeatureProvider) async throws -> any MLFeatureProvider {
        try answer(input)
    }

    static let licence = LicenceRecord(
        sources: [.init(name: "Food photos", kind: "dataset", version: "1", licence: "CC-BY-4.0", attribution: "Food photos, CC BY 4.0")],
        strictest: ["CC-BY-4.0"]
    )

    private static var metadata: [String: String] {
        let licence = String(decoding: (try? JSONEncoder().encode(licence)) ?? Data(), as: UTF8.self)
        return [ModelMetadata.version: "a1b2c3d4e5f6", ModelMetadata.licenceRecord: licence]
    }

    private static let unanswered: @Sendable (any MLFeatureProvider) throws -> any MLFeatureProvider = { _ in
        throw CancellationError()
    }

    static func segmenter(
        side: Int, classes: Int = FoodList.classCount, answer: @escaping @Sendable (any MLFeatureProvider) throws -> any MLFeatureProvider = unanswered
    ) -> FakeModel {
        var metadata = metadata
        metadata[ModelMetadata.foodListVersion] = FoodList.version
        return FakeModel(
            declared: DeclaredModel(
                metadata: metadata, inputs: ["input": .array(shape: [1, 3, side, side], type: .float16)],
                outputs: ["scores": .array(shape: [1, classes, side, side], type: .float16)]
            ),
            answer: answer
        )
    }

    static func reconstruction(
        input: PixelSize = PixelSize(width: 4, height: 4), answer: @escaping @Sendable (any MLFeatureProvider) throws -> any MLFeatureProvider = unanswered
    ) -> FakeModel {
        var metadata = metadata
        metadata[ModelMetadata.scaleThreshold] = "0.62"
        return FakeModel(
            declared: DeclaredModel(
                metadata: metadata, inputs: ["image": .image(input), "focal": .array(shape: [1], type: .float32)],
                outputs: ["depth": .array(shape: [1, 1, input.height, input.width], type: .float32), "reliability": .array(shape: [1], type: .float32)]
            ),
            answer: answer
        )
    }

    static func depthCompletion(
        input: PixelSize = PixelSize(width: 4, height: 4), answer: @escaping @Sendable (any MLFeatureProvider) throws -> any MLFeatureProvider = unanswered
    ) -> FakeModel {
        FakeModel(
            declared: DeclaredModel(
                metadata: metadata, inputs: ["image": .image(input), "prompt": .array(shape: [1, 1, 192, 256], type: .float32)],
                outputs: ["depth": .array(shape: [1, 1, input.height, input.width], type: .float32)]
            ),
            answer: answer
        )
    }

    /// A flat depth of one metre over a square output, and a reliability.
    static func depthAnswer(side: Int, reliability: Double) throws -> any MLFeatureProvider {
        try MLDictionaryFeatureProvider(dictionary: [
            "depth": TestArray.make(shape: [1, 1, side, side]) { _ in 1 },
            "reliability": TestArray.make(shape: [1]) { _ in Float(reliability) },
        ])
    }
}

/// Multi-arrays as a model gives them, with strides of the test's choosing.
enum TestArray {
    /// Float32 values from `value(index)` at every index of `shape`. With no strides given they are
    /// contiguous; any element the strides skip holds `fill`.
    static func make(shape: [Int], strides: [Int]? = nil, fill: Float = 0, value: ([Int]) -> Float) throws -> MLMultiArray {
        let strides = strides ?? shape.indices.map { shape[($0 + 1)...].reduce(1, *) }
        let count = zip(shape, strides).map { ($0 - 1) * $1 }.reduce(0, +) + 1
        let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count)
        pointer.initialize(repeating: fill, count: count)
        var index = [Int](repeating: 0, count: shape.count)
        for _ in 0..<shape.reduce(1, *) {
            pointer[zip(index, strides).map { $0 * $1 }.reduce(0, +)] = value(index)
            for axis in index.indices.reversed() {
                index[axis] += 1
                if index[axis] < shape[axis] { break }
                index[axis] = 0
            }
        }
        return try MLMultiArray(
            dataPointer: pointer, shape: shape.map { NSNumber(value: $0) }, dataType: .float32, strides: strides.map { NSNumber(value: $0) }
        ) { $0.deallocate() }
    }
}

enum TestPixels {
    /// Each pixel of a 32-bit BGRA buffer as red, green and blue, row-major.
    static func rgb(_ buffer: CVPixelBuffer) -> [[UInt8]] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let (width, height, row) = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), CVPixelBufferGetBytesPerRow(buffer))
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return [] }
        return (0..<height).flatMap { y in
            (0..<width).map { x in
                let pixel = base + y * row + x * 4
                return [pixel[2], pixel[1], pixel[0]]
            }
        }
    }
}

extension TestPhoto {
    /// A lossless photo of the given size.
    static func png(width: Int, height: Int) throws -> Data {
        try encode(gradient(width: width, height: height), width: width, height: height, type: "public.png")
    }
}

/// A real Core ML model made in the test: one layer that doubles a 1 × 1 × 2 × 3 array, with
/// metadata of the test's choosing, written as the model format's protocol buffer.
enum TinyModel {
    static let shape = [1, 1, 2, 3]

    /// Compiled, in a new temporary folder.
    static func compiled(metadata: [String: String]) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tiny-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Tiny.mlmodel")
        try specification(metadata: metadata).write(to: file)
        return try await MLModel.compileModel(at: file)
    }

    static func specification(metadata: [String: String]) -> Data {
        // ArrayFeatureType: shape (1, packed), dataType FLOAT32 (2).
        let array = Proto.message(1, Proto.packed(shape)) + Proto.varint(2, 65568)
        func feature(_ name: String) -> Data { Proto.message(1, Data(name.utf8)) + Proto.message(3, Proto.message(5, array)) }
        // Metadata.userDefined (100): one entry of key (1) and value (2) each.
        let userDefined = metadata.sorted { $0.key < $1.key }.reduce(Data()) { data, entry in
            data + Proto.message(100, Proto.message(1, Data(entry.key.utf8)) + Proto.message(2, Data(entry.value.utf8)))
        }
        let description = Proto.message(1, feature("x")) + Proto.message(10, feature("y")) + Proto.message(100, userDefined)
        // An activation layer (130), linear (5) with alpha (1) 2.
        let layer = Proto.message(1, Data("double".utf8)) + Proto.message(2, Data("x".utf8)) + Proto.message(3, Data("y".utf8))
            + Proto.message(130, Proto.message(5, Proto.float(1, 2)))
        // Exact array mapping (5), so an array keeps its four dimensions.
        let network = Proto.message(1, layer) + Proto.varint(5, 1)
        return Proto.varint(1, 4) + Proto.message(2, description) + Proto.message(500, network)
    }

    private enum Proto {
        static func key(_ field: Int, _ wire: Int) -> Data { encoded(field << 3 | wire) }

        static func encoded(_ value: Int) -> Data {
            var (value, data) = (UInt64(value), Data())
            repeat {
                data.append(UInt8(value & 0x7F) | (value > 0x7F ? 0x80 : 0))
                value >>= 7
            } while value > 0
            return data
        }

        static func varint(_ field: Int, _ value: Int) -> Data { key(field, 0) + encoded(value) }
        static func message(_ field: Int, _ body: Data) -> Data { key(field, 2) + encoded(body.count) + body }
        static func packed(_ values: [Int]) -> Data { values.reduce(Data()) { $0 + encoded($1) } }

        static func float(_ field: Int, _ value: Float) -> Data {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { key(field, 5) + Data($0) }
        }
    }
}

extension CoreMLModelTests {
    @Test func aModelCoreMLLoadsIsReadForItsMetadataAndFormsAndRuns() async throws {
        let file = try await TinyModel.compiled(metadata: [ModelMetadata.version: "a1b2c3d4e5f6", ModelMetadata.scaleThreshold: "0.5"])
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let model = try BundledModels.loadFile(file, CoreMLSegmenter.configuration)

        #expect(model.declared.metadata[ModelMetadata.version] == "a1b2c3d4e5f6")
        #expect(model.declared.metadata[ModelMetadata.scaleThreshold] == "0.5")
        #expect(model.declared.inputs == ["x": .array(shape: TinyModel.shape, type: .float32)])
        #expect(model.declared.outputs == ["y": .array(shape: TinyModel.shape, type: .float32)])

        let input = try TestArray.make(shape: TinyModel.shape) { index in Float(index[2] * 3 + index[3]) }
        let answer = try await model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["x": input]))
        let output = try #require(answer.featureValue(for: "y")?.multiArrayValue)
        let values = try #require(try output.planes(cropTo: PixelSize(width: 3, height: 2), as: Float.self))
        #expect(values.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } == [0, 2, 4, 6, 8, 10])
    }

    @MainActor @Test func theLoadChecksReadAFileWithNoWeightsAndItsFirstPredictionThrows() async throws {
        let file = try await TinyModel.compiled(metadata: [ModelMetadata.version: "a1b2c3d4e5f6"])
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.removeItem(at: file.appending(path: "model.espresso.weights"))
        let model = try BundledModels.loadFile(file, CoreMLSegmenter.configuration)

        #expect(model.declared.metadata == [ModelMetadata.version: "a1b2c3d4e5f6"])
        #expect(model.declared.inputs == ["x": .array(shape: TinyModel.shape, type: .float32)])
        #expect(model.declared.outputs == ["y": .array(shape: TinyModel.shape, type: .float32)])
        await #expect(throws: (any Error).self) { try await Self.predict(model) }
    }

    @Test func aFileThatIsNotThereIsAThrowFromTheLoadChecks() {
        let file = FileManager.default.temporaryDirectory.appending(path: "absent-\(UUID().uuidString).mlmodelc")
        #expect(throws: (any Error).self) { try BundledModels.loadFile(file, CoreMLSegmenter.configuration) }
    }

    @Test func aModelLoadsAtItsFirstPredictionAndPredictionsStartedTogetherShareTheOneLoad() async throws {
        let (loads, started, gate) = (Recorder<Int>(), Recorder<Int>(), Gate())
        let model = FileModel(declared: FakeModel.segmenter(side: 9).declared) {
            loads.add(1)
            await gate.pass()
            return { $0 }
        }
        #expect(loads.all.isEmpty)

        let predictions = (0..<2).map { number in
            Task {
                started.add(number)
                try await Self.predict(model)
            }
        }
        // Both are waiting before the load is let go on; were each to load, the second would have by then.
        while started.all.count < 2 || loads.all.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        try await Task.sleep(for: .milliseconds(50))
        gate.open()
        for prediction in predictions { try await prediction.value }
        #expect(loads.all.count == 1)

        try await Self.predict(model)
        #expect(loads.all.count == 1)
    }

    @Test func aModelLoadedAheadLoadsOnceAndItsPredictionsLoadNothing() async throws {
        let loads = Recorder<Int>()
        let model = FileModel(declared: FakeModel.segmenter(side: 9).declared) {
            loads.add(1)
            return { $0 }
        }
        try await model.load()
        #expect(loads.all.count == 1)
        try await model.load()
        try await Self.predict(model)
        #expect(loads.all.count == 1)
    }

    @Test func aLoadThatThrowsIsNotKeptAndTheNextPredictionLoadsAgain() async throws {
        struct NotRead: Error {}
        let loads = Recorder<Int>()
        let model = FileModel(declared: FakeModel.segmenter(side: 9).declared) {
            loads.add(1)
            if loads.all.count == 1 { throw NotRead() }
            return { $0 }
        }
        await #expect(throws: NotRead.self) { try await Self.predict(model) }
        try await Self.predict(model)
        try await Self.predict(model)
        #expect(loads.all.count == 2)
    }

    /// One prediction of an array of `TinyModel`'s shape, whose answer is dropped.
    private static func predict(_ model: any CoreMLModel) async throws {
        let input = try TestArray.make(shape: TinyModel.shape) { _ in 1 }
        _ = try await model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["x": input]))
    }

    /// Each type a model's output may have, with padding after each row and each channel, against
    /// each value read on its own through the strides.
    @Test(arguments: [MLMultiArrayDataType.float16, .float32, .double, .int32])
    func anOutputsValuesAreThoseReadOneByOneThroughItsStrides(type: MLMultiArrayDataType) throws {
        var random = SeededRandom(seed: 7)
        let (shape, strides) = ([1, 5, 9, 11], [1_000, 200, 16, 1])
        let array = MLMultiArray(shape: shape, dataType: type, strides: strides)
        for position in 0..<array.count {
            array[position] = NSNumber(value: type == .int32 ? Double(Int.random(in: -3_000...3_000, using: &random)) : Double.random(in: -40...40, using: &random))
        }
        let size = PixelSize(width: 7, height: 6)
        var expected: [Double] = []
        for channel in 0..<5 {
            for y in 0..<size.height {
                for x in 0..<size.width {
                    expected.append(array[[0, channel, y, x].map { NSNumber(value: $0) }].doubleValue)
                }
            }
        }
        let halves = try #require(try array.planes(cropTo: size, as: Float16.self))
        #expect(halves.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) } == expected.map { Float16(Float($0)) })
        let floats = try #require(try array.planes(cropTo: size, as: Float.self))
        #expect(floats.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } == expected.map { Float($0) })
        #expect(try array.planes(cropTo: PixelSize(width: 12, height: 6), as: Float.self) == nil)
    }
}
