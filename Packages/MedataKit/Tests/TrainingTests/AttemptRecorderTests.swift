import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import Estimation
@testable import Training

/// `AttemptRecorder`: what developer mode keeps of each attempt, and that a failure to keep it
/// goes no further (training 9.1, 9.2, 9.6, 11.1, 11.5, 11.6, 12.1; training design, Recording an attempt).
@MainActor
final class AttemptRecorderTests {
    private let database: TrainingDatabase
    private let suite = "AttemptRecorderTests-\(UUID())"
    private let defaults: UserDefaults
    private let developerMode: DeveloperMode
    private let record = TestAttempt.record()
    /// `publish` at each publish, and the ends of the background work it was in.
    private let published = Lines()

    private var id: UUID { record.input.attempt }

    init() throws {
        database = try TrainingDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
        developerMode = DeveloperMode(defaults: defaults)
        developerMode.isOn = true
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func recorder(
        freeBytes: @escaping @Sendable () -> Int64 = { 1_000_000_000 }, inBackground: @escaping AttemptRecorder.Background = { await $0() }
    ) -> AttemptRecorder {
        AttemptRecorder(
            storage: database.storage, bundles: BundleStore(storage: database.storage, log: database.training), developerMode: developerMode,
            defaults: defaults, freeBytes: freeBytes,
            inBackground: { [published] work in
                await inBackground(work)
                published.add("end")
            },
            publish: { [published, database, id] in published.add("publish \((try? database.entries.entry(id)?.bundle)?.rawValue ?? "none")") }, log: database.training
        )
    }

    private func files(_ name: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: database.directory.appending(path: "developer/\(name)").path)) ?? []
    }

    // MARK: what is kept

    @Test func withDeveloperModeOffNothingIsWritten() async throws {
        developerMode.isOn = false
        await recorder().record(record, remote: nil).value
        #expect(try database.count("estimation_log") == 0 && database.count("bundle") == 0)
        #expect(files("bundles") == [] && files("tmp") == [])
        #expect(database.lines.all == [])
    }

    @Test(arguments: [AttemptResult.estimate, .refusal, .error])
    func eachAttemptGivesOneLogEntryAndOneBundleHoweverItEnded(result: AttemptResult) async throws {
        var record = TestAttempt.record { estimate in
            switch result {
            case .estimate: .estimate(estimate)
            case .refusal: .refused(.noScale, partial: estimate)
            case .error: .failed(kind: "segmenter.failed", partial: nil)
            }
        }
        if result == .error { record.modelOutputs = nil }
        await recorder().record(record, remote: nil).value

        let entry = try #require(try database.entries.entry(record.input.attempt))
        #expect(entry.result == result && entry.bundle == .written && !entry.recorded)
        #expect(try database.count("estimation_log") == 1 && database.count("bundle") == 1)
        #expect(files("bundles") == ["\(record.input.attempt.uuidString).medatabundle"] && files("tmp") == [])
        #expect(database.errors.all == [])
    }

    /// As the capture flow tells it: the remote request's facts come from the attempt's own record.
    @Test func asAnObserverItRecordsTheAttemptWithItsRemoteRequest() async throws {
        let observers = AttemptObservers([recorder()])
        observers.attemptFinished(record)
        observers.mealRecorded(attempt: id)
        try await until { try self.database.entries.entry(self.id)?.bundle == .written }
        #expect(try database.entries.entry(id)?.remote == RemoteSummary(record))
    }

    @Test func whatTheRemoteRequestCameToReachesTheEntry() async throws {
        let remote = RemoteSummary(
            tag: "sonnet5.6", modelIdentifier: "claude-sonnet-5-6", outcome: .answered, latencyMs: 4200, cost: 0.0123, suppliedEstimate: true
        )
        await recorder().record(record, remote: remote).value
        #expect(try database.entries.entry(id)?.remote == remote)
    }

    // MARK: whether a bundle is written

    @Test func withCaptureBundlesOffTheEntrySaysOffAndThereIsNoBundle() async throws {
        defaults.set(false, forKey: AttemptRecorder.captureBundlesKey)
        // Off is what the entry says with little storage left too.
        await recorder(freeBytes: { 0 }).record(record, remote: nil).value
        #expect(try database.entries.entry(id)?.bundle == .off)
        #expect(try database.count("bundle") == 0 && files("bundles") == [])
    }

    @Test(arguments: [(Int64(999_999_999), BundleState.skipped), (1_000_000_000, .written)])
    func aBundleIsSkippedBelowOneGigabyteFree(free: Int64, expected: BundleState) async throws {
        await recorder(freeBytes: { free }).record(record, remote: nil).value
        #expect(try database.entries.entry(id)?.bundle == expected)
        #expect(files("bundles").count == (expected == .written ? 1 : 0))
        #expect(database.errors.all == [])
    }

    // MARK: failures

    @Test func aBundleThatCannotBeWrittenIsFailedAndLoggedAndTheEntryStays() async throws {
        try database.refuseInserts(into: "bundle")
        await recorder().record(record, remote: nil).value
        #expect(try database.entries.entry(id)?.bundle == .failed)
        #expect(files("bundles") == [] && files("tmp") == [])
        #expect(database.errors.all.count == 1 && database.errors.all[0].hasPrefix("event=bundle.failed id=\(id.uuidString) code="))
    }

    @Test func anEntryThatCannotBeWrittenIsLoggedAndLeavesNoBundle() async throws {
        try database.refuseInserts(into: "estimation_log")
        await recorder().record(record, remote: nil).value
        #expect(try database.count("estimation_log") == 0 && database.count("bundle") == 0)
        #expect(files("bundles") == [] && files("tmp") == [])
        #expect(database.errors.all.count == 1 && database.errors.all[0].hasPrefix("event=log_entry.failed id=\(id.uuidString) code="))
    }

    /// The system's time runs out while the bundle is being written.
    @Test func aWriteCutShortInTheBackgroundLeavesNoFileAndIsFailed() async throws {
        let recorder = recorder(inBackground: { work in
            let task = Task { await work() }
            task.cancel()
            await task.value
        })
        await recorder.record(record, remote: nil).value
        #expect(try database.entries.entry(id)?.bundle == .failed)
        #expect(try database.count("bundle") == 0)
        #expect(files("bundles") == [] && files("tmp") == [])
        #expect(database.errors.all == ["event=bundle.failed id=\(id.uuidString) code=Swift.CancellationError.1"])
    }

    // MARK: after the result is on screen

    @Test func recordReturnsBeforeAnythingIsWritten() async throws {
        let returned = Mutex(false)
        let sawTheReturn = Mutex(false)
        let recorder = recorder(freeBytes: {
            // On the recorder's own task, before its first write.
            let end = ContinuousClock.now + .seconds(5)
            while !returned.withLock({ $0 }), ContinuousClock.now < end { usleep(1000) }
            sawTheReturn.withLock { $0 = returned.withLock { $0 } }
            return .max
        })
        let writing = recorder.record(record, remote: nil)
        returned.withLock { $0 = true }
        await writing.value
        #expect(sawTheReturn.withLock { $0 })
        #expect(try database.entries.entry(id)?.bundle == .written)
    }

    // MARK: the attempt's meal

    /// `Record` was tapped before the recorder's task ran.
    @Test func theRowRecordMealMadeIsUpdatedAndStaysTiedToItsMeal() async throws {
        let draft = TestAttempt.draft(id)
        var early = EstimationLogEntry(attempt: record, remote: nil, bundle: .pending)
        early.durations = []
        _ = try await database.recorder.recordMeal(
            draft, extras: MealExtras(storage: database.storage, log: database.training).writing(attempt: id, entry: early, weighed: nil)
        )
        await recorder().record(record, remote: RemoteSummary(record)).value

        let entry = try #require(try database.entries.entry(id))
        #expect(entry.recorded && entry.bundle == .written && entry.durations == TestAttempt.durations && entry.remote != nil)
        #expect(try database.count("estimation_log") == 1)
        #expect(try database.row("estimation_log")?["meal"] == id.uuidString)
    }

    @Test func whereTheMealIsStoredAndHasNoRowTheRowIsMadeTiedToIt() async throws {
        try database.insertEvent(id)
        await recorder().record(record, remote: nil).value
        #expect(try database.row("estimation_log")?["meal"] == id.uuidString)
        #expect(try database.entries.entry(id)?.recorded == true)
    }

    // MARK: the kept input

    private var inputs: KeptInputs { KeptInputs(storage: database.storage, log: database.training) }

    /// As the capture flow tells it, up to the stage that is under way.
    private func start(_ recorder: AttemptRecorder, stages: [String] = ["segment.top", "volume.prepare"]) async {
        let observers = AttemptObservers([recorder])
        await observers.attemptStarted(record.input, context: record.context)
        for stage in stages { observers.started(stage, attempt: id) }
    }

    /// What `AppData` does at a launch, in its order.
    private func launch(freeBytes: @escaping @Sendable () -> Int64 = { 1_000_000_000 }, inBackground: @escaping AttemptRecorder.Background = { await $0() }) async {
        BundleStore(storage: database.storage, log: database.training).cleanUp()
        let kept = inputs.attempts()
        await recorder(freeBytes: freeBytes, inBackground: inBackground).recover(kept)
    }

    private func bundle() throws -> CaptureBundle {
        try CaptureBundle(contentsOf: database.directory.appending(path: "developer/bundles/\(id.uuidString).medatabundle"))
    }

    private func setUp(_ state: BundleState) throws {
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: record, remote: nil, bundle: state), in: $0) }
    }

    @Test func theInputIsKeptWhenTheStartReturnsAndGoesOnceTheBundleIsWritten() async throws {
        let recorder = recorder()
        await start(recorder)
        #expect(inputs.attempts() == [id] && inputs.mark(of: id) == "volume.prepare")
        await recorder.record(record, remote: nil).value
        #expect(files("inputs") == [] && files("bundles").count == 1)
        #expect(try bundle().modelOutputs == record.modelOutputs)
        #expect(database.errors.all == [])
    }

    @Test func noInputIsKeptWithDeveloperModeOrCaptureBundlesOffOrUnderOneGigabyteFree() async {
        await start(recorder(freeBytes: { 999_999_999 }))
        #expect(files("inputs") == [])
        defaults.set(false, forKey: AttemptRecorder.captureBundlesKey)
        await start(recorder())
        #expect(files("inputs") == [])
        defaults.set(true, forKey: AttemptRecorder.captureBundlesKey)
        developerMode.isOn = false
        await start(recorder())
        #expect(files("inputs") == [] && database.lines.all == [])
    }

    @Test(arguments: [BundleState.off, .skipped, nil])
    func theInputGoesWhereNoBundleIsToBeWrittenAnyMore(state: BundleState?) async throws {
        await start(recorder())
        if state == .off { defaults.set(false, forKey: AttemptRecorder.captureBundlesKey) }
        if state == nil { developerMode.isOn = false }
        await recorder(freeBytes: { state == .skipped ? 0 : .max }).record(record, remote: nil).value
        #expect(try database.entries.entry(id)?.bundle == state)
        #expect(files("inputs") == [])
    }

    @Test func theInputOfACancelledAttemptGoes() async {
        let recorder = recorder()
        await start(recorder)
        AttemptObservers([recorder]).attemptCancelled(attempt: id)
        #expect(files("inputs") == [])
    }

    @Test func anInputThatCannotBeKeptIsLoggedAndTheAttemptIsRecordedAsWithoutIt() async throws {
        try Data().write(to: database.directory.appending(path: "developer/inputs"))
        let recorder = recorder()
        await start(recorder)
        #expect(database.errors.all.count == 1 && database.errors.all[0].hasPrefix("event=input.failed id=\(id.uuidString) code="))
        await recorder.record(record, remote: nil).value
        #expect(try database.entries.entry(id)?.bundle == .written)
    }

    // MARK: the publish (15.12)

    @Test func aBundleWrittenIsFollowedByOnePublishInTheSameBackgroundWork() async throws {
        await recorder().record(record, remote: nil).value
        #expect(published.all == ["publish written", "end"])
    }

    @Test(arguments: [BundleState.off, .skipped, .failed])
    func whereNoBundleIsWrittenNothingIsPublished(state: BundleState) async throws {
        if state == .off { defaults.set(false, forKey: AttemptRecorder.captureBundlesKey) }
        if state == .failed { try database.refuseInserts(into: "bundle") }
        await recorder(freeBytes: { state == .skipped ? 0 : .max }).record(record, remote: nil).value
        #expect(try database.entries.entry(id)?.bundle == state && published.all == ["end"])
    }

    /// It publishes once, after every recovery.
    @Test(arguments: [false, true])
    func aRecoveredBundleIsLeftToTheLaunchsPublish(hasRow: Bool) async throws {
        await start(recorder())
        if hasRow { try setUp(.failed) }
        await launch()
        #expect(try database.entries.entry(id)?.bundle == .written && published.all == ["end"])
    }

    // MARK: launch

    /// 11.10: the app ended while the volume step ran.
    @Test func anInterruptedAttemptGetsItsBundleAndAnEntryThatNamesTheStage() async throws {
        await start(recorder())
        await launch()
        let entry = try #require(try database.entries.entry(id))
        #expect(entry.result == .error && entry.error == "interrupted.volume.prepare" && entry.bundle == .written && entry.leastMemoryBytes == nil)
        #expect(entry.buildStamp == record.context.buildStamp && entry.foodDatabaseEdition == record.context.foodDatabaseEdition)
        let bundle = try bundle()
        #expect(bundle.input == record.input && bundle.context == record.context && bundle.modelOutputs == nil)
        #expect(files("inputs") == [] && files("tmp") == [])
        #expect(database.lines.all.contains("event=attempt.interrupted id=\(id.uuidString) code=interrupted.volume.prepare"))
        #expect(database.lines.all.last == "event=bundle.recovered id=\(id.uuidString)" && database.errors.all == [])
        // The next launch has nothing to do.
        await launch()
        #expect(try database.count("estimation_log") == 1 && database.count("bundle") == 1)
    }

    @Test(arguments: [(Int64(0), BundleState.skipped), (.max, .off)])
    func anInterruptedAttemptHasItsEntryWhereNoBundleIsToBeWritten(free: Int64, state: BundleState) async throws {
        await start(recorder())
        if state == .off { defaults.set(false, forKey: AttemptRecorder.captureBundlesKey) }
        await launch(freeBytes: { free })
        #expect(try database.entries.entry(id)?.error == "interrupted.volume.prepare" && database.entries.entry(id)?.bundle == state)
        #expect(files("inputs") == [] && files("bundles") == [])
    }

    /// 11.12: a write that threw, and one the app's end cut short, which leaves the row `pending`.
    @Test(arguments: [true, false])
    func aBundleThatWasNotWrittenIsWrittenAtTheNextLaunchAndTheResultStays(threw: Bool) async throws {
        await start(recorder())
        if threw {
            await recorder(inBackground: { work in
                let task = Task { await work() }
                task.cancel()
                await task.value
            }).record(record, remote: RemoteSummary(record)).value
            #expect(try database.entries.entry(id)?.bundle == .failed)
        } else {
            try setUp(.pending)
        }
        #expect(inputs.attempts() == [id])
        var expected = try #require(try database.entries.entry(id))
        await launch()
        expected.bundle = .written
        #expect(try database.entries.entry(id) == expected)
        #expect(try bundle().input == record.input && bundle().modelOutputs == nil)
        #expect(try bundle().manifest.buildStamp == record.context.buildStamp)
        #expect(files("inputs") == [] && database.lines.all.last == "event=bundle.recovered id=\(id.uuidString)")
        #expect(!database.lines.all.contains { $0.hasPrefix("event=attempt.interrupted") })
    }

    @Test func aFailedBundleIsSkippedAtTheNextLaunchUnderOneGigabyteFree() async throws {
        await start(recorder())
        try setUp(.failed)
        await launch(freeBytes: { 0 })
        #expect(try database.entries.entry(id)?.bundle == .skipped && database.entries.entry(id)?.result == .estimate)
        #expect(files("inputs") == [] && files("bundles") == [])
    }

    @Test(arguments: [false, true])
    func eachInputIsTriedOnce(hasRow: Bool) async throws {
        await start(recorder())
        if hasRow { try setUp(.failed) }
        await launch(inBackground: { work in
            let task = Task { await work() }
            task.cancel()
            await task.value
        })
        #expect(try database.entries.entry(id)?.bundle == .failed)
        #expect(files("inputs") == [] && files("bundles") == [] && files("tmp") == [])
        await launch()
        #expect(try database.entries.entry(id)?.bundle == .failed && database.count("bundle") == 0)
    }

    @Test(arguments: [BundleState.written, .off, .skipped])
    func theInputOfAnAttemptWhoseBundleIsSettledIsRemoved(state: BundleState) async throws {
        await start(recorder())
        try setUp(state)
        await launch()
        #expect(try database.entries.entry(id)?.bundle == state)
        #expect(files("inputs") == [] && files("bundles") == [])
    }

    /// 9.5: its row went with its meal, and its files stayed.
    @Test func anInputThatOutlivedItsMealGivesNoEntry() async throws {
        await start(recorder(), stages: ["volume.prepare", KeptInputs.ended])
        await launch()
        #expect(try database.count("estimation_log") == 0 && files("bundles") == [] && files("inputs") == [])
    }

    @Test func aDamagedInputGivesNoEntryAndIsRemoved() async throws {
        await start(recorder())
        try Data("cut".utf8).write(to: database.directory.appending(path: "developer/inputs/\(id.uuidString).medatabundle"))
        await launch()
        #expect(try database.count("estimation_log") == 0 && files("bundles") == [] && files("inputs") == [])
        #expect(database.errors.all.count == 1 && database.errors.all[0].hasPrefix("event=input.failed id=\(id.uuidString) code="))
    }

    @Test func withDeveloperModeOffAnInputFoundIsRemovedAndNothingIsWritten() async throws {
        await start(recorder())
        developerMode.isOn = false
        await launch()
        #expect(try database.count("estimation_log") == 0 && files("bundles") == [] && files("inputs") == [])
    }

    private func until(_ condition: () throws -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(20)
        while try !condition() {
            try #require(ContinuousClock.now < end, "timed out")
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
