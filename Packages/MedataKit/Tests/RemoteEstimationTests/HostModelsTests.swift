import Estimation
import Foundation
import Testing
@testable import RemoteEstimation

/// The model host's client against a stubbed URL protocol (15.2 to 15.6).
@Suite("Model host", .serialized)
struct HostModelsTests {
    static let address = "192.168.7.2:8791"
    static let host = "192.168.7.2"
    static var all: [[String: Any]] { [Served.reconstruction, Served.completion, Served.segmenter] }

    // MARK: The request (15.3)

    @Test("One request per capture carries only the photo, its lens parameters and the depth with its confidence")
    func request() async throws {
        let input = try await HostCapture.input()
        let outputs = try await Served.outputs()
        let (models, _) = await ask(input) { _, _ in (200, Served.answer(Self.all, outputs)) }
        let estimator = try Estimator(models: BundledModels(), foodDatabase: HostCapture.foodDatabase, order: .default, buildStamp: "test")
        _ = await estimator.using(models).run(input)

        let sent = try #require(StubProtocol.seen(Self.host).only)
        #expect(sent.request.httpMethod == "POST")
        #expect(sent.request.url?.absoluteString == "http://192.168.7.2:8791/v1/shape")
        let body = try #require(Multipart.read(sent.body, contentType: sent.request.value(forHTTPHeaderField: "Content-Type") ?? ""))
        #expect(body.parts.map { $0.name } == ["top.photo", "top.lens", "top.depth"])
        #expect(body.part("top.photo")?.body == input.top.photo)
        let lens = try #require(body.part("top.lens"))
        #expect(try JSONDecoder().decode(LensParameters.self, from: lens.body) == input.top.lens)
        let depthPart = try #require(body.part("top.depth"))
        let tensors = try #require(TensorFile.read(depthPart.body))
        #expect(tensors.map { $0.name } == ["depth", "confidence"])
        #expect(tensors.map { $0.shape } == [[48, 64], [48, 64]])
        let depth = try #require(input.top.depth)
        let metres = try #require(tensors[0].floats)
        #expect(metres[0].isNaN, "no reading stays none")
        let close = zip(metres.dropFirst(), depth.millimetres.dropFirst()).allSatisfy { abs(Double($0) * 1000 - Double($1)) < 0.001 }
        #expect(close, "metres")
        #expect([UInt8](tensors[1].bytes) == Array(depth.confidence))
    }

    @Test("A 2-view capture without depth sends both photos and their lens parameters")
    func twoViewRequest() async throws {
        let input = try await HostCapture.input(.twoView, depth: false)
        _ = await ask(input) { _, _ in (503, Data()) }
        let sent = try #require(StubProtocol.seen(Self.host).only)
        let body = try #require(Multipart.read(sent.body, contentType: sent.request.value(forHTTPHeaderField: "Content-Type") ?? ""))
        #expect(body.parts.map { $0.name } == ["top.photo", "top.lens", "oblique.photo", "oblique.lens"])
        #expect(body.part("oblique.photo")?.body == input.oblique?.photo)
    }

    // MARK: The address (15.4)

    @Test("Only private, link-local and .local addresses are allowed; a name must resolve to such addresses only")
    func addresses() {
        let allowed = [
            "10.0.0.5", "10.255.1.2:8791", "172.16.0.1", "172.31.255.254:8791", "192.168.1.20:8791", "169.254.10.1",
            "[fe80::1]:8791", "mac.local:8791", "Studio.LOCAL",
        ]
        for address in allowed {
            #expect(HostModels.localURL(address) != nil, "\(address)")
        }
        let refused = [
            "8.8.8.8", "8.8.8.8:8791", "172.32.0.1", "172.15.0.1", "11.0.0.1", "192.169.0.1", "127.0.0.1", "[2001:db8::1]:8791",
            "localhost:8791", ".local", "", "192.168.1.20/v2", "user@192.168.1.20", "192.168.1.20?x=1",
        ]
        for address in refused {
            #expect(HostModels.localURL(address) == nil, "\(address)")
        }
        #expect(HostModels.localURL("192.168.1.20:8791")?.absoluteString == "http://192.168.1.20:8791/v1/shape")
    }

    @Test("A public address is refused: nothing is sent, the bundled models run and host.refused is logged")
    func refused() async throws {
        let input = try await HostCapture.input()
        let outputs = try await Served.outputs()
        StubProtocol.reset("8.8.8.8")
        StubProtocol.handle("8.8.8.8", headers: Served.headers) { _, _ in (200, Served.answer(Self.all, outputs)) }
        let lines = LogLines()
        let models = await HostModels.ask(
            input, address: "8.8.8.8:8791", bundled: BundledModels(), log: lines.log, session: StubProtocol.session(), deadline: .seconds(5)
        )
        #expect(StubProtocol.seen("8.8.8.8").isEmpty)
        #expect(sources(models) == [.bundled, .bundled, .bundled])
        #expect(lines.all == ["event=host.refused id=\(input.attempt.uuidString) code=not_local"])
    }

    @Test("A redirect is not followed, so the photo goes to no other address")
    func redirected() async throws {
        let input = try await HostCapture.input()
        let outputs = try await Served.outputs()
        StubProtocol.reset("203.0.113.9")
        StubProtocol.handle("203.0.113.9", headers: Served.headers) { _, _ in (200, Served.answer(Self.all, outputs)) }
        let (models, lines) = await ask(input, headers: ["Location": "http://203.0.113.9/v1/shape"]) { _, _ in (307, Data()) }
        #expect(StubProtocol.seen("203.0.113.9").isEmpty)
        #expect(sources(models) == [.bundled, .bundled, .bundled])
        #expect(lines == ["event=host.failed code=status status=307"])
    }

    // MARK: Answers (15.1, 15.5)

    @Test("Each answered model is recorded with source host and the served name and version")
    func answered() async throws {
        let input = try await HostCapture.input()
        let outputs = try await Served.outputs()
        let (models, lines) = await ask(input) { _, _ in (200, Served.answer(Self.all, outputs)) }
        #expect(lines.isEmpty)
        #expect(models.segmenter.identity == ModelIdentity(source: .host, version: "seg-net@7"))
        #expect(models.reconstruction?.identity == ModelIdentity(source: .host, version: "shape-net@3"))
        #expect(models.reconstruction?.scaleThreshold == 0.4, "the served model's own threshold")
        #expect(models.depthCompletion.identity == ModelIdentity(source: .host, version: "fill-net@a1b2c3d4e5f6"))

        let estimator = try Estimator(models: BundledModels(), foodDatabase: HostCapture.foodDatabase, order: .default, buildStamp: "test")
        let estimate = try #require(Self.estimate(await estimator.using(models).run(input)))
        #expect(estimate.models == [
            ModelRun(role: .segmenter, identity: ModelIdentity(source: .host, version: "seg-net@7")),
            ModelRun(role: .reconstruction, identity: ModelIdentity(source: .host, version: "shape-net@3")),
            ModelRun(role: .depthCompletion, identity: ModelIdentity(source: .host, version: "fill-net@a1b2c3d4e5f6")),
        ])
    }

    @Test("A served depth in metres becomes millimetres at the model's output size, with the lens scaled to it")
    func servedDepth() async throws {
        let input = try await HostCapture.input()
        var metres = [Float](repeating: 0.35, count: 24 * 32)
        (metres[0], metres[1], metres[2]) = (.nan, 0, -1)
        let file = TensorFile.write([Tensor.float32("depth", shape: [24, 32], metres)])
        let (models, _) = await ask(input) { _, _ in (200, Served.answer([Served.reconstruction], ["reconstruction": file])) }
        let made = try #require(try await models.reconstruction?.reconstruct(photo: input.top.photo, lens: input.top.lens))
        #expect(made.reliability == 0.7)
        #expect(made.depth.size == PixelSize(width: 32, height: 24))
        #expect(made.depth.lens == HostCapture.lens.scaled(to: PixelSize(width: 32, height: 24)))
        let millimetres = Array(made.depth.millimetres)
        #expect(millimetres[0].isNaN && millimetres[1].isNaN && millimetres[2].isNaN, "none where not above zero")
        #expect(abs(millimetres[3] - 350) < 0.001)
    }

    @Test("The estimate from host outputs equals the one the same outputs give from another source")
    func sameEstimate() async throws {
        let input = try await HostCapture.input()
        let outputs = try await Served.outputs()
        let (models, _) = await ask(input) { _, _ in (200, Served.answer(Self.all, outputs)) }
        let estimator = try Estimator(models: BundledModels(), foodDatabase: HostCapture.foodDatabase, order: .default, buildStamp: "test")
        var hosted = try #require(Self.estimate(await estimator.using(models).run(input)))
        let other = try #require(Self.estimate(await estimator.using(Relabelled(models)).run(input)))
        #expect(hosted.models.allSatisfy { $0.identity.source == .host })
        #expect(other.models.allSatisfy { $0.identity.source == .bundled })
        hosted.models = other.models
        #expect(hosted == other)
    }

    // MARK: Falling back (15.6)

    @Test("A late answer leaves the bundled models and logs host.failed")
    func late() async throws {
        #expect(HostModels.deadline == .seconds(10))
        let input = try await HostCapture.input()
        let outputs = try await Served.outputs()
        let start = ContinuousClock.now
        let (models, lines) = await ask(input, deadline: .milliseconds(100)) { _, _ in
            Thread.sleep(forTimeInterval: 1)
            return (200, Served.answer(Self.all, outputs))
        }
        #expect(ContinuousClock.now - start < .milliseconds(900), "the wait ends at the deadline")
        #expect(sources(models) == [.bundled, .bundled, .bundled])
        #expect(lines == ["event=host.failed code=late"])
    }

    @Test("A failed request leaves the bundled models and logs why", arguments: [
        (503, Data(), ["Content-Type": "text/plain"], "event=host.failed code=status status=503"),
        (200, Data("not multipart".utf8), ["Content-Type": "text/plain"], "event=host.failed code=unparsable"),
        (200, Served.answer(Self.all, [:]).dropLast(20), Served.headers, "event=host.failed code=unparsable"),
        (200, Multipart(boundary: Served.boundary, parts: []).encoded, Served.headers, "event=host.failed code=unparsable"),
    ])
    func failed(status: Int, body: Data, headers: [String: String], line: String) async throws {
        let input = try await HostCapture.input()
        let (models, lines) = await ask(input, headers: headers) { _, _ in (status, body) }
        #expect(sources(models) == [.bundled, .bundled, .bundled])
        #expect(lines == [line])
    }

    @Test("An unreachable host leaves the bundled models")
    func network() async throws {
        let input = try await HostCapture.input()
        let (models, lines) = await ask(input) { _, _ in throw URLError(.cannotConnectToHost) }
        #expect(sources(models) == [.bundled, .bundled, .bundled])
        #expect(lines == ["event=host.failed code=network"])
    }

    @Test("A partial answer falls back for the missing model only")
    func partial() async throws {
        let input = try await HostCapture.input()
        var outputs = try await Served.outputs()
        outputs["reconstruction"] = nil
        let answer = Served.answer(Self.all, outputs)
        let (models, lines) = await ask(input) { _, _ in (200, answer) }
        #expect(sources(models) == [.host, .bundled, .host])
        #expect(models.reconstruction?.identity == BundledModels.identity)
        #expect(lines == ["event=host.failed code=missing role=reconstruction"])
    }

    @Test("An invalid output falls back for that model only")
    func invalid() async throws {
        let input = try await HostCapture.input()
        var outputs = try await Served.outputs()
        var reconstruction = Served.reconstruction
        reconstruction["reliability"] = 1.5
        outputs["completion"] = outputs["completion"]?.dropLast(4)
        outputs["segmentation"] = TensorFile.write([Tensor.float32("scores", shape: [10, 2, 2], [Float](repeating: 0, count: 40))])
        let answer = Served.answer([reconstruction, Served.completion, Served.segmenter], outputs)
        let (models, lines) = await ask(input) { _, _ in (200, answer) }
        #expect(sources(models) == [.bundled, .bundled, .bundled])
        #expect(lines == [
            "event=host.failed code=invalid role=reconstruction", "event=host.failed code=invalid role=completion",
            "event=host.failed code=invalid role=segmentation",
        ])
    }

    /// Training stamps 2 on a model whose reliability predicts nothing about scale (training 16.6).
    @Test("A threshold no capture reaches is a valid one, and the served scale is then never chosen")
    func unreachableThreshold() async throws {
        var reconstruction = Served.reconstruction
        reconstruction["scaleThreshold"] = 2
        let answer = Served.answer([reconstruction, Served.completion, Served.segmenter], try await Served.outputs())
        let (models, lines) = await ask(try await HostCapture.input()) { _, _ in (200, answer) }
        #expect(models.reconstruction?.identity.source == .host && models.reconstruction?.scaleThreshold == 2 && lines.isEmpty)
    }

    @Test("An output the capture uses and the answer lacks leaves the bundled model, logged")
    func lacking() async throws {
        let input = try await HostCapture.input()
        let outputs = try await Served.outputs()
        let (models, lines) = await ask(input) { _, _ in
            (200, Served.answer([Served.reconstruction], ["reconstruction": outputs["reconstruction"]!]))
        }
        #expect(sources(models) == [.bundled, .host, .bundled])
        #expect(lines == ["event=host.failed code=missing role=completion", "event=host.failed code=missing role=segmentation"])
    }

    @Test("In 2-view the bundled segmenter runs, and without depth the served completion is not used")
    func twoView() async throws {
        let input = try await HostCapture.input(.twoView, depth: false)
        let outputs = try await Served.outputs()
        let (models, lines) = await ask(input) { _, _ in (200, Served.answer(Self.all, outputs)) }
        #expect(sources(models) == [.bundled, .host, .bundled])
        #expect(lines.isEmpty)
    }

    @Test("The log names each model's source, so a capture the host served can be told from one it did not")
    func loggedSources() async throws {
        let input = try await HostCapture.input()
        var outputs = try await Served.outputs()
        outputs["completion"] = nil
        let answer = Served.answer(Self.all, outputs)
        let (models, _) = await ask(input) { _, _ in (200, answer) }
        let lines = LogLines()
        let estimator = try Estimator(
            models: BundledModels(), foodDatabase: HostCapture.foodDatabase, order: .default, buildStamp: "test", log: lines.log
        )
        _ = await estimator.using(models).run(input)
        let sources = lines.all.filter { $0.hasPrefix("event=model.source ") }
        #expect(sources == [("segmenter", "host"), ("reconstruction", "host"), ("depth_completion", "bundled")].map {
            "event=model.source id=\(input.attempt.uuidString) code=\($0.0) source=\($0.1)"
        })
    }

    @Test("With no bundled reconstruction and none served, the capture goes on without one")
    func noReconstruction() async throws {
        let input = try await HostCapture.input()
        let (models, lines) = await ask(input, bundled: BundledModels(withReconstruction: false)) { _, _ in (503, Data()) }
        #expect(models.reconstruction == nil)
        #expect(lines == ["event=host.failed code=status status=503"])
        let estimator = try Estimator(models: BundledModels(), foodDatabase: HostCapture.foodDatabase, order: .default, buildStamp: "test")
        let estimate = try #require(Self.estimate(await estimator.using(models).run(input)))
        #expect(estimate.models.map { $0.role } == [.segmenter, .depthCompletion])
    }

    // MARK: Support

    /// Asks the host at `address`, answered by `handler`, and gives the models and the log's lines.
    private func ask(
        _ input: CaptureInput, address: String = Self.address, bundled: any ModelProvider = BundledModels(),
        deadline: Duration = .seconds(5), headers: [String: String] = Served.headers, _ handler: @escaping StubProtocol.Handler
    ) async -> (HostModels, [String]) {
        StubProtocol.reset(Self.host)
        StubProtocol.handle(Self.host, headers: headers, handler)
        let lines = LogLines()
        let models = await HostModels.ask(
            input, address: address, bundled: bundled, log: lines.log, session: StubProtocol.session(), deadline: deadline
        )
        // Each line names the attempt; the tests compare the rest.
        let id = " id=\(input.attempt.uuidString)"
        #expect(lines.all.allSatisfy { $0.contains(id) })
        return (models, lines.all.map { $0.replacingOccurrences(of: id, with: "") })
    }

    /// Each model's source: the segmenter's, the reconstruction's and the completion's.
    private func sources(_ models: HostModels) -> [ModelSource?] {
        [models.segmenter.identity.source, models.reconstruction?.identity.source, models.depthCompletion.identity.source]
    }

    private static func estimate(_ record: AttemptRecord) -> Estimate? {
        if case .estimate(let estimate) = record.outcome { estimate } else { nil }
    }
}
