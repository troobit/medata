import Estimation
import Foundation
import Platform
import Testing
@testable import RemoteEstimation

/// `HostModels` against a stubbed model host (estimation 15.2 to 15.6).
struct HostModelsTests {
    private static let address = "192.168.1.5:8791"
    private let lines = Lines()

    // MARK: what the host answers

    /// A model's part of an answer: its entry in the JSON part, and its tensors.
    private struct Served {
        var entry: String
        var name: String
        var tensors: [TensorFile.Tensor]
    }

    private static let depthSize = PixelSize(width: 32, height: 24)

    /// A dome over a flat surface, in metres, scaled by half, as a reconstruction at its own scale is.
    private static let reconstruction = Served(
        entry: #"{"role":"reconstruction","name":"moge","version":"abc123","reliability":0.9,"scaleThreshold":0.6}"#, name: "reconstruction",
        tensors: [TensorFile.Tensor("depth", shape: [24, 32], float32: surface(0.175, dome: 0.015))]
    )
    private static let completion = Served(
        entry: #"{"role":"completion","name":"promptda","version":"r7"}"#, name: "completion",
        tensors: [TensorFile.Tensor("depth", shape: [24, 32], float32: surface(0.35, dome: 0.03))]
    )
    /// Pasta over a disc in the photo's part of a 40 × 40 square, and beer below it, where there is no photo.
    private static func segmentation(oblique: Bool = false) -> Served {
        var scores = [Float16](repeating: 0, count: FoodList.classCount * 40 * 40)
        let beer = FoodList.index(of: "beer")!
        for y in 0..<40 {
            for x in 0..<40 {
                let (dx, dy) = (Double(x) - 19.5, Double(y) - 14.5)
                let index = y >= 30 ? beer : dx * dx + dy * dy <= 64 ? 2 : FoodList.background
                scores[(index * 40 + y) * 40 + x] = 10
            }
        }
        let bytes = scores.withUnsafeBufferPointer { Data(buffer: $0) }
        return Served(
            entry: #"{"role":"segmentation","name":"seg","version":"r2"}"#, name: "segmentation",
            tensors: (oblique ? ["top", "oblique"] : ["top"]).map { .init(name: $0, shape: [FoodList.classCount, 40, 40], type: .float16, bytes: bytes) }
        )
    }

    private static func surface(_ distance: Double, dome height: Double) -> [Float] {
        (0..<depthSize.count).map { index in
            let (dx, dy) = (Double(index % 32) - 15.5, Double(index / 32) - 11.5)
            let reach = (dx * dx + dy * dy) / 41
            return Float(reach < 1 ? distance - height * (1 - reach).squareRoot() : distance)
        }
    }

    private func server(_ served: [Served], status: Int = 200) throws -> StubProtocol.Server {
        var parts = [Multipart.Part(name: "models", type: "application/json", body: Data("{\"models\":[\(served.map(\.entry).joined(separator: ","))]}".utf8))]
        for model in served {
            parts.append(.init(name: model.name, type: "application/octet-stream", body: try TensorFile(model.tensors).encoded()))
        }
        let body = Multipart(parts).encoded(boundary: "answer")
        return StubProtocol.Server { _ in (status, ["Content-Type": "multipart/form-data; boundary=\"answer\""], body) }
    }

    private func asked(
        _ input: CaptureInput, _ server: StubProtocol.Server, at address: String = address, bundled: any ModelProvider = Bundled(),
        resolvesTo addresses: [String] = ["192.168.1.5"], limit: Duration = .seconds(600)
    ) async -> HostModels {
        let log = Log(category: "Capture") { [lines] _, line in lines.add(line) }
        return await HostModels.asked(
            for: input, at: address, bundled: bundled, log: log, configuration: server.configuration, resolve: { _ in addresses }, limit: limit
        )
    }

    /// The bundled models of a build: the stubs' outputs under a bundled model's name.
    private struct Bundled: ModelProvider {
        struct Segmenter: SegmenterModel {
            let identity = ModelIdentity(source: .bundled, version: "seg-1")
            let foodListVersion = FoodList.version
            let inputSide = 64
            func scores(for input: LetterboxedImage) async throws -> ClassScores { try await StubSegmenter(inputSide: 64).scores(for: input) }
        }

        struct Completion: DepthCompletionModel {
            let identity = ModelIdentity(source: .bundled, version: "com-1")
            func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
                try await StubDepthCompletion().complete(photo: photo, lens: lens, depth: depth)
            }
        }

        struct Shape: ReconstructionModel {
            let identity = ModelIdentity(source: .bundled, version: "rec-1")
            let scaleThreshold = 0.0
            func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
                try await StubReconstruction().reconstruct(photo: photo, lens: lens)
            }
        }

        var hasReconstruction = true
        var hasDepthCompletion = true

        func segmenter() throws -> any SegmenterModel { Segmenter() }
        func depthCompletion() throws -> (any DepthCompletionModel)? { hasDepthCompletion ? Completion() : nil }
        func reconstruction() throws -> (any ReconstructionModel)? { hasReconstruction ? Shape() : nil }
    }

    private func sources(_ models: HostModels) throws -> [ModelSource?] {
        [try models.segmenter().identity.source, try models.depthCompletion()?.identity.source, try models.reconstruction()?.identity.source]
    }

    // MARK: the request

    @Test func oneRequestCarriesOnlyThePhotosTheDepthAndTheLensParameters() async throws {
        let server = try server([Self.reconstruction])
        let input = try TestCapture.input(path: .twoView)
        _ = await asked(input, server)
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        #expect(sent.url.absoluteString == "http://192.168.1.5:8791/v1/shape")
        #expect(sent.method == "POST")
        let body = try #require(Multipart(sent.body, contentType: sent.headers["Content-Type"] ?? ""))
        #expect(body.parts.map(\.name) == ["top", "oblique", "depth", "lens"])
        #expect(body.body("top") == input.top.photo)
        #expect(body.body("oblique") == input.oblique?.photo)
        let depth = try TensorFile(#require(body.body("depth")))
        #expect(depth.tensors.map(\.name) == ["depth", "confidence"])
        #expect(depth.tensor("depth")?.shape == [24, 32])
        let metres = try #require(depth.tensor("depth")?.floats)
        #expect(zip(metres, TestCapture.depthMetres).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(depth.tensor("confidence")?.bytes == input.top.depth?.confidence)
        let lens = try JSONDecoder().decode([String: LensParameters].self, from: #require(body.body("lens")))
        #expect(lens == ["top": input.top.lens, "oblique": try #require(input.oblique).lens, "depth": try #require(input.top.depth).lens])
    }

    @Test func withNoDepthThereIsNoDepthPartAndNoCompletionIsMissed() async throws {
        let server = try server([Self.reconstruction])
        _ = await asked(try TestCapture.input(depth: false), server)
        let sent = try #require(server.requests.first)
        #expect(Multipart(sent.body, contentType: sent.headers["Content-Type"] ?? "")?.parts.map(\.name) == ["top", "lens"])
        #expect(lines.all.isEmpty)
    }

    // MARK: where it may go

    @Test(arguments: [["203.0.113.9"], ["192.168.1.5", "203.0.113.9"], ["172.32.0.1"], ["127.0.0.1"], ["2001:db8::1"], []])
    func anAddressOffTheLocalNetworkIsRefusedAndTheBundledModelsRun(addresses: [String]) async throws {
        let server = try server([Self.reconstruction])
        let input = try TestCapture.input()
        let models = await asked(input, server, at: "models.example:8791", resolvesTo: addresses)
        #expect(server.requests.isEmpty)
        #expect(try sources(models) == [.bundled, .bundled, .bundled])
        #expect(lines.all == ["event=host.refused id=\(input.attempt.uuidString) code=not_local"])
    }

    @Test(arguments: ["10.1.2.3", "172.16.0.1", "172.31.255.254", "192.168.0.7", "169.254.8.1", "fe80::1%en0"])
    func aPrivateOrLinkLocalAddressIsAllowed(address: String) async throws {
        let server = try server([Self.reconstruction])
        _ = await asked(try TestCapture.input(), server, at: "mac:8791", resolvesTo: [address])
        #expect(server.requests.count == 1)
        // The request goes to the address that was checked.
        #expect(server.requests.first?.url.host() == (address.contains(":") ? "mac" : address))
    }

    @Test func aLocalNameIsAllowed() async throws {
        let server = try server([Self.reconstruction])
        _ = await asked(try TestCapture.input(), server, at: "Studio.local:8791", resolvesTo: [])
        #expect(server.requests.first?.url.host()?.lowercased() == "studio.local")
    }

    @Test func aRedirectIsNotFollowed() async throws {
        let server = StubProtocol.Server { _ in (302, ["Location": "http://203.0.113.9/v1/shape"], Data()) }
        let models = await asked(try TestCapture.input(), server)
        #expect(server.requests.count == 1)
        #expect(try sources(models) == [.bundled, .bundled, .bundled])
    }

    @Test func theSystemResolvesANumericAddressToItself() async {
        #expect(await LocalAddress.system("192.168.1.5") == ["192.168.1.5"])
        #expect(await LocalAddress.url(for: "10.0.0.2:80/other", resolve: LocalAddress.system) == nil)
    }

    // MARK: the answer

    @Test func eachModelServedIsRecordedAsTheHostsWithItsNameAndVersion() async throws {
        let models = await asked(try TestCapture.input(), try server([Self.reconstruction, Self.completion, Self.segmentation()]))
        #expect(try models.segmenter().identity == ModelIdentity(source: .host, version: "seg r2"))
        #expect(try models.depthCompletion()?.identity == ModelIdentity(source: .host, version: "promptda r7"))
        #expect(try models.reconstruction()?.identity == ModelIdentity(source: .host, version: "moge abc123"))
        #expect(try models.reconstruction()?.scaleThreshold == 0.6)
        #expect(lines.all.isEmpty)
        // Distances are in metres in the answer and in millimetres from here on.
        let input = try TestCapture.input()
        let shape = try await #require(try models.reconstruction()).reconstruct(photo: input.top.photo, lens: input.top.lens)
        #expect(shape.reliability == 0.9)
        #expect(shape.depth.size == Self.depthSize)
        #expect(shape.depth.lens == input.top.lens.scaled(to: Self.depthSize))
        #expect(shape.depth.distances[0] == Float(0.175) * 1000)
    }

    @Test func aPartialAnswerLeavesTheRestToTheBundledModels() async throws {
        let models = await asked(try TestCapture.input(), try server([Self.completion]))
        #expect(try sources(models) == [.bundled, .host, .bundled])
        #expect(lines.all.count == 1)
        #expect(lines.all.first?.hasPrefix("event=host.failed") == true)
        #expect(lines.all.first?.hasSuffix("code=absent model=reconstruction") == true)
    }

    @Test func withNoBundledReconstructionTheCaptureGoesOnWithoutOne() async throws {
        let models = await asked(try TestCapture.input(), StubProtocol.Server { _ in nil }, bundled: Bundled(hasReconstruction: false))
        #expect(try models.reconstruction() == nil)
        #expect(lines.all.first?.hasSuffix("code=unreachable") == true)
    }

    @Test func withNoBundledDepthCompletionTheHostsIsUsedAndWithoutItTheCaptureGoesOn() async throws {
        let segmenterAlone = Bundled(hasReconstruction: false, hasDepthCompletion: false)
        let served = await asked(try TestCapture.input(), try server([Self.completion]), bundled: segmenterAlone)
        #expect(try sources(served) == [.bundled, .host, nil])
        let unreached = await asked(try TestCapture.input(), StubProtocol.Server { _ in nil }, bundled: segmenterAlone)
        #expect(try sources(unreached) == [.bundled, nil, nil])
    }

    @Test func anInvalidModelFallsBackAlone() async throws {
        var noReliability = Self.reconstruction
        noReliability.entry = #"{"role":"reconstruction","name":"moge","version":"abc123","scaleThreshold":0.6}"#
        var wrongShape = Self.completion
        wrongShape.tensors[0].shape = [24 * 32]
        var fewClasses = Self.segmentation()
        fewClasses.tensors[0].shape = [18, 40, 80]
        let models = await asked(try TestCapture.input(), try server([noReliability, wrongShape, fewClasses]))
        #expect(try sources(models) == [.bundled, .bundled, .bundled])
        #expect(lines.all.count == 3)
        #expect(lines.all.allSatisfy { $0.contains("code=invalid") })
    }

    @Test func aTwoViewCaptureNeedsTheScoresOfBothPhotos() async throws {
        let input = try TestCapture.input(path: .twoView)
        #expect(try sources(await asked(input, try server([Self.reconstruction, Self.completion, Self.segmentation()])))[0] == .bundled)
        #expect(try sources(await asked(input, try server([Self.reconstruction, Self.completion, Self.segmentation(oblique: true)])))[0] == .host)
    }

    @Test(.timeLimit(.minutes(5))) func aLateOrUnreadableAnswerIsLoggedAndTheBundledModelsRun() async throws {
        let late = StubProtocol.Server { _ in
            try? await Task.sleep(for: .seconds(3600))
            return nil
        }
        #expect(try sources(await asked(try TestCapture.input(), late, limit: .milliseconds(200))) == [.bundled, .bundled, .bundled])
        #expect(try sources(await asked(try TestCapture.input(), StubProtocol.Server(status: 200, "{}"))) == [.bundled, .bundled, .bundled])
        #expect(try sources(await asked(try TestCapture.input(), try server([Self.completion], status: 503))) == [.bundled, .bundled, .bundled])
        #expect(lines.all.map { $0.split(separator: "code=").last ?? "" } == ["late", "invalid", "status"])
        #expect(HostModels.limit == .seconds(10))
    }

    // MARK: the estimate

    /// The host's outputs from another source.
    private struct Relabelled: ModelProvider {
        let models: HostModels

        struct Segmenter: SegmenterModel {
            let model: any SegmenterModel
            let identity = ModelIdentity(source: .bundled, version: "other")
            var foodListVersion: String { model.foodListVersion }
            var inputSide: Int { model.inputSide }
            func scores(for input: LetterboxedImage) async throws -> ClassScores { try await model.scores(for: input) }
        }

        struct Completion: DepthCompletionModel {
            let model: any DepthCompletionModel
            let identity = ModelIdentity(source: .bundled, version: "other")
            func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
                try await model.complete(photo: photo, lens: lens, depth: depth)
            }
        }

        struct Shape: ReconstructionModel {
            let model: any ReconstructionModel
            let identity = ModelIdentity(source: .bundled, version: "other")
            var scaleThreshold: Double { model.scaleThreshold }
            func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction { try await model.reconstruct(photo: photo, lens: lens) }
        }

        func segmenter() throws -> any SegmenterModel { Segmenter(model: try models.segmenter()) }
        func depthCompletion() throws -> (any DepthCompletionModel)? { try models.depthCompletion().map(Completion.init) }
        func reconstruction() throws -> (any ReconstructionModel)? { try models.reconstruction().map(Shape.init) }
    }

    @Test func theEstimateFromTheHostsOutputsIsTheOneTheSameOutputsGiveFromAnyOtherSource() async throws {
        let input = try TestCapture.input()
        let models = await asked(input, try server([Self.reconstruction, Self.completion, Self.segmentation()]))
        let database = try TestCapture.database()
        func estimate(_ provider: any ModelProvider) async throws -> Estimate {
            let record = await Estimator(models: provider, foodDatabase: database, order: .default).run(input)
            guard case .estimate(let estimate) = record.outcome else {
                Issue.record("not an estimate: \(record.outcome)")
                throw HostFailure.invalid
            }
            return estimate
        }
        var host = try await estimate(models)
        var other = try await estimate(Relabelled(models: models))
        #expect(!host.models.isEmpty && host.models.allSatisfy { $0.identity.source == .host })
        #expect(host.foods.map(\.food) == ["pasta"])
        #expect(host.segmenterInputSide == 40)
        host.models = []
        other.models = []
        #expect(host == other)
    }

    // MARK: the tensor file

    @Test func aTensorFileReadsBackAndACutOneDoesNot() throws {
        let file = TensorFile([
            .init("a", shape: [1, 2], float32: [0.5, .infinity]), .init(name: "b", shape: [3], type: .uint8, bytes: Data([1, 2, 3])),
        ])
        let encoded = try file.encoded()
        #expect(encoded.prefix(4) == Data("MDT1".utf8))
        let read = try TensorFile(encoded)
        #expect(read.tensor("a")?.floats == [0.5, .infinity])
        #expect(read.tensor("b")?.bytes == Data([1, 2, 3]))
        #expect(throws: (any Error).self) { try TensorFile(encoded.dropLast()) }
        #expect(throws: (any Error).self) { try TensorFile(Data("MDT1".utf8)) }
        #expect(throws: (any Error).self) { try TensorFile(Data("MDT2".utf8) + encoded.dropFirst(4)) }
    }
}
