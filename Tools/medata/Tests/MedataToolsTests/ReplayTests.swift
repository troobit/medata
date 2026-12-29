import ArgumentParser
import CoreML
import Foundation
import MedataKit
import Platform
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata replay`: the estimator run again over what a bundle holds (training 8.1 to 8.3, 16.12, 17.5).
struct ReplayTests {
    private let folder: TemporaryFolder
    private let test: TestCorpus

    init() throws {
        folder = try TemporaryFolder()
        test = try TestCorpus()
    }

    /// The bundle of an attempt, written and read again.
    private func bundle(_ record: AttemptRecord) throws -> CaptureBundle {
        let file = folder.url.appending(path: UUID().uuidString)
        try CaptureBundle.write(record, to: file)
        return try CaptureBundle(contentsOf: file)
    }

    private func estimate(_ record: AttemptRecord) throws -> Estimate {
        guard case .estimate(let estimate) = record.outcome else {
            Issue.record("not an estimate: \(record.outcome)")
            throw Refusal("not an estimate")
        }
        return estimate
    }

    /// A table's rows by column, as the JSON has them.
    private func rows(_ table: String, _ report: Report) throws -> [[String: Any]] {
        let json = try #require(JSONSerialization.jsonObject(with: report.json()) as? [String: Any])
        return try #require(json[table] as? [[String: Any]])
    }

    // MARK: as recorded

    /// Given models of the versions the bundle names, which would throw if they were run.
    @Test(arguments: [CapturePath.oneView, .twoView])
    func aBundleReplaysToItsTotalAndRunsNoModel(path: CapturePath) async throws {
        let record = await TestCapture.record(try await TestCapture.input(path: path))
        let recorded = try estimate(record)
        #expect(try #require(recorded.totals.carbohydrate) > 1)
        var failing = TestModels()
        failing.segmenterModel = TestSegmenter(fails: true)
        for models in [GivenModels(), failing.given] {
            let again = try await Replay(models: .success(models)).run(try bundle(record))
            #expect(try abs(#require(estimate(again).totals.carbohydrate) - #require(recorded.totals.carbohydrate)) <= 0.01)
            // Not only the total: every number the phone recorded.
            var estimate = try estimate(again)
            estimate.buildStamp = recorded.buildStamp
            #expect(estimate == recorded)
            #expect(again.modelOutputs == record.modelOutputs)
            #expect(again.choosable == record.choosable && again.scaleAtSurface == record.scaleAtSurface)
        }
    }

    /// What the phone's log names at launch is what a bundle names (4.1, 4.7).
    @Test func aBundlesManifestHoldsTheVersionsTheLaunchLineHolds() async throws {
        let models = TestModels()
        let manifest = try bundle(await TestCapture.record(try await TestCapture.input(), models: models)).manifest
        #expect(models.identities.map(\.identity.version) == ["seg-1", "rec-1", "pda-1"])
        #expect(manifest.models == models.identities)
    }

    /// They come from the photos' pixels, which the Mac may decode a little differently.
    @Test func thePointsPlacedFromTwoPhotosAreTheRecordedOnes() async throws {
        let input = try await TestCapture.input(path: .twoView, hasDepth: false)
        var record = await TestCapture.record(input)
        let points = (0..<24).map { StereoPoints.Point(pixel: PixelPoint(x: 70 + Double($0 % 6) * 3, y: 52 + Double($0 / 6) * 4), depth: 330) }
        #expect(record.modelOutputs?.volume?.blobs["stereo"].map(StereoPoints.decoded)?.count != 24)
        record.modelOutputs?.volume?.blobs["stereo"] = try StereoPoints.encoded(points)
        let again = try await Replay().run(try bundle(record))
        #expect(try estimate(again).stereoPoints == 24 && estimate(again).chosenMethod == .stereo)
        // With another reconstruction they are placed again, from what it shows.
        let models = GivenModels(reconstruction: TestReconstruction(identity: ModelIdentity(source: .bundled, version: "rec-2")))
        #expect(try await Replay(models: .success(models)).run(try bundle(record)).modelOutputs?.volume?.blobs["stereo"].map(StereoPoints.decoded)?.count != 24)
    }

    @Test func everyDifferenceIsReportedAndEachLargerOneIsAMismatch() async throws {
        let same = await TestCapture.record(try await TestCapture.input())
        let total = try #require(try estimate(same).totals.carbohydrate)
        func changed(_ outcome: EstimateOutcome) async throws -> AttemptRecord {
            var record = same
            record.input.attempt = UUID()
            record.outcome = outcome
            return record
        }
        func with(total: Double) throws -> EstimateOutcome {
            var estimate = try estimate(same)
            estimate.totals.carbohydrate = total
            return .estimate(estimate)
        }
        let near = try await changed(with(total: total - 0.009))
        let far = try await changed(with(total: total + 0.011))
        let refused = try await changed(.refused(.noScale, partial: nil))
        for record in [same, near, far, refused] { try test.add(record) }

        let report = try await Replay().report([], in: test.corpus, asRecorded: true)
        let captures = try rows("captures", report)
        #expect(captures.count == 4 && captures.allSatisfy { $0["status"] as? String == "replayed" })
        func difference(_ record: AttemptRecord, in rows: [[String: Any]]) -> Double? {
            rows.first { $0["attempt"] as? String == record.input.attempt.uuidString }?["difference"] as? Double
        }
        #expect(difference(same, in: captures) == 0)
        #expect(abs(try #require(difference(near, in: captures)) - 0.009) < 1e-9)
        #expect(abs(try #require(difference(far, in: captures)) + 0.011) < 1e-9)
        #expect(difference(refused, in: captures) == nil)

        let mismatches = try rows("mismatches", report)
        #expect(Set(mismatches.compactMap { $0["attempt"] as? String }) == Set([far, refused].map(\.input.attempt.uuidString)))
        let other = try #require(mismatches.first { $0["attempt"] as? String == refused.input.attempt.uuidString })
        #expect(other["result"] as? String == "estimate" && other["recorded_result"] as? String == "refusal" && other["difference"] is NSNull)
        // `Unknown food` alone is an estimate with no total, and still no refusal.
        var unknown = await TestCapture.record(try await TestCapture.input(), models: TestModels(segmenterModel: TestSegmenter(food: FoodList.unknownFood)))
        #expect(AttemptResult(unknown.outcome) == .estimate && unknown.outcome.carbohydrate == nil)
        unknown.outcome = .refused(.noScale, partial: nil)
        try test.add(unknown)
        let one = try await Replay().report([unknown.input.attempt], in: test.corpus, asRecorded: true)
        #expect(try rows("mismatches", one).count == 1)

        // Over the three with both totals, whatever its sign.
        let largest = try #require(try rows("carbohydrate", report).first)
        #expect(largest["captures"] as? Int == 3)
        #expect(abs(try #require(largest["largest_difference"] as? Double) - 0.011) < 1e-9)
        #expect(abs(try #require(largest["mean_difference"] as? Double) - 0.02 / 3) < 1e-9)
        #expect(report.tables.last?.title == "carbohydrate")
        #expect(try rows("carbohydrate", one).first?["largest_difference"] is NSNull)

        // With something given in its place, a difference is what was asked for.
        let given = try await Replay(foodDatabase: TestCapture.database(carbohydrate: 60)).report([], in: test.corpus, asRecorded: false)
        #expect(given.tables.map(\.title) == ["log_entries", "captures", "carbohydrate"])
        #expect(abs(try #require(difference(same, in: rows("captures", given))) - total) < 1e-9)
    }

    // MARK: statuses

    @Test func eachCaptureHasItsStatusWhateverBecomesOfTheOthers() async throws {
        let replayed = await TestCapture.record(try await TestCapture.input())
        let refusing = TestModels(segmenterModel: TestSegmenter(food: FoodList.background))
        let refused = await TestCapture.record(try await TestCapture.input(), models: refusing)
        let failed = await TestCapture.record(try await TestCapture.input(), models: TestModels(segmenterModel: TestSegmenter(fails: true)))
        #expect(AttemptResult(refused.outcome) == .refusal && AttemptResult(failed.outcome) == .error)
        func entries(_ record: AttemptRecord) throws -> [CaptureBundle.Entry] { try CaptureBundle.entries(of: record) }
        func pack(
            _ record: AttemptRecord, _ entries: [CaptureBundle.Entry], to file: URL, manifest change: (inout CaptureBundle.Manifest) -> Void = { _ in }
        ) throws {
            var manifest = try bundle(record).manifest
            change(&manifest)
            try CaptureBundle.pack([CaptureBundle.Entry(name: "manifest.json", pieces: [JSONEncoder().encode(manifest)])] + entries, to: file)
        }
        func another() -> AttemptRecord {
            var record = replayed
            record.input.attempt = UUID()
            return record
        }
        let (newer, lacking, changed, gone, otherList) = (another(), another(), another(), another(), another())

        for record in [replayed, refused, failed] { try test.add(record) }
        try test.add(newer) { file in try pack(newer, entries(newer), to: file) { $0.format = 2 } }
        try test.add(lacking) { file in try pack(lacking, entries(lacking).dropLast(), to: file) }
        try test.add(changed) { file in
            var entries = try entries(changed)
            var bytes = entries[1].pieces.reduce(Data(), +)
            bytes[bytes.startIndex] ^= 1
            entries[1].pieces = [bytes]
            try pack(changed, entries, to: file)
        }
        try test.add(gone) { _ in }
        try test.add(otherList) { file in try pack(otherList, entries(otherList), to: file) { $0.foodListVersion = "2020-01-01.1" } }

        let report = try await Replay().report([], in: test.corpus, asRecorded: true)
        let status = Dictionary(uniqueKeysWithValues: try rows("captures", report).map { ($0["attempt"] as! String, $0["status"] as! String) })
        func of(_ record: AttemptRecord) -> String? { status[record.input.attempt.uuidString] }
        #expect(status.count == 8)
        #expect(of(replayed) == "replayed" && of(refused) == "no estimate" && of(gone) == "missing bundle")
        for record in [failed, newer, lacking, changed, otherList] { #expect(of(record) == "not replayable") }
        #expect(report.skipped.map(\.reason) == ["not in the corpus", "missing bundle", "not replayable"])
        #expect(report.skipped.map(\.count) == [0, 1, 5])
        // A refusal gives what had been worked out, and is what the phone gave.
        #expect(try rows("log_entries", report).count == 2 && rows("mismatches", report).isEmpty)
        #expect(try rows("captures", report).first { $0["status"] as? String == "no estimate" }?["reason"] as? String == "noFood")
    }

    @Test func onlyTheCapturesNamedAreReplayed() async throws {
        let first = await TestCapture.record(try await TestCapture.input())
        try test.add(first)
        try test.add(await TestCapture.record(try await TestCapture.input()))
        let report = try await Replay().report([first.input.attempt, UUID()], in: test.corpus, asRecorded: true)
        #expect(try rows("captures", report).map { $0["attempt"] as? String } == [first.input.attempt.uuidString])
        #expect(report.skipped.map(\.count) == [1, 0, 0])
    }

    // MARK: what is reported

    /// 8.1, 16.12: every member, and each method's volumes, whichever was chosen.
    @Test func theReportIsTheEntryThePhoneLogs() async throws {
        let record = await TestCapture.record(try await TestCapture.input(path: .twoView, userOrder: [.own, .scaled]))
        try test.add(record)
        let report = try await Replay().report([], in: test.corpus, asRecorded: true)
        let row = try #require(try rows("log_entries", report).first)
        let entry = try JSONDecoder().decode(EstimationLogEntry.self, from: JSONSerialization.data(withJSONObject: try #require(row["entry"])))

        var phone = EstimationLogEntry(attempt: record, remote: nil, bundle: .written)
        #expect(entry.durations.map(\.stage) == Stage.allCases)
        (phone.durations, phone.buildStamp) = (entry.durations, entry.buildStamp)
        #expect(entry == phone)
        #expect(entry.chosenMethod == "scaled" && entry.foods.map(\.food) == ["white_rice"])
        #expect(Set(try #require(entry.foods.first).methods.keys) == ["depth", "fused", "scaled", "own"])
        #expect(try #require(entry.foods.first).methods.values.allSatisfy { ($0.measured ?? 0) > 0 })
        #expect(entry.confidence != nil && entry.surface != nil && entry.depthScaleFactor != nil && entry.ownScale != nil && entry.stereoPoints != nil)
    }

    // MARK: what is given

    private func volume(_ method: String, _ record: AttemptRecord) throws -> Double {
        try #require(EstimationLogEntry(attempt: record, remote: nil, bundle: .written).foods.first?.methods[method]?.measured)
    }

    @Test func aFoodDatabaseGivenIsTheOneUsed() async throws {
        let record = await TestCapture.record(try await TestCapture.input())
        let again = try await Replay(foodDatabase: TestCapture.database(carbohydrate: 60, factor: 3)).run(try bundle(record))
        #expect(try abs(#require(estimate(again).totals.carbohydrate) - 4 * #require(estimate(record).totals.carbohydrate)) < 1e-9)
    }

    /// A food the calibration does not list has none of the database's factors either.
    @Test func aCalibrationGivenReplacesTheFactorsOfTheDatabase() async throws {
        let record = await TestCapture.record(try await TestCapture.input())
        let total = try #require(try estimate(record).totals.carbohydrate)
        func calibration(_ factors: String) throws -> CalibrationFile {
            let file = folder.url.appending(path: UUID().uuidString)
            try Data("""
                { "lineage": { "code_commit": "c", "datasets": [], "samples_sha256": "s", "split_seed": 0, "estimator_commit": "e" },
                  "licence": { "sources": [], "strictest": [], "attribution": "" }, "factors": [\(factors)] }
                """.utf8).write(to: file)
            return try CalibrationFile.read(file)
        }
        func factor(_ food: String, _ value: Double, density: Double = 0.8) -> String {
            #"{ "food": "\#(food)", "key": "depth", "factor": \#(value), "status": "calibrated", "device_verified": false, "density": \#(density) }"#
        }
        let fitted = try await Replay(calibration: calibration(factor("white_rice", 0.75))).run(try bundle(record))
        #expect(try abs(#require(estimate(fitted).totals.carbohydrate) - total / 2) < 1e-9)
        #expect(try estimate(fitted).foodDatabaseEdition != "edition-7")
        for other in [factor("pasta", 3), factor("white_rice", 3, density: 0.7)] {
            let without = try await Replay(calibration: calibration(other)).run(try bundle(record))
            #expect(try abs(#require(estimate(without).totals.carbohydrate) - total / 1.5) < 1e-9)
        }
        // Of a database that is given too.
        let both = try await Replay(foodDatabase: TestCapture.database(carbohydrate: 60), calibration: calibration(factor("white_rice", 0.75))).run(try bundle(record))
        #expect(try abs(#require(estimate(both).totals.carbohydrate) - total) < 1e-9)
    }

    @Test(arguments: [nil, [MethodName.fused]])
    func anOrderGivenChoosesTheMethodWhateverTheUserHadSet(userOrder: [MethodName]?) async throws {
        let record = await TestCapture.record(try await TestCapture.input(userOrder: userOrder))
        #expect(try estimate(record).chosenMethod == userOrder?.first ?? .depth)
        let order = EstimateOrder(version: "o", paths: [.oneView: PathOrder(entries: [.method(.scaled), .method(.depth)])])
        #expect(try await estimate(Replay(order: order).run(try bundle(record))).chosenMethod == .scaled)
    }

    /// A model of another version runs; the outputs of the others are the recorded ones.
    @Test func aModelGivenRunsAndTheOthersKeepWhatWasRecorded() async throws {
        let record = await TestCapture.record(try await TestCapture.input())
        let bundle = try bundle(record)
        func replay(_ models: GivenModels) async throws -> AttemptRecord { try await Replay(models: .success(models)).run(bundle) }
        let version = ModelIdentity(source: .bundled, version: "2")

        let segmented = try await replay(GivenModels(segmenter: TestSegmenter(identity: version, food: 1)))
        #expect(try estimate(segmented).foods.map(\.food) == [FoodList.foods[1].key])
        #expect(try estimate(segmented).models.map(\.identity.version) == ["2", "rec-1", "pda-1"])
        #expect(try volume("scaled", segmented) == volume("scaled", record) && volume("fused", segmented) == volume("fused", record))

        let reconstructed = try await replay(GivenModels(reconstruction: TestReconstruction(identity: version, scale: 0.5)))
        #expect(try estimate(reconstructed).models.map(\.identity.version) == ["seg-1", "2", "pda-1"])
        #expect(try volume("own", reconstructed) < volume("own", record) / 2 && volume("fused", reconstructed) == volume("fused", record))

        struct Flat: DepthCompletionModel {
            let identity = ModelIdentity(source: .bundled, version: "2")
            func complete(photo: Data, lens: LensParameters, depth: DepthMap) -> DepthImage {
                DepthImage(size: lens.size, lens: lens, millimetres: [Float](repeating: 350, count: lens.size.count))
            }
        }
        let completed = try await replay(GivenModels(depthCompletion: Flat()))
        #expect(try estimate(completed).models.map(\.identity.version) == ["seg-1", "rec-1", "2"])
        let flat = EstimationLogEntry(attempt: completed, remote: nil, bundle: .written).foods.first?.methods["fused"]?.measured
        #expect(try flat ?? 0 < volume("fused", record) / 10 && volume("own", completed) == volume("own", record))
    }

    /// 17.5: a Mac's model, and a stub, are other models than the build's of the same version.
    @Test(arguments: [ModelSource.host, .stub])
    func aBundleOfAModelHostReplaysWithAModelGiven(source: ModelSource) async throws {
        let host = TestModels(reconstructionModel: TestReconstruction(identity: ModelIdentity(source: source, version: "rec-1"), scale: 0.9))
        let record = await TestCapture.record(try await TestCapture.input(), models: host)
        let asRecorded = try await Replay().run(try bundle(record))
        #expect(try estimate(asRecorded).models[1].identity.source == source && volume("own", asRecorded) == volume("own", record))
        let given = try await Replay(models: .success(GivenModels(reconstruction: TestReconstruction(scale: 0.5)))).run(try bundle(record))
        #expect(try estimate(given).models[1].identity == ModelIdentity(source: .bundled, version: "rec-1"))
        #expect(try volume("own", given) < volume("own", record))
    }

    /// A build with no shape model, whose capture has depth, and one whose capture has none.
    @Test func aCaptureThatNeedsAShapeModelNoOneHasIsNoEstimateAndTheRestGoOn() async throws {
        let none = TestModels(reconstructionModel: nil, depthCompletionModel: nil)
        let without = await TestCapture.record(try await TestCapture.input(hasDepth: false), models: none)
        let with = await TestCapture.record(try await TestCapture.input(), models: none)
        for record in [without, with] { try test.add(record) }
        let report = try await Replay().report([], in: test.corpus, asRecorded: true)
        let captures = Dictionary(uniqueKeysWithValues: try rows("captures", report).map { ($0["attempt"] as! String, $0) })
        #expect(captures[without.input.attempt.uuidString]?["status"] as? String == "no estimate")
        #expect(captures[without.input.attempt.uuidString]?["reason"] as? String == "noSurface")
        #expect(captures[with.input.attempt.uuidString]?["status"] as? String == "replayed")
        #expect(try rows("mismatches", report).isEmpty)
    }

    // MARK: a shape model that gives no answer

    /// On the phone the estimate goes on without it, by `depth`. A figure made without the model says nothing of it.
    @Test(.timeLimit(.minutes(1)), arguments: [ModelRole.reconstruction, .depthCompletion], [ModelRun.Result.failed, .timeout])
    func aShapeModelRunOnTheMacThatGivesNoAnswerIsNoEstimate(role: ModelRole, result: ModelRun.Result) async throws {
        let record = await TestCapture.record(try await TestCapture.input())
        #expect(try estimate(record).chosenMethod == .depth)
        try test.add(record)
        let gate = Gate()
        defer { gate.open() }
        let hold: @Sendable () async throws -> Void = {
            if result == .failed { throw Refusal("a model that fails") }
            await gate.pass()
        }
        let given = role == .reconstruction
            ? GivenModels(reconstruction: HeldReconstruction(hold: hold)) : GivenModels(depthCompletion: HeldCompletion(hold: hold))
        // The segmenter's run is the first, and the reconstruction's the second.
        let limit = limits(short: result == .failed ? nil : role == .reconstruction ? 2 : 3)
        let report = try await Replay(models: .success(given), limit: limit).report([], in: test.corpus, asRecorded: false)

        let capture = try #require(try rows("captures", report).first)
        #expect(capture["status"] as? String == "no estimate" && capture["reason"] as? String == "\(role.rawValue).\(result.rawValue)")
        #expect(capture["carbohydrate"] is NSNull)
        let stored = try JSONSerialization.data(withJSONObject: try #require(try rows("log_entries", report).first?["entry"]))
        let entry = try JSONDecoder().decode(EstimationLogEntry.self, from: stored)
        #expect(entry.result == .error && entry.shapeModels?.first { $0.role == role }?.result == result)
    }

    @Test(arguments: [ModelRun.Result.failed, .timeout, .busy])
    func aShapeModelThatGaveNoAnswerOnThePhoneLeavesTheReplayAsRecorded(result: ModelRun.Result) async throws {
        let phone = TestModels(reconstructionModel: HeldReconstruction { throw Refusal("a model that fails") })
        var record = await TestCapture.record(try await TestCapture.input(), models: phone)
        #expect(record.modelOutputs?.volume?.runs?.map(\.result) == [.failed, .answered])
        record.modelOutputs?.volume?.runs?[0].result = result
        try test.add(record)
        let report = try await Replay().report([], in: test.corpus, asRecorded: true)
        let capture = try #require(try rows("captures", report).first)
        #expect(capture["status"] as? String == "replayed" && capture["difference"] as? Double == 0)
        #expect(try rows("mismatches", report).isEmpty)

        // With other masks the volume step runs again, over what the phone's models gave.
        let segmenter = TestSegmenter(identity: ModelIdentity(source: .bundled, version: "2"), food: 1)
        let again = try await Replay(models: .success(GivenModels(segmenter: segmenter))).run(try bundle(record))
        #expect(try estimate(again).foods.map(\.food) == [FoodList.foods[1].key] && volume("depth", again) > 0)
    }

    /// The process ends while the models run: what it leaves is the kept input and its mark, and the
    /// next process, over the same folder, makes the bundle of them (11.8 to 11.10).
    @MainActor
    @Test func theBundleOfAnInterruptedAttemptReplaysWithASegmenterAlone() async throws {
        let suite = "ReplayTests-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let developerMode = DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite)))
        developerMode.isOn = true
        func process() throws -> (storage: Storage, recorder: AttemptRecorder) {
            let storage = try Storage(directory: folder.url.appending(path: "phone"), schema: Schema.all)
            return (storage, AttemptRecorder(
                storage: storage, bundles: BundleStore(storage: storage), developerMode: developerMode,
                defaults: try #require(UserDefaults(suiteName: suite)), freeBytes: { .max }, inBackground: { await $0() }, publish: {}
            ))
        }
        let whole = await TestCapture.record(try await TestCapture.input())
        let id = whole.input.attempt
        do {
            let ended = try process()
            await ended.recorder.attemptStarted(whole.input, context: whole.context)
            ended.recorder.started("volume.prepare", attempt: id)
            try ended.storage.database.close()
        }
        let next = try process()
        BundleStore(storage: next.storage).cleanUp()
        await next.recorder.recover(KeptInputs(storage: next.storage).attempts())
        let entry = try #require(try EstimationLogStore(storage: next.storage).entry(id))
        #expect(entry.error == "interrupted.volume.prepare" && entry.bundle == .written)

        let file = next.storage.developer.appending(path: "bundles/\(id.uuidString).medatabundle")
        try test.add(AttemptRecord(interrupted: whole.input, context: whole.context)) { try FileManager.default.copyItem(at: file, to: $0) }
        let alone = try await Replay().report([], in: test.corpus, asRecorded: true)
        #expect(try rows("captures", alone).map { $0["status"] as? String } == ["not replayable"])
        let given = try await Replay(models: .success(GivenModels(segmenter: TestSegmenter()))).report([], in: test.corpus, asRecorded: false)
        #expect(try rows("captures", given).map { $0["status"] as? String } == ["replayed"])
        #expect(try estimate(await Replay(models: .success(GivenModels(segmenter: TestSegmenter()))).run(CaptureBundle(contentsOf: file))).chosenMethod == .depth)
    }

    /// An error on the phone leaves no output; with a segmenter there is something to run.
    @Test func aCaptureThatFailedOnThePhoneReplaysWithASegmenter() async throws {
        let failed = await TestCapture.record(try await TestCapture.input(), models: TestModels(segmenterModel: TestSegmenter(fails: true)))
        await #expect(throws: Refusal.self) { try await Replay().run(try bundle(failed)) }
        let again = try await Replay(models: .success(GivenModels(segmenter: TestSegmenter()))).run(try bundle(failed))
        #expect(try estimate(again).foods.map(\.food) == ["white_rice"] && volume("depth", again) > 0)
    }

    /// Its scores and its foods are numbered by the other list, so both have to be given.
    @Test func aCaptureOfAnotherFoodListReplaysWithASegmenterAndAFoodDatabase() async throws {
        var record = await TestCapture.record(try await TestCapture.input())
        var old = TestCapture.database()
        old.foodListVersion = "2020-01-01.1"
        (record.context.foodDatabase, record.context.foodListVersion) = (try old.encoded(), old.foodListVersion)
        let bundle = try bundle(record)
        let given = GivenModels(segmenter: TestSegmenter(identity: ModelIdentity(source: .bundled, version: "2")))
        for replay in [Replay(), Replay(models: .success(given)), Replay(foodDatabase: TestCapture.database())] {
            await #expect(throws: Refusal.self) { try await replay.run(bundle) }
        }
        #expect(try await estimate(Replay(models: .success(given), foodDatabase: TestCapture.database()).run(bundle)).foods.map(\.food) == ["white_rice"])
    }

    // MARK: files

    /// A Core ML file, compiled and run on the CPU, by the command's own path.
    @Test func aModelFileIsCompiledAndRun() async throws {
        let record = await TestCapture.record(try await TestCapture.input(), models: TestModels(segmenterModel: TestSegmenter(food: 1)))
        let file = try TestModelFile.segmenter(version: "file-1", in: folder.url)
        let given = try await GivenModels(segmenter: file, reconstruction: nil, depthCompletion: nil, compiledIn: folder.url, units: .cpuOnly)
        #expect(given.segmenter?.identity == ModelIdentity(source: .bundled, version: "file-1") && given.reconstruction == nil)
        let again = try await estimate(Replay(models: .success(given)).run(try bundle(record)))
        #expect(again.foods.map(\.food) == ["white_rice"] && again.models[0].identity.version == "file-1")
        // The photo's bright disc, as the test's segmenter has it by its place.
        let areas = [again, try estimate(record)].map { Double($0.top.indices.filter { FoodList.isFoodArea(Int($0)) }.count) }
        #expect(abs(areas[0] / areas[1] - 1) < 0.05)
    }

    @Test(arguments: ["no file", "no model", "another food list"])
    func aModelFileThatCannotBeLoadedLeavesEveryCaptureNotReplayable(_ fault: String) async throws {
        for _ in 0..<2 { try test.add(await TestCapture.record(try await TestCapture.input())) }
        var file = folder.url.appending(path: "segmenter.mlmodel")
        if fault == "no model" { try Data("no model".utf8).write(to: file) }
        if fault == "another food list" { file = try TestModelFile.segmenter(version: "1", foodList: "2020-01-01.1", in: folder.url) }
        let out = folder.url.appending(path: "report.json")
        var command = try #require(try Medata.parseAsRoot([
            "replay", "--segmenter", file.path(), "--corpus", test.corpus.folder.path(), "--out", out.path(),
        ]) as? any AsyncParsableCommand)
        try await command.run()
        let report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any])
        let captures = try #require(report["captures"] as? [[String: Any]])
        #expect(captures.count == 2)
        for capture in captures {
            #expect(capture["status"] as? String == "not replayable")
            #expect((capture["reason"] as? String)?.hasPrefix("\(file.lastPathComponent) cannot be loaded") == true)
        }
    }

    /// 8.13: a model named is used before the bundled one, and units or a wait alone replace nothing.
    @Test func theOptionsChooseTheModelsTheirUnitsAndTheWait() async throws {
        let bundled = folder.url.appending(path: "Segmenter.mlpackage")
        try Data().write(to: bundled)
        func options(_ arguments: String...) throws -> ReplayOptions { try ReplayOptions.parse(arguments) }
        #expect(try options().file(of: .segmenter, in: folder.url) == nil)
        #expect(try options("--bundled").file(of: .segmenter, in: folder.url) == bundled)
        #expect(try options("--bundled").file(of: .reconstruction, in: folder.url) == nil)
        #expect(try options("--bundled", "--segmenter", "/s").file(of: .segmenter, in: folder.url)?.path() == "/s")

        #expect(try options("--units", "cpu", "--wait", "600").isEmpty && !options("--bundled").isEmpty)
        let units = try ["app", "cpu", "neural-engine", "gpu", "all"].map { try options("--units", $0).units.coreML }
        #expect(units == [nil, .cpuOnly, .cpuAndNeuralEngine, .cpuAndGPU, .all])
        #expect(throws: (any Error).self) { try options("--units", "fast") }

        #expect(try await options().withReplay { $0.limit() } == ModelWait.standard)
        #expect(try await options("--wait", "600").withReplay { $0.limit() } == .seconds(600))
    }

    @Test func theCommandRunsAModelOnTheUnitsGiven() async throws {
        try test.add(await TestCapture.record(try await TestCapture.input(), models: TestModels(segmenterModel: TestSegmenter(food: 1))))
        let file = try TestModelFile.segmenter(version: "file-1", in: folder.url)
        let options = try ReplayOptions.parse(["--segmenter", file.path(), "--units", "cpu"])
        let report = try await options.withReplay { try await $0.report([], in: test.corpus, asRecorded: options.isEmpty) }
        #expect(try rows("captures", report).first?["status"] as? String == "replayed")
    }

    /// The options that take a file, read as the command reads them. None is a model, which would run on every unit.
    @Test func theCommandReadsTheFilesGiven() async throws {
        let record = await TestCapture.record(try await TestCapture.input())
        try test.add(record)
        let (database, order, out) = (folder.url.appending(path: "d.json"), folder.url.appending(path: "o.json"), folder.url.appending(path: "out.json"))
        try TestCapture.database(carbohydrate: 60).encoded().write(to: database)
        try JSONEncoder().encode(EstimateOrder(version: "o", paths: [.oneView: PathOrder(entries: [.method(.fused)])])).write(to: order)
        var command = try #require(try Medata.parseAsRoot([
            "replay", record.input.attempt.uuidString, "--food-database", database.path(), "--order", order.path(),
            "--corpus", test.corpus.folder.path(), "--out", out.path(),
        ]) as? any AsyncParsableCommand)
        try await command.run()
        let report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any])
        let capture = try #require((report["captures"] as? [[String: Any]])?.first)
        #expect(capture["chosen_method"] as? String == "fused" && capture["status"] as? String == "replayed")
        #expect(report["mismatches"] == nil)
    }
}
