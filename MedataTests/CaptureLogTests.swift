@testable import Estimation
import Foundation
@testable import Medata
import Platform
import Synchronization
import Testing

/// What one capture leaves in the log for the phone checks to read (estimation 2.8; design, Testing
/// Strategy, checks 3, 8, 9, 15 and 18), from the tap to the review, and what its record holds for
/// checks 13, 17 and 19. The model host's own lines are `HostModelsTests`' in the package.
@MainActor
final class CaptureLogTests {
    private let suite = "CaptureLogTests-\(UUID())"
    private let defaults: UserDefaults
    private let kept = Kept()

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func aTwoViewCaptureWithARemoteAnswerLeavesEveryLineTheChecksRead() async throws {
        defaults.set(true, forKey: RemoteServices.onKey)
        let draft = try await capture(.twoView)
        let id = "id=\(draft.input.attempt.uuidString)"
        let lines = kept.lines

        #expect(lines.filter { $0.hasPrefix("event=shutter.fired ") } == [
            "event=shutter.fired \(id) code=topDown", "event=shutter.fired \(id) code=oblique",
        ])
        let stages = ["segment.top", "segment.oblique", "foods", "volume.prepare", "volume.measure", "nutrients", "confidence", "remote"]
        let expected = stages.flatMap { ["event=stage.start \(id) code=\($0)", "event=stage.end \(id) code=\($0) ms="] }
        #expect(lines.filter { $0.hasPrefix("event=stage.") }.map(Self.withoutDuration) == expected)

        // Each shape model's own lines, in turn, inside `volume.prepare` (check 15).
        let start = try #require(lines.firstIndex(of: "event=stage.start \(id) code=volume.prepare"))
        let end = try #require(lines.firstIndex { $0.hasPrefix("event=stage.end \(id) code=volume.prepare ms=") })
        #expect(lines[start...end].filter { $0.hasPrefix("event=model.start") || $0.hasPrefix("event=model.end") }.map(Self.withoutDuration) == [
            "event=model.start code=reconstruction", "event=model.end code=reconstruction ms=",
            "event=model.start code=depth_completion", "event=model.end code=depth_completion ms=",
        ])

        // Check 18.
        #expect(lines.filter { $0.hasPrefix("event=model.source ") } == ["segmenter", "reconstruction", "depth_completion"].map {
            "event=model.source \(id) code=\($0) source=stub"
        })

        // Check 9: once, when the on-device estimate has ended.
        let memory = lines.indices.filter { lines[$0].hasPrefix("event=estimate.memory \(id) available_mb=") }
        #expect(memory.count == 1)
        let confidence = try #require(lines.firstIndex { $0.hasPrefix("event=stage.end \(id) code=confidence") })
        #expect(try #require(memory.first) > confidence)
    }

    /// 2.8 and platform 2.5: a line is an event and fields of known kinds, whose words are fixed identifiers.
    @Test func noLineHoldsAFoodAPhotoAKeyOrACarbohydrateValue() async throws {
        defaults.set(true, forKey: RemoteServices.onKey)
        let draft = try await capture(.twoView)
        #expect(draft.remote?.outcome == .answered)
        #expect(!kept.lines.isEmpty)
        let keys: Set = ["event", "id", "code", "ms", "source", "available_mb"]
        for line in kept.lines {
            let fields = line.split(separator: " ").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
            #expect(fields.allSatisfy { $0.count == 2 && keys.contains($0[0]) }, "\(line)")
            for word in ["rice", Self.key, "grams", "carbohydrate"] {
                #expect(!line.localizedCaseInsensitiveContains(word), "\(line)")
            }
        }
    }

    /// The estimation log and the bundles are written from this record (training 11.2, 12.2).
    @Test(arguments: [CapturePath.oneView, .twoView])
    func theRecordHoldsEachStagesDurationEveryMethodsVolumesAndWhetherDepthWasCaptured(path: CapturePath) async throws {
        _ = try await capture(path)
        try await until { !kept.records.isEmpty }
        let record = try #require(kept.records.first)
        #expect(record.stages.map(\.stage) == Stage.allCases.filter { path == .twoView || $0 != .segmentOblique })
        #expect(record.input.top.depth != nil)
        guard case .estimate(let estimate) = record.outcome else {
            Issue.record("not an estimate: \(record.outcome)")
            return
        }
        let methods = try #require(estimate.foods.first).methods.map(\.method)
        #expect(Set([MethodName.depth, .fused, .scaled, .own]).isSubset(of: methods))
    }

    @Test func withDepthSensorOffTheRecordHoldsNoDepth() async throws {
        _ = try await capture(.oneView, FixedFrameSource.Options(hasDepthSensor: false))
        try await until { !kept.records.isEmpty }
        let record = try #require(kept.records.first)
        #expect(record.input.top.depth == nil && !record.input.settings.hasDepthSensor)
        #expect(!kept.lines.contains { $0.contains("code=depth_completion") }, "the completion model did not run")
    }

    // MARK: Support

    private nonisolated static let key = "secret-key"

    /// A line with nothing after `ms=`.
    private static func withoutDuration(_ line: String) -> String {
        line.replacing(/ms=\d+$/, with: "ms=")
    }

    /// Takes a capture on `path` and gives the draft its review opens with.
    private func capture(_ path: CapturePath, _ options: FixedFrameSource.Options = FixedFrameSource.Options()) async throws -> MealDraft {
        defaults.set(path.rawValue, forKey: CaptureModel.pathKey)
        let kept = kept
        let log = Log(category: "Capture") { _, line in kept.append(line) }
        let url = try #require(Bundle.main.url(forResource: "remote-models", withExtension: "json"))
        let list = try RemoteModelList.load(Data(contentsOf: url))
        let remote = RemoteServices(list: list, credentials: Keys(), client: { _, _ in Answering() })
        var services = CaptureServices.load(models: .success(StubModels()), developerMode: DeveloperMode(defaults: defaults), remote: remote, log: log)
        services.observers = AttemptObservers([kept], log: log)
        // The simulator puts no limit on the app's memory, so the system gives no figure there.
        services.estimator?.availableMemory = { 512 << 20 }
        let model = CaptureModel(services: services, source: FixedFrameSource(options: options), defaults: defaults, log: log)
        await model.appeared()
        if path == .twoView {
            try await until { model.shutterReady }
            model.shutterTapped()
            try await until { if case .live(.oblique, _?) = model.flow.state { true } else { false } }
        }
        try await until { model.shutterReady }
        model.shutterTapped()
        try await until { if case .review = model.flow.state { true } else { false } }
        guard case .review(let draft) = model.flow.state else { throw TimedOut() }
        return draft
    }

    /// Waits up to 60 seconds for `condition`, which the main actor checks every 10 ms.
    private func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw TimedOut() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private struct TimedOut: Error {}

    private nonisolated struct Answering: RemoteEstimating {
        func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
            RemoteReply(outcome: .answered, body: RemoteCaptureTests.answer, reportedModel: model.modelIdentifier)
        }
    }

    private nonisolated struct Keys: CredentialStore {
        func set(_ secret: String, for key: CredentialKey) throws {}
        func get(_ key: CredentialKey) throws -> String? { CaptureLogTests.key }
        func delete(_ key: CredentialKey) throws {}
    }

    /// The lines the capture logged and the records its observers were given.
    private nonisolated final class Kept: AttemptObserver {
        private let state = Mutex<(lines: [String], records: [AttemptRecord])>(([], []))

        var lines: [String] { state.withLock { $0.lines } }
        var records: [AttemptRecord] { state.withLock { $0.records } }

        func append(_ line: String) { state.withLock { $0.lines.append(line) } }
        func attemptFinished(_ record: AttemptRecord) throws { state.withLock { $0.records.append(record) } }
        func mealRecorded(attempt: UUID) throws {}
    }
}
