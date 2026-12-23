import CoreML
import CoreVideo
import Foundation
import Platform
import Synchronization
import Testing
@testable import Estimation

/// The metadata and contracts the wrappers' tests start from; each test changes what it is about.
enum Contracts {
    static let version = "0123456789ab"
    static let licence = LicenceRecord(
        sources: [.init(name: "A dataset", kind: "dataset", version: "1", licence: "CC BY 4.0", attribution: "A dataset, its authors")],
        strictest: ["CC BY 4.0"]
    )
    static let licenceJSON = String(decoding: try! JSONEncoder().encode(licence), as: UTF8.self)

    static func segmenter(side: Int = 8, classes: Int = 36) -> ModelContract {
        ModelContract(
            inputs: ["input": .array([1, 3, side, side])], outputs: ["logits": .array([1, classes, side, side])],
            metadata: [
                "medata.modelVersion": version, "medata.foodListVersion": FoodList.version, "medata.licenceRecord": licenceJSON,
            ]
        )
    }

    /// `image` at 8 × 6, a depth output of 4 × 3, and `focal` where `takesFocal`.
    static func reconstruction(takesFocal: Bool = true, image: PixelSize = PixelSize(width: 8, height: 6), depth: [Int] = [1, 1, 3, 4]) -> ModelContract {
        ModelContract(
            inputs: takesFocal ? ["image": .image(image), "focal": .array([1])] : ["image": .image(image)],
            outputs: ["depth": .array(depth), "reliability": .array([1])],
            metadata: ["medata.modelVersion": version, "medata.scaleThreshold": "0.62", "medata.licenceRecord": licenceJSON]
        )
    }

    static func completion() -> ModelContract {
        ModelContract(
            inputs: ["image": .image(PixelSize(width: 8, height: 6)), "prompt": .array([1, 1, 3, 4])],
            outputs: ["depth": .array([1, 1, 3, 4])], metadata: ["medata.modelVersion": version, "medata.licenceRecord": licenceJSON]
        )
    }
}

/// What a wrapper gave the model, read out of the feature values.
final class Given: Sendable {
    private let state = Mutex<(arrays: [String: [Double]], shapes: [String: [Int]], images: [String: DecodedPhoto], loads: Int)>(([:], [:], [:], 0))

    var arrays: [String: [Double]] { state.withLock { $0.arrays } }
    var shapes: [String: [Int]] { state.withLock { $0.shapes } }
    var images: [String: DecodedPhoto] { state.withLock { $0.images } }
    var loads: Int { state.withLock { $0.loads } }

    /// A model file with `contract` that keeps its inputs here and answers with `answer`.
    func file(_ contract: ModelContract, _ answer: @escaping @Sendable (Given) throws -> [String: MLFeatureValue]) -> CoreMLFile {
        CoreMLFile(contract: contract) {
            self.state.withLock { $0.loads += 1 }
            return { inputs in
                for (name, value) in inputs {
                    if let array = value.multiArrayValue {
                        let values = (0..<array.count).map { array[$0].doubleValue }
                        let shape = array.shape.map(\.intValue)
                        self.state.withLock { ($0.arrays[name], $0.shapes[name]) = (values, shape) }
                    } else if let buffer = value.imageBufferValue {
                        let photo = Self.read(buffer)
                        self.state.withLock { $0.images[name] = photo }
                    }
                }
                return try answer(self)
            }
        }
    }

    private static func read(_ buffer: CVPixelBuffer) -> DecodedPhoto {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let size = PixelSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        var rgb: [UInt8] = []
        for y in 0..<size.height {
            for x in 0..<size.width {
                let pixel = base + y * row + x * 4
                rgb += [pixel[2], pixel[1], pixel[0]]
            }
        }
        return DecodedPhoto(size: size, rgb: rgb)
    }
}

/// A dense or padded array whose element at each index `value` gives.
func array(
    _ shape: [Int], _ type: MLMultiArrayDataType = .float32, strides: [Int]? = nil, _ value: ([Int]) -> Double
) -> MLFeatureValue {
    let array = strides.map { MLMultiArray(shape: shape, dataType: type, strides: $0) }
        ?? (try! MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: type))
    for flat in 0..<shape.reduce(1, *) {
        var rest = flat
        var index = [Int](repeating: 0, count: shape.count)
        for axis in shape.indices.reversed() { (rest, index[axis]) = (rest / shape[axis], rest % shape[axis]) }
        array[index.map { NSNumber(value: $0) }] = NSNumber(value: value(index))
    }
    return MLFeatureValue(multiArray: array)
}

/// The segmenter's wrapper (estimation design, Segmenter; 3.1, 15.1).
struct CoreMLSegmenterTests {
    @Test func theSideTheVersionAndTheLicenceAreReadFromTheModel() throws {
        for side in [8, 641] {
            let segmenter = try CoreMLSegmenter(Given().file(Contracts.segmenter(side: side)) { _ in [:] })
            #expect(segmenter.inputSide == side)
            #expect(segmenter.identity == ModelIdentity(source: .bundled, version: Contracts.version))
            #expect(segmenter.foodListVersion == FoodList.version)
            #expect(segmenter.licence == Contracts.licence)
        }
    }

    /// Rows padded to 16 for 8 values, and planes to 9 rows for 8: read as dense, every row would shear.
    @Test(arguments: [MLMultiArrayDataType.float16, .float32])
    func aPaddedOutputIsReadThroughItsStridesAndCroppedToThePhoto(type: MLMultiArrayDataType) async throws {
        let value = { @Sendable (index: [Int]) in Double(index[1] * 25 + index[2] * 5 + index[3]) / 8 }
        let file = Given().file(Contracts.segmenter()) { _ in
            ["logits": array([1, 36, 8, 8], type, strides: [36 * 144, 144, 16, 1], value)]
        }
        let image = Letterbox.make(Photos.uniform(width: 16, height: 12, (90, 90, 90)), side: 8)
        let scores = try await CoreMLSegmenter(file).scores(for: image)
        #expect(scores.size == PixelSize(width: 8, height: 6) && scores.classCount == 36 && scores.scale == 2)
        for (index, y, x) in [(0, 0, 0), (0, 5, 7), (17, 3, 2), (35, 5, 7)] {
            #expect(scores.score(index, x: x, y: y) == Float16(value([0, index, y, x])))
        }
    }

    @Test func theInputIsTheLetterboxedImageAsItIsAndTheModelIsLoadedOnce() async throws {
        let given = Given()
        let segmenter = try CoreMLSegmenter(given.file(Contracts.segmenter()) { _ in ["logits": array([1, 36, 8, 8]) { _ in 0 }] })
        #expect(given.loads == 0, "nothing is loaded to check it")
        let image = Letterbox.make(Photos.uniform(width: 16, height: 12, (255, 128, 0)), side: 8)
        _ = try await segmenter.scores(for: image)
        _ = try await segmenter.scores(for: image)
        #expect(given.shapes["input"] == [1, 3, 8, 8])
        #expect(given.arrays["input"] == image.values.map(Double.init))
        #expect(given.loads == 1)
    }

    @Test func aModelThatFailsItsLoadChecksIsRefused() {
        let refusal = { (change: (inout ModelContract) -> Void) -> ModelLoadError? in
            var contract = Contracts.segmenter()
            change(&contract)
            do throws(ModelLoadError) {
                _ = try CoreMLSegmenter(Given().file(contract) { _ in [:] })
                return nil
            } catch {
                return error
            }
        }
        #expect(refusal { _ in } == nil)
        #expect(refusal { $0.metadata["medata.modelVersion"] = nil } == ModelLoadError(role: .segmenter, reason: .version))
        #expect(refusal { $0.metadata["medata.modelVersion"] = "" } == ModelLoadError(role: .segmenter, reason: .version))
        #expect(refusal { $0 = Contracts.segmenter(classes: 35) } == ModelLoadError(role: .segmenter, reason: .output))
        #expect(refusal { $0.outputs["logits"] = .array([1, 36, 4, 4]) } == ModelLoadError(role: .segmenter, reason: .output), "not at the input's size")
        #expect(refusal { $0.metadata["medata.foodListVersion"] = "2" } == ModelLoadError(role: .segmenter, reason: .foodList))
        #expect(refusal { $0.metadata["medata.foodListVersion"] = nil } == ModelLoadError(role: .segmenter, reason: .foodList))
        #expect(refusal { $0.inputs["input"] = .array([1, 3, 8, 6]) } == ModelLoadError(role: .segmenter, reason: .input), "not square")
    }

    @Test func aModelWithNoLicenceRecordSaysSo() throws {
        var contract = Contracts.segmenter()
        contract.metadata["medata.licenceRecord"] = nil
        let segmenter = try CoreMLSegmenter(Given().file(contract) { _ in [:] })
        #expect(segmenter.licence == LicenceRecord(sources: [], strictest: [], note: "licence not recorded"))
    }
}

/// The reconstruction model's wrapper (estimation design, Shape models; 4.1, 4.14).
struct CoreMLReconstructionTests {
    static let photo = Photos.encoded(width: 16, height: 12) { x, y in (UInt8(x * 15), UInt8(y * 20), 200) }
    static let lens = LensParameters(fx: 20, fy: 22, cx: 8.5, cy: 6.5, size: PixelSize(width: 16, height: 12))

    /// As the package works its reliability out: from the focal length the model itself estimates,
    /// `estimate`, and the `focal` it is given.
    static func file(_ given: Given, _ contract: ModelContract, estimate: Double = 12) -> CoreMLFile {
        given.file(contract) { given in
            let focal = given.arrays["focal"]?.first ?? estimate
            return [
                "depth": array([1, 1, 3, 4]) { $0[3] == 3 ? .nan : 0.3 + 0.01 * Double($0[2] * 4 + $0[3]) },
                "reliability": array([1]) { _ in 1 - abs(estimate - focal) / focal },
            ]
        }
    }

    @Test func metresBecomeMillimetresAndTheLensIsTheOutputsSize() async throws {
        let model = try CoreMLReconstruction(Self.file(Given(), Contracts.reconstruction()))
        let depth = try await model.reconstruct(photo: Self.photo, lens: Self.lens).depth
        #expect(depth.size == PixelSize(width: 4, height: 3))
        #expect(depth.lens == LensParameters(fx: 5, fy: 5.5, cx: 2.125, cy: 1.625, size: PixelSize(width: 4, height: 3)))
        #expect(abs(depth.millimetres[0] - 300) < 0.01 && abs(depth.millimetres[9] - 390) < 0.01)
        #expect(depth.millimetres[3].isNaN, "no distance")
        #expect(model.identity == ModelIdentity(source: .bundled, version: Contracts.version))
        #expect(model.scaleThreshold == 0.62 && model.licence == Contracts.licence)
    }

    /// The photo's `fx` is 20 at 16 pixels wide, so 10 at the input's 8.
    @Test func focalIsTheLensInTheInputsPixelsAndIsGivenOnlyWhereTheModelTakesIt() async throws {
        let given = Given()
        let taking = try CoreMLReconstruction(Self.file(given, Contracts.reconstruction()))
        let reliability = try await taking.reconstruct(photo: Self.photo, lens: Self.lens).reliability
        #expect(given.arrays["focal"] == [10])
        #expect(abs(reliability - 0.8) < 1e-6, "1 − |12 − 10| ÷ 10")

        let without = Given()
        _ = try await CoreMLReconstruction(Self.file(without, Contracts.reconstruction(takesFocal: false))).reconstruct(photo: Self.photo, lens: Self.lens)
        #expect(without.arrays["focal"] == nil && without.images["image"] != nil)
    }

    @Test(arguments: [(25.0, 0.0), (10, 1), (.nan, 0)])
    func reliabilityIsKeptFromZeroToOne(estimate: Double, expected: Double) async throws {
        let model = try CoreMLReconstruction(Self.file(Given(), Contracts.reconstruction(), estimate: estimate))
        #expect(try await model.reconstruct(photo: Self.photo, lens: Self.lens).reliability == expected)
    }

    /// A square input takes the photo at its top-left with black below, and only the photo's part of
    /// the output is kept.
    @Test func aPhotoOfAnotherAspectIsScaledWithItsAspectKept() async throws {
        let given = Given()
        let contract = Contracts.reconstruction(image: PixelSize(width: 8, height: 8), depth: [1, 4, 4])
        let file = given.file(contract) { _ in
            ["depth": array([1, 4, 4]) { Double($0[1] * 4 + $0[2] + 1) }, "reliability": array([1]) { _ in 0.5 }]
        }
        let photo = Photos.encoded(width: 16, height: 12) { x, _ in x < 8 ? (240, 10, 20) : (10, 20, 240) }
        let depth = try await CoreMLReconstruction(file).reconstruct(photo: photo, lens: Self.lens).depth
        let image = try #require(given.images["image"])
        let pixel = { (x: Int, y: Int) in Array(image.rgb[(y * 8 + x) * 3..<(y * 8 + x) * 3 + 3]) }
        #expect(image.size == PixelSize(width: 8, height: 8))
        #expect(pixel(0, 0) == [240, 10, 20] && pixel(7, 5) == [10, 20, 240] && pixel(0, 6) == [0, 0, 0] && pixel(7, 7) == [0, 0, 0])
        #expect(given.arrays["focal"] == [10])
        #expect(depth.size == PixelSize(width: 4, height: 3) && depth.lens == Self.lens.scaled(to: depth.size))
        #expect(depth.millimetres == (1...12).map { Float($0) * 1000 })
    }

    /// 14.4: no two shape models are held at once, so each run loads the model and lets it go.
    @Test func theModelIsLoadedForEachRun() async throws {
        let given = Given()
        let model = try CoreMLReconstruction(Self.file(given, Contracts.reconstruction()))
        #expect(given.loads == 0)
        _ = try await model.reconstruct(photo: Self.photo, lens: Self.lens)
        _ = try await model.reconstruct(photo: Self.photo, lens: Self.lens)
        #expect(given.loads == 2)
    }

    @Test func aModelThatFailsItsLoadChecksIsRefused() {
        let refusal = { (change: (inout ModelContract) -> Void) -> ModelLoadError.Reason? in
            var contract = Contracts.reconstruction()
            change(&contract)
            do throws(ModelLoadError) {
                _ = try CoreMLReconstruction(Given().file(contract) { _ in [:] })
                return nil
            } catch {
                return error.reason
            }
        }
        #expect(refusal { _ in } == nil)
        #expect(refusal { $0.metadata["medata.modelVersion"] = nil } == .version)
        for threshold in [nil, "", "high", "nan", "-0.1"] {
            #expect(refusal { $0.metadata["medata.scaleThreshold"] = threshold } == .threshold)
        }
        #expect(refusal { $0.metadata["medata.scaleThreshold"] = "2" } == nil, "training's threshold that no capture reaches")
        for shape in [[1, 2, 3, 4], [2, 3, 4], [12], []] {
            #expect(refusal { $0.outputs["depth"] = .array(shape) } == .output, "\(shape)")
        }
        #expect(refusal { $0.outputs["depth"] = .array([3, 4]) } == nil)
        #expect(refusal { $0.outputs["depth"] = nil } == .output)
        #expect(refusal { $0.outputs["reliability"] = nil } == .output)
        #expect(refusal { $0.inputs["image"] = .array([1, 3, 6, 8]) } == .input)
    }
}

/// The depth-completion model's wrapper (estimation design, Shape models; 4.20).
struct CoreMLDepthCompletionTests {
    static let depth = DepthMap(
        size: PixelSize(width: 4, height: 3), lens: CoreMLReconstructionTests.lens.scaled(to: PixelSize(width: 4, height: 3)),
        millimetres: (0..<12).map { $0 == 5 ? .nan : 300 + 10 * Float($0) }, confidence: (0..<12).map { UInt8($0 % 3) }
    )

    @Test func thePromptIsEveryReadingInMetresAtTheSensorsSizeWhateverItsConfidence() async throws {
        let given = Given()
        let file = given.file(Contracts.completion()) { _ in ["depth": array([1, 1, 3, 4]) { _ in 0.35 }] }
        let model = try CoreMLDepthCompletion(file)
        let completed = try await model.complete(photo: CoreMLReconstructionTests.photo, lens: CoreMLReconstructionTests.lens, depth: Self.depth)
        #expect(given.shapes["prompt"] == [1, 1, 3, 4])
        let prompt = try #require(given.arrays["prompt"])
        for index in 0..<12 {
            #expect(abs(prompt[index] - (index == 5 ? 0 : 0.3 + 0.01 * Double(index))) < 1e-6, "\(index)")
        }
        #expect(given.images["image"]?.size == PixelSize(width: 8, height: 6))
        #expect(completed.lens == CoreMLReconstructionTests.lens.scaled(to: completed.size))
        #expect(completed.millimetres.allSatisfy { abs($0 - 350) < 0.01 })
        #expect(model.identity == ModelIdentity(source: .bundled, version: Contracts.version))
        #expect(model.licence == Contracts.licence)
    }

    @Test func aDepthMapOfAnotherSizeThanThePromptThrows() async throws {
        let model = try CoreMLDepthCompletion(Given().file(Contracts.completion()) { _ in ["depth": array([1, 1, 3, 4]) { _ in 1 }] })
        let size = PixelSize(width: 2, height: 2)
        let depth = DepthMap(size: size, lens: Self.depth.lens.scaled(to: size), millimetres: [1, 2, 3, 4], confidence: [2, 2, 2, 2])
        await #expect(throws: CoreMLRunError.self) {
            try await model.complete(photo: CoreMLReconstructionTests.photo, lens: CoreMLReconstructionTests.lens, depth: depth)
        }
    }

    @Test func aModelWithNoVersionIsRefused() {
        var contract = Contracts.completion()
        contract.metadata["medata.modelVersion"] = nil
        #expect(throws: ModelLoadError(role: .depthCompletion, reason: .version)) {
            try CoreMLDepthCompletion(Given().file(contract) { _ in [:] })
        }
    }
}

/// The build's models from their files, run by Core ML itself (estimation design, Model sources, Error Handling).
final class BundledModelsTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "BundledModelsTests-\(UUID())")

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 36 classes, class `n` scoring `n` parts of the red channel.
    static func segmenter(_ metadata: [String: String] = Contracts.segmenter().metadata) -> TinyModel {
        TinyModel(
            input: .tensor(name: "input"), output: "logits", width: 17, height: 17,
            channels: (0..<36).map { (Float($0), 0, 0, 0) }, metadata: metadata
        )
    }

    /// Metres of depth from an image: a tenth of a metre, and a hundredth for each level of red.
    static func shape(_ metadata: [String: String]) -> TinyModel {
        TinyModel(input: .image(name: "image"), output: "depth", width: 16, height: 12, channels: [(0.01, 0, 0, 0.1)], metadata: metadata)
    }

    /// On the main actor, as the app loads them at launch.
    @Test @MainActor func theFilesAreCheckedAndRunThroughCoreML() async throws {
        try await Self.segmenter().compile(as: "Segmenter", in: directory)
        let file = try CoreMLFile(url: directory.appending(path: "Segmenter.mlmodelc")) { CoreMLSegmenter.configuration }
        let segmenter = try CoreMLSegmenter(file)
        #expect(segmenter.inputSide == 17 && segmenter.identity.version == Contracts.version)

        // A photo whose red rises from left to right: every row reads the same only where strides are followed.
        let photo = DecodedPhoto(size: PixelSize(width: 17, height: 13), rgb: (0..<17 * 13).flatMap { [UInt8($0 % 17 * 15), 0, 0] })
        let image = Letterbox.make(photo, side: segmenter.inputSide)
        let scores = try await segmenter.scores(for: image)
        #expect(scores.size == PixelSize(width: 17, height: 13) && scores.values.count == 36 * 17 * 13)
        for (index, x, y) in [(0, 3, 3), (1, 0, 0), (7, 16, 12), (35, 9, 6)] {
            let red = Float(image.values[y * 17 + x])
            #expect(abs(Float(scores.score(index, x: x, y: y)) - Float(index) * red) < 0.05, "class \(index) at \(x), \(y)")
        }
    }

    @Test func aPhotoReachesAShapeModelUprightInRedGreenAndBlue() async throws {
        let url = try await Self.shape(["medata.modelVersion": Contracts.version]).compile(as: "Shape", in: directory)
        let file = try CoreMLFile(url: url) { CoreMLDepthCompletion.configuration }
        #expect(file.contract.inputs == ["image": .image(PixelSize(width: 16, height: 12))])
        #expect(file.contract.outputs == ["depth": .array([1, 1, 12, 16])])
        let input = try ShapeModelInput(photo: CoreMLReconstructionTests.photo, lens: CoreMLReconstructionTests.lens, size: PixelSize(width: 16, height: 12))
        let run = try await file.load()
        let depth = try input.depthImage(try await run(["image": input.image]))
        for (x, y) in [(0, 0), (15, 0), (4, 11)] {
            #expect(abs(depth.millimetres[y * 16 + x] - (100 + 150 * Float(x))) < 1, "\(x), \(y)")
        }
    }

    @Test func aBuildWithNoSegmenterOrNoCompletionModelHasNoModels() async throws {
        #expect(throws: ModelLoadError(role: .segmenter, reason: .missing)) { try BundledModels.load(from: directory) }
        try await Self.segmenter().compile(as: "Segmenter", in: directory)
        #expect(throws: ModelLoadError(role: .depthCompletion, reason: .missing)) { try BundledModels.load(from: directory) }
        #expect(ModelLoadError(role: .segmenter, reason: .missing).kind == "no segmenter")
        #expect(ModelLoadError(role: .depthCompletion, reason: .version).kind == "depth completion invalid")
    }

    @Test func anAbsentReconstructionIsNoFailureAndAPresentOneThatFailsItsChecksIs() throws {
        let given = Given()
        let files: [ModelRole: CoreMLFile] = [
            .segmenter: given.file(Contracts.segmenter()) { _ in [:] }, .depthCompletion: given.file(Contracts.completion()) { _ in [:] },
        ]
        let without = try BundledModels.make { files[$0] }
        #expect(without.reconstruction == nil && without.licences == [Contracts.licence, Contracts.licence])

        var contract = Contracts.reconstruction()
        let with = try BundledModels.make { $0 == .reconstruction ? given.file(contract) { _ in [:] } : files[$0] }
        #expect(with.reconstruction?.identity.source == .bundled && with.licences.count == 3)

        contract.metadata["medata.scaleThreshold"] = nil
        #expect(throws: ModelLoadError(role: .reconstruction, reason: .threshold)) {
            try BundledModels.make { [contract] in $0 == .reconstruction ? given.file(contract) { _ in [:] } : files[$0] }
        }
        for name in [ModelRole.segmenter, .depthCompletion] {
            #expect(throws: ModelLoadError.self) {
                try BundledModels.make { wanted in
                    guard let file = files[wanted] else { return nil }
                    return wanted == name ? CoreMLFile(contract: ModelContract(inputs: [:], outputs: [:], metadata: [:]), load: file.load) : file
                }
            }
        }
    }

    @Test func aFileThatIsNoModelIsRefused() throws {
        try Data("not a model".utf8).write(to: directory.appending(path: "Segmenter.mlmodelc"))
        #expect(throws: ModelLoadError(role: .segmenter, reason: .unreadable)) { try BundledModels.load(from: directory) }
    }
}
