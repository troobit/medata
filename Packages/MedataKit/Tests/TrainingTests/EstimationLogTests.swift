import Foundation
import GRDB
import Platform
import Testing
@testable import Estimation
@testable import Training

/// `EstimationLogEntry` and `EstimationLogStore` (training 1.5, 12.2 to 12.4).
struct EstimationLogTests {
    private let database: TrainingDatabase

    init() throws {
        database = try TrainingDatabase()
    }

    private func entry(_ record: AttemptRecord, bundle: BundleState = .written) -> EstimationLogEntry {
        EstimationLogEntry(attempt: record, remote: RemoteSummary(record), bundle: bundle)
    }

    // MARK: the entry

    @Test func anEntryHoldsEveryValueOf12_2And12_3() throws {
        let record = TestAttempt.record()
        let entry = entry(record)

        #expect(entry.attempt == record.input.attempt)
        #expect(entry.time == TestAttempt.takenAt)
        #expect(!entry.recorded)
        #expect(entry.result == .estimate && entry.refusal == nil && entry.error == nil)
        #expect(entry.carbohydrate.map { abs($0 - 48) < 1e-9 } == true)
        #expect(entry.path == .twoView && entry.chosenMethod == "depth")
        #expect(entry.choosableMethods == ["depth", "fused", "depth+fused"])
        #expect(entry.buildStamp == "abc1234-20261224-101500")
        #expect(entry.models == [
            RecordedModel(.segmenter, .bundled, "seg-1"), RecordedModel(.reconstruction, .bundled, "rec-2"), RecordedModel(.depthCompletion, .bundled, "pda-3"),
        ])
        #expect(entry.foodListVersion == FoodList.version && entry.foodDatabaseEdition == "edition-7")
        #expect(entry.durations == TestAttempt.durations)
        #expect(entry.shapeModels == TestAttempt.shapeModels && entry.leastMemoryBytes == 912_000_000)
        #expect(entry.surface == SurfaceFacts(kind: .resting, source: "depth", residual: 1.75))
        #expect(entry.depthCoverage == 0.94 && entry.depthScaleFactor == 1.31 && entry.ownScale == 0.77 && entry.ownScaleReliability == 0.42)
        #expect(entry.stereoPoints == 57)
        #expect(entry.tiltDeviationTop == 1.25 && entry.tiltDeviationOblique == 3.5)
        #expect(entry.confidence == 0.61 && entry.tier == .moderate)
        #expect(entry.factors.map(\.name) == ["segmentation", "view", "scale"])
        #expect(entry.bundle == .written)

        #expect(entry.foods.map(\.food) == ["white_rice", "chips", nil])
        #expect(entry.foods.map(\.name) == ["White rice", "Chips", "Unknown food"])
        let rice = try #require(entry.foods.first)
        #expect(rice.mass == 120 && rice.carbohydrate == 36)
        #expect(rice.methods == [
            "depth": .init(measured: 100, calibrated: 150, factor: 1.5), "fused": .init(measured: 110, calibrated: 110, factor: 1),
            "own": .init(measured: 90, calibrated: 90, factor: 1),
        ])
        #expect(entry.foods[1].methods["own"] == .init(measured: nil, calibrated: nil, factor: 1))

        let remote = try #require(entry.remote)
        #expect(remote.tag == "sonnet5.6" && remote.modelIdentifier == "claude-sonnet-5-6")
        #expect(remote.outcome == .answered && remote.latencyMs == 4200 && remote.cost == nil && !remote.suppliedEstimate)
    }

    @Test func everyMemberSurvivesEncodeAndDecode() throws {
        var entry = entry(TestAttempt.record())
        entry.recorded = true
        entry.refusal = .noScale
        entry.error = "segmenter.failed"
        entry.tierBound = 0.18
        entry.remote?.cost = 0.0123
        // Nothing of the fixture is left at nil, so nothing can be lost unseen. (`own` gives the chips no volume, and `Unknown food` has no figures.)
        for member in Mirror(reflecting: entry).children {
            #expect("\(member.value)" != "nil", "\(member.label ?? "")")
        }

        let decoded = try JSONDecoder().decode(EstimationLogEntry.self, from: JSONEncoder().encode(entry))
        #expect(decoded == entry)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        #expect(Set(object.keys) == Set(Mirror(reflecting: entry).children.compactMap(\.label)))
    }

    @Test(arguments: [AttemptResult.estimate, .refusal, .error])
    func anEntryHoldsHowEachShapeModelEndedAndHowLongItWasWaitedFor(result: AttemptResult) throws {
        for runs in [
            [ModelRun(role: .reconstruction, result: .answered, milliseconds: 2150), ModelRun(role: .depthCompletion, result: .failed, milliseconds: 12)],
            [ModelRun(role: .reconstruction, result: .timeout, milliseconds: 30_000), ModelRun(role: .depthCompletion, result: .busy, milliseconds: 0)],
        ] {
            var record = TestAttempt.record { estimate in
                switch result {
                case .estimate: .estimate(estimate)
                case .refusal: .refused(.noScale, partial: estimate)
                case .error: .failed(kind: nil, partial: nil)
                }
            }
            if result == .error { record.modelOutputs = nil }
            record.shapeModels = runs
            let entry = entry(record)
            #expect(entry.result == result && entry.shapeModels == runs)
            try database.write { try database.entries.insert(entry, in: $0) }
            #expect(try database.entries.entry(entry.attempt)?.shapeModels == runs)
        }
    }

    @Test func anEntryWithNoShapeModelHasNoSuchFieldAndIsRead() throws {
        for runs in [nil, []] as [[ModelRun]?] {
            var record = TestAttempt.record()
            record.shapeModels = runs
            let entry = entry(record)
            let stored = try JSONEncoder().encode(entry)
            #expect(try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])["shapeModels"] == nil)
            #expect(try JSONDecoder().decode(EstimationLogEntry.self, from: stored) == entry)
        }
    }

    /// 12.8: as after an interrupted attempt and in a replay on the Mac.
    @Test func anEntryWithNoLeastMemoryHasNoSuchFieldAndIsRead() throws {
        var record = TestAttempt.record()
        record.leastMemory = nil
        let entry = entry(record)
        let stored = try JSONEncoder().encode(entry)
        #expect(try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])["leastMemoryBytes"] == nil)
        #expect(try JSONDecoder().decode(EstimationLogEntry.self, from: stored) == entry)
    }

    /// 12.4: an entry holds no image. Nothing in the filled entry, at any depth, is bytes.
    @Test func anEntryHoldsNoBytes() {
        func types(in value: Any) -> [String] {
            ["\(type(of: value))"] + Mirror(reflecting: value).children.flatMap { types(in: $0.value) }
        }
        let held = Set(types(in: entry(TestAttempt.record())))
        #expect(held.contains("RecordedModel"))
        #expect(held.filter { $0.contains("Data") || $0.contains("UInt8") || $0.contains("FoodMask") }.isEmpty)
    }

    @Test func aRefusalKeepsItsReasonWhatWasWorkedOutAndThatARemoteModelThenSuppliedTheEstimate() throws {
        let refused = TestAttempt.record { estimate in
            var partial = estimate
            partial.chosenMethod = nil
            partial.totals = Totals()
            return .refused(.noScale, partial: partial)
        }
        let entry = entry(refused)
        #expect(entry.result == .refusal && entry.refusal == .noScale && entry.carbohydrate == nil)
        #expect(entry.surface?.residual == 1.75)
        #expect(entry.foods.count == 3)
        #expect(entry.remote?.suppliedEstimate == true)

        // An answer that was not valid leaves the refusal standing.
        var late = refused
        late.remote?.outcome = .timeout
        #expect(RemoteSummary(late)?.suppliedEstimate == false)
        late.remote = nil
        #expect(RemoteSummary(late) == nil)
    }

    @Test func anErrorKeepsItsDescriptionAndWhatIsKnownOfTheCapture() {
        var failed = TestAttempt.record { _ in .failed(kind: "segmenter.failed", partial: nil) }
        failed.modelOutputs = nil
        let entry = entry(failed)
        #expect(entry.result == .error && entry.error == "segmenter.failed" && entry.refusal == nil)
        #expect(entry.path == .twoView && entry.models.isEmpty && entry.foods.isEmpty)
        #expect(entry.foodListVersion == FoodList.version && entry.foodDatabaseEdition == "edition-7" && !entry.buildStamp.isEmpty)
        #expect(entry.tiltDeviationTop > 0 && entry.tiltDeviationOblique != nil)
    }

    @Test func anErrorARemoteModelAnsweredIsStillAnErrorAndSaysThatItSuppliedTheEstimate() {
        let failed = TestAttempt.record { .failed(kind: "segmenter.failed", partial: $0) }
        let entry = entry(failed)
        #expect(entry.result == .error && entry.error == "segmenter.failed" && entry.carbohydrate == nil && entry.foods.isEmpty)
        #expect(entry.remote?.suppliedEstimate == true)
        var late = failed
        late.remote?.outcome = .timeout
        #expect(RemoteSummary(late)?.suppliedEstimate == false)
    }

    @Test(arguments: [
        ([ModelSource.bundled, .bundled, .bundled], true), ([.stub, .bundled, .bundled], false), ([.bundled, .host, .bundled], false),
        ([.bundled, .bundled, .stub], false),
    ])
    func modelsBundledIsFalseWhereAnyModelIsAStubOrAHosts(sources: [ModelSource], expected: Bool) throws {
        let entry = entry(TestAttempt.record(sources: sources))
        #expect(entry.modelsBundled == expected)
        try database.write { try database.entries.insert(entry, in: $0) }
        #expect(try database.row("estimation_log")?["models_bundled"] == expected)
    }

    @Test func theBenchmarkReadsAnAttemptFromItsEntry() {
        let record = TestAttempt.record()
        #expect(AttemptOutcome(entry(record)) == AttemptOutcome(path: .twoView, modelsBundled: true, result: .estimate, choosable: ["depth", "fused", "depth+fused"]))
    }

    // MARK: the store

    @Test func anInsertedEntryIsReadBackAndItsColumnsSayWhatItHolds() throws {
        let entry = entry(TestAttempt.record(), bundle: .pending)
        try database.write { try database.entries.insert(entry, in: $0) }

        #expect(try database.entries.entry(entry.attempt) == entry)
        #expect(try database.entries.entry(UUID()) == nil)
        let row = try #require(try database.row("estimation_log"))
        #expect(row["attempt"] == entry.attempt.uuidString)
        #expect(row["meal"] == nil as String?)
        #expect(row["time"] == Int64(1_800_000_000_250))
        #expect(row["result"] == "estimate" && row["path"] == "twoView" && row["bundle"] == "pending")
        #expect(row["carbohydrate"] == entry.carbohydrate)
    }

    @Test func settingTheBundleStateChangesTheColumnAndTheEntryTogether() throws {
        var entry = entry(TestAttempt.record(), bundle: .pending)
        try database.write { db in
            try database.entries.insert(entry, in: db)
            try database.entries.setBundle(.failed, attempt: entry.attempt, in: db)
        }
        entry.bundle = .failed
        #expect(try database.entries.entry(entry.attempt) == entry)
        #expect(try database.row("estimation_log")?["bundle"] == "failed")
    }

    @Test func settingTheMealTiesTheRowToItsEventAndSaysWhetherThereWasARow() throws {
        var entry = entry(TestAttempt.record())
        try database.insertEvent(entry.attempt)
        #expect(try database.write { try database.entries.setMeal(attempt: entry.attempt, in: $0) } == false)

        // The event is there, so the row is tied to it as it is made.
        try database.write { try database.entries.insert(entry, in: $0) }
        entry.recorded = true
        #expect(try database.entries.entry(entry.attempt) == entry)
        #expect(try database.row("estimation_log")?["meal"] == entry.attempt.uuidString)
        #expect(try database.write { try database.entries.setMeal(attempt: entry.attempt, in: $0) })
        #expect(try database.entries.entry(entry.attempt) == entry)
    }

    /// The recorder's row over the one `recordMeal` made: the same row, its bundle kept.
    @Test func aSecondInsertUpdatesTheRowAndRemovesNothingThatHangsFromIt() throws {
        let record = TestAttempt.record()
        try database.insertEvent(record.input.attempt)
        try database.write { db in
            var early = entry(record, bundle: .pending)
            early.durations = []
            try database.entries.insert(early, in: db)
            try db.execute(sql: "INSERT INTO bundle VALUES (?, 1, 'x', 0)", arguments: [record.input.attempt.uuidString])
            try database.entries.insert(entry(record, bundle: .written), in: db)
        }
        let stored = try #require(try database.entries.entry(record.input.attempt))
        #expect(stored.bundle == .written && stored.durations == TestAttempt.durations && stored.recorded)
        #expect(try database.count("estimation_log") == 1)
        #expect(try database.count("bundle") == 1)
    }

    @Test func theListIsNewestFirstAndFollowsEveryChange() async throws {
        var iterator = database.entries.observe().makeAsyncIterator()
        #expect(try await iterator.next() == [])

        var early = entry(TestAttempt.record())
        early.time = TestAttempt.takenAt - 60
        let late = entry(TestAttempt.record { .refused(.noVolume, partial: $0) })
        try database.write { try database.entries.insert(late, in: $0) }
        #expect(try await iterator.next()?.map(\.id) == [late.attempt])
        try database.write { try database.entries.insert(early, in: $0) }

        let rows = try #require(try await iterator.next())
        #expect(rows.map(\.id) == [late.attempt, early.attempt])
        #expect(rows.map(\.result) == [.refusal, .estimate])
        #expect(rows.map(\.carbohydrate) == [nil, early.carbohydrate])
        #expect(rows[1].time == early.time)
    }
}
