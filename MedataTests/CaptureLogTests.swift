import Estimation
import Foundation
@testable import Medata
import Platform
import Synchronization
import Testing

/// The log lines the phone checks read (estimation design, Testing Strategy, and tasks 30): one
/// capture through the capture page's model leaves each of them, and nothing a line must not hold.
@MainActor
struct CaptureLogTests {
    private final class Lines: Sendable {
        private let lines = Mutex<[String]>([])

        var all: [String] { lines.withLock { $0 } }
        func add(_ line: String) { lines.withLock { $0.append(line) } }
    }

    private final class Records: AttemptObserver {
        private let kept = Mutex<[AttemptRecord]>([])
        var all: [AttemptRecord] { kept.withLock { $0 } }
        func attemptFinished(_ record: AttemptRecord) { kept.withLock { $0.append(record) } }
        func mealRecorded(attempt: UUID) {}
    }

    /// Answers every food it is sent as dal.
    private struct Provider: RemoteEstimating {
        func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
            let foods = request.foods.map { #"{"number":\#($0.number),"name":"Dal","closest":"lentils","grams":80,"carbohydrate":14}"# }
            return RemoteReply(outcome: .answered, body: #"{"foods":[\#(foods.joined(separator: ","))]}"#, reportedModel: model.modelIdentifier)
        }
    }

    private struct Timeout: Error {}

    private static let key = "not a real key"
    private let defaults: UserDefaults
    private let lines = Lines()
    private let records = Records()

    init() throws {
        let suite = "capture-log-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureDefaults.path)
        // The fixed frame looks straight down for both photos, so the oblique tilt is unlocked (13.9).
        DeveloperMode(defaults: defaults).isOn = true
        defaults.set(true, forKey: CaptureDefaults.obliqueTiltUnlocked)
        defaults.set(true, forKey: RemoteDefaults.isOn)
    }

    private func model() -> CaptureModel {
        let store = RemoteEstimationStore(models: AppModels.remote.models, defaults: defaults, credentials: DebugSources.MemoryCredentials())
        store.setKey(Self.key, for: .anthropic)
        let lines = lines
        var services = CaptureServices(
            models: StubModels(), foodDatabase: AppModels.foodDatabase, order: .default, developerMode: DeveloperMode(defaults: defaults),
            remote: store, defaults: defaults, log: Log(category: "Capture") { level, line in if level != .debug { lines.add(line) } }, makeSource: { FixedFrameSource() }
        )
        services.camera = .fixed(true)
        services.observers = AttemptObservers([records])
        services.remoteClient = { _, _ in Provider() }
        let model = CaptureModel(services: services)
        // As the page reads the scene phase in the foreground.
        model.sceneActive(true)
        return model
    }

    private func wait(for what: Comment, until holds: () -> Bool) async throws {
        for _ in 0..<1000 {
            if holds() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("timed out waiting for \(what)")
        throw Timeout()
    }

    /// Takes both photos and waits until the attempt has finished.
    private func capture(_ model: CaptureModel) async throws -> AttemptRecord {
        await model.appeared()
        for awaiting in [PhotoRole.topDown, .oblique] {
            try await wait(for: "the shutter for \(awaiting)") { model.flow.awaiting == awaiting && model.shutterEnabled }
            model.shutterTapped()
        }
        try await wait(for: "the attempt") { !records.all.isEmpty }
        return try #require(records.all.first)
    }

    /// The lines with this event, and the value of each one's `key`.
    private func values(_ key: String, of event: String) -> [String] {
        lines.all.filter { $0.hasPrefix("event=\(event) ") }.compactMap { line in
            line.split(separator: " ").first { $0.hasPrefix("\(key)=") }.map { String($0.dropFirst(key.count + 1)) }
        }
    }

    @Test func oneCaptureLeavesEveryLineThePhoneChecksRead() async throws {
        let record = try await capture(model())
        let id = "id=\(record.input.attempt.uuidString)"
        let all = lines.all

        // Each photo's tap (checks 3 and 8).
        #expect(all.filter { $0.hasPrefix("event=shutter.fired ") } == [
            "event=shutter.fired \(id) code=topDown", "event=shutter.fired \(id) code=oblique",
        ])

        // Each stage's start and end, the end with its duration (checks 3, 8 and 15).
        let stages = ["segment.top", "segment.oblique", "foods", "volume.prepare", "volume.measure", "nutrients", "confidence", "remote"]
        #expect(values("code", of: "stage.start") == stages)
        #expect(values("code", of: "stage.end") == stages)
        #expect(all.filter { $0.hasPrefix("event=stage.") }.allSatisfy { $0.contains(id) })
        #expect(values("ms", of: "stage.end").allSatisfy { Int($0) != nil })

        // Inside `volume.prepare`, each shape model's start and end, the end with its duration (check 15).
        let start = try #require(all.firstIndex(of: "event=stage.start \(id) code=volume.prepare"))
        let end = try #require(all.firstIndex { $0.hasPrefix("event=stage.end \(id) code=volume.prepare ") })
        let inside = all[start..<end]
        for role in ["reconstruction", "depth_completion"] {
            #expect(inside.contains("event=model.start code=\(role)"))
            #expect(inside.contains { $0.hasPrefix("event=model.end code=\(role) ms=") })
        }

        // The least memory left to the app during the estimate, once, at its end (check 9).
        let memory = all.filter { $0.hasPrefix("event=estimate.memory ") }
        #expect(memory.count == 1)
        #expect(memory.first?.contains(id) == true)
        // The record has the same figure, or none where the system gives none.
        #expect(values("bytes", of: "estimate.memory") == ["\(record.leastMemory ?? 0)"] && record.leastMemory != 0)
        #expect(values("bytes", of: "estimate.memory").allSatisfy { Int($0) != nil })

        // Each model's source (check 18).
        #expect(all.filter { $0.hasPrefix("event=estimate.model ") } == [
            "event=estimate.model \(id) code=segmenter source=stub", "event=estimate.model \(id) code=reconstruction source=stub",
            "event=estimate.model \(id) code=depth_completion source=stub",
        ])

        // No food name, photo, key or carbohydrate value.
        guard case .estimate(let estimate) = record.outcome else {
            Issue.record("not an estimate: \(record.outcome)")
            return
        }
        let total = try #require(estimate.totals.carbohydrate)
        let forbidden = estimate.foods.flatMap { [$0.name, $0.food ?? $0.name] } + ["Dal", "lentils", Self.key, "\(total)", "carbohydrate"]
        for line in all {
            #expect(!forbidden.contains { line.localizedCaseInsensitiveContains($0) }, "\(line)")
            #expect(line.count < 200, "\(line)")
        }
    }

    @Test func aModelHostOffTheLocalNetworkIsRefusedWithItsReasonAndTheBundledModelsAreLogged() async throws {
        defaults.set(true, forKey: CaptureDefaults.modelHostOn)
        defaults.set("203.0.113.9:8791", forKey: CaptureDefaults.modelHostAddress)
        let record = try await capture(model())
        let id = "id=\(record.input.attempt.uuidString)"
        #expect(lines.all.filter { $0.hasPrefix("event=host.") } == ["event=host.refused \(id) code=not_local"])
        // In this build the bundled models are the stubs.
        #expect(values("source", of: "estimate.model") == ["stub", "stub", "stub"])
    }

    @Test func theRecordHoldsEachStagesDurationEveryMethodsVolumesAndWhetherDepthWasCaptured() async throws {
        let record = try await capture(model())
        #expect(record.durations.map(\.stage) == Stage.allCases)
        #expect(record.input.top.depth != nil)
        guard case .estimate(let estimate) = record.outcome else {
            Issue.record("not an estimate: \(record.outcome)")
            return
        }
        // Every method the capture allowed, each with a volume for the food; with depth, the depth methods among them.
        let worked = estimate.foods.first?.methods ?? []
        #expect(Set(["depth", "fused", "scaled", "own"]).isSubset(of: worked.map(\.method.rawValue)))
        #expect(worked.allSatisfy { ($0.volume ?? 0) > 0 })
    }
}
