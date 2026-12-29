import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import PhoneRun
@testable import Training

/// `medata phone-run` against a phone that stands in (training design, Testing Strategy: Phone run).
struct PhoneRunTests {
    private let folder: TemporaryFolder
    private let test: TestCorpus
    private let phone: StandInPhone

    init() throws {
        folder = try TemporaryFolder()
        test = try TestCorpus()
        phone = try StandInPhone()
    }

    // MARK: Sending and running

    @Test func aRunSendsTheModelAndTheCaptureRunsRemovesItsFilesAndTheModelIsNotSentAgain() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.make(Self.done, Self.scores())
        let outcome = try await run(model, on: attempt)
        #expect(outcome.failure == nil)

        let row = try #require(try rows(outcome.report, "run").first)
        let (run, checksum) = try (#require(row["run"] as? String), #require(row["checksum"] as? String))
        #expect(checksum == String(try SentModel.checksum(model).prefix(16)))
        #expect(try phone.calls() == [
            "info lockState", "info files", "copy to \(checksum).mlmodelc", "copy to \(checksum).ready", "info files", "copy to \(run)",
            "process launch --run \(run)", "copy from lines.jsonl", "copy from output.tensors", "process launch --remove \(run)",
        ])
        #expect(try phone.documents() == ["\(checksum).mlmodelc", "\(checksum).ready"])

        let second = try await self.run(model, on: attempt)
        let other = try #require(try rows(second.report, "run").first?["run"] as? String)
        #expect(other != run)
        #expect(try phone.calls().prefix(4) == ["info lockState", "info files", "info files", "copy to \(other)"])
    }

    @Test func aModelWhoseCopyWasCutShortIsSentAgain() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.make(Self.done, Self.scores())
        let checksum = String(try SentModel.checksum(model).prefix(16))
        try phone.fail("copy to \(checksum).ready", saying: "ERROR: the cable")
        await #expect(throws: Refusal("ERROR: the cable")) { try await run(model, on: attempt) }
        try phone.fail("copy to \(checksum).ready", saying: nil)
        _ = try phone.calls()
        #expect(try await run(model, on: attempt).failure == nil)
        #expect(try phone.calls().contains("copy to \(checksum).mlmodelc"))
    }

    @Test func aLockedPhoneOrOneWithoutTheRunnerEndsItBeforeACopy() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.fail("info files", saying: "ERROR: (ContainerLookupErrorDomain error -1.)")
        let error = await #expect(throws: Refusal.self) { try await run(model, on: attempt) }
        #expect(error?.description.contains("make phone-runner") == true)
        #expect(try phone.calls() == ["info lockState", "info files"])
        try phone.lock()
        await #expect(throws: Refusal("a phone is locked; unlock it and try again")) { try await run(model, on: attempt) }
        #expect(try phone.calls() == ["info lockState"])
    }

    @Test func whatCannotBeRunIsRefusedBeforeACopy() async throws {
        let (attempt, flat, model) = try await (capture(), capture(hasDepth: false), segmenter())
        let completion = try completion(TestCapture.depthSize)
        await #expect(throws: Refusal.self) { try await run(model, on: UUID()) }
        await #expect(throws: Refusal.self) { try await run(completion, as: .depthCompletion, on: flat) }
        await #expect(throws: Refusal.self) { try await run(model, as: .reconstruction, on: attempt) }
        await #expect(throws: Refusal.self) { try await run(folder.url.appending(path: "none.mlpackage"), on: attempt) }
        #expect(Set(try phone.calls()) == ["info lockState"])
    }

    /// A model that is one file, and a folder that is no model.
    @Test func onlyAPackageOrACompiledModelIsTaken() async throws {
        let attempt = try await capture()
        let file = try TestModelFile.segmenter(version: "seg-1", in: folder.url)
        let named = folder.url.appending(path: "seg-2.mlpackage")
        try FileManager.default.copyItem(at: file, to: named)
        let other = folder.url.appending(path: "seg-3")
        try TestModelFile.package(file, as: other)
        for model in [file, named, other] {
            await #expect(throws: Refusal("\(model.lastPathComponent) is not the folder of an .mlpackage or an .mlmodelc")) { try await run(model, on: attempt) }
        }
        #expect(Set(try phone.calls()) == ["info lockState"])
    }

    @Test func whereTheCrashLogsCannotBeListedNoCaptureIsSent() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.failCrashLogs(saying: "ERROR: the cable")
        await #expect(throws: Refusal("ERROR: the cable")) { try await run(model, on: attempt) }
        #expect(try phone.documents().count == 2)
    }

    @Test func clearRemovesEverythingAndALaunchThatFailsIsAnError() throws {
        try phone.phone.copy(folder.url, to: "Documents/a")
        for said in ["ERROR: the cable", ""] {
            try phone.fail("process launch --clear", saying: said)
            #expect(throws: (any Error).self) { try PhoneRunner.clear(phone.phone) }
            #expect(try phone.documents() == ["a"])
        }
        try phone.fail("process launch --clear", saying: nil)
        try PhoneRunner.clear(phone.phone)
        #expect(try phone.documents() == [])
    }

    @Test func theOptionsAreRead() throws {
        let command = try PhoneRunCommand.parse([
            "--model", "a.mlpackage", "--as", "depth-completion", "--capture", UUID().uuidString, "--units", "neural-engine", "--repeat", "3",
        ])
        #expect(command.role == .depthCompletion && command.units == .neuralEngine && command.predictions == 3)
        #expect(command.macUnits == .cpu && command.limit == 600)
        #expect(throws: (any Error).self) { try PhoneRunCommand.parse(["--model", "a.mlpackage"]) }
        #expect(try PhoneRunCommand.parse(["--clear"]).clear)
    }

    // MARK: The report

    @Test func theReportHasTheRunsFiguresAndIsKeptWithTheCorpusUntilItsCaptureGoes() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.make(Self.done, Self.scores())
        let outcome = try await run(model, on: attempt, predictions: 2)
        let run = try #require(try rows(outcome.report, "run").first)
        #expect(run["model"] as? String == "seg-1" && run["units"] as? String == "all" && run["mac_units"] as? String == "cpu")
        #expect(run["capture"] as? String == attempt.uuidString && run["predictions"] as? Int == 2)
        let runner = try #require(try rows(outcome.report, "runner").first)
        #expect(runner["stamp"] as? String == "abc1234" && runner["larger_memory_limit"] as? String == "no")
        #expect(runner["phone"] as? String == "iPhone17,1" && runner["ios"] as? String == "27.3.1")
        #expect(runner["thermal_state_at_start"] as? String == "nominal" && runner["thermal_state_at_end"] as? String == "fair")
        let figures = try #require(try rows(outcome.report, "figures").first)
        #expect(figures["load_ms"] as? Double == 400 && figures["first_load"] as? String == "yes" && figures["ended"] as? String == "done")
        #expect(figures["most_held_mb"] as? Double == 900 && figures["mb_left_at_start (camera off)"] as? Double == 3500)
        #expect(figures["least_mb_left (camera off)"] as? Double == 2700)
        #expect(try rows(outcome.report, "predictions").map { $0["milliseconds"] as? Int } == [90, 70])

        // A run that is not done has its row too.
        try phone.make([Self.line(.started), Self.line(.loading), Self.line(.limit)])
        let late = try await self.run(model, on: attempt)
        #expect(late.failure == "not done, at the stage `loading`: limit of 60 s")
        let kept = try rows(late.report, "runs")
        #expect(late.report.tables.last?.title == "runs")
        #expect(kept.map { $0["ended"] as? String } == ["done", "limit of 60 s"])
        #expect(kept.map { $0["last_stage"] as? String } == ["done", "loading"])
        #expect(kept.map { $0["prediction_ms"] as? Double } == [80, nil] && kept[0]["first_load"] as? String == "yes")

        let runs = test.corpus[Corpus.phoneRuns(attempt)]
        #expect(try Corpus.files(in: runs).count == 2)
        let corpus = test.corpus
        _ = try await corpus.index.write { try corpus.remove(attempt, in: $0) }
        #expect(!runs.isThere)
    }

    // MARK: A run that is not done

    @Test func aModelsErrorIsTheReasonAndItsFilesGo() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        var failed = Self.line(.failed)
        failed.error = "no such layer"
        try phone.make([Self.line(.started), Self.line(.loading), Self.line(.loaded, milliseconds: 400), Self.line(.predicting(1)), failed])
        let outcome = try await run(model, on: attempt)
        #expect(outcome.failure == "not done, at the stage `predicting 1`: failed: no such layer")
        #expect(try rows(outcome.report, "figures").first?["load_ms"] as? Double == 400)
        #expect(try phone.documents().count == 2)
        #expect(try rows(outcome.report, "difference").isEmpty)
    }

    @Test(arguments: [
        ("JetsamEvent-2.ips", jetsam(reason: "per-process-limit"), "ended by the system: per-process-limit, holding 3276 MB, 3440 MB at most"),
        ("PhoneRunner-2.ips", crash, "crashed: SIGNAL, Abort trap: 6"),
    ])
    func thePhonesNewReportGivesTheReasonAndIsKept(name: String, content: String, reason: String) async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.make([Self.line(.started), Self.line(.loading)])
        try phone.report("PhoneRunner-1.ips", Self.crash, isOld: true)
        try phone.report(name, content)
        let outcome = try await run(model, on: attempt)
        #expect(outcome.failure == "not done, at the stage `loading`: \(reason)")
        let kept = try #require(try Corpus.files(in: test.corpus[Corpus.phoneRuns(attempt)]).first)
        #expect(Set(try Corpus.files(in: kept).map(\.lastPathComponent)) == ["report.json", name])
        #expect(try phone.documents().count == 2)
    }

    @Test func anOldReportAndOneOfAnotherAppAreNotTakenAndTheReasonIsUnknown() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.make([Self.line(.started), Self.line(.loading)])
        try phone.report("PhoneRunner-1.ips", Self.crash, isOld: true)
        try phone.report("JetsamEvent-2.ips", Self.jetsam(reason: nil))
        try phone.report("Other-2.ips", Self.crash)
        try phone.kill()
        let outcome = try await run(model, on: attempt)
        #expect(outcome.failure == "not done, at the stage `loading`: ended by the system, reason unknown")
        let kept = try #require(try Corpus.files(in: test.corpus[Corpus.phoneRuns(attempt)]).first)
        #expect(try Corpus.files(in: kept).map(\.lastPathComponent) == ["report.json"])
    }

    /// The phone may still be writing its report when it is first listed.
    @Test(arguments: ["", String(jetsam(reason: "per-process-limit").prefix(150))])
    func aReportThatIsNotWholeYetIsReadAgain(unfinished: String) async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.make([Self.line(.started), Self.line(.loading)])
        try phone.report("JetsamEvent-2.ips", Self.jetsam(reason: "per-process-limit"), unfinished: unfinished)
        let outcome = try await run(model, on: attempt, reportWait: .seconds(2))
        #expect(outcome.failure?.contains("per-process-limit") == true)
    }

    /// The memory left is given as it was, and not as the cause.
    @Test func whereTheReasonIsUnknownTheMemoryLeftIsSaid() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        var lines = [Self.line(.started), Self.line(.predicting(1))]
        (lines[0].available, lines[0].leastAvailable) = (3_530_000_000, 3_530_000_000)
        (lines[1].available, lines[1].leastAvailable) = (90_000_000, 84_000_000)
        try phone.make(lines)
        let outcome = try await run(model, on: attempt)
        let reason = "ended by the system, reason unknown, 84 MB of 3,530 MB left at the last reading"
        #expect(outcome.failure == "not done, at the stage `predicting 1`: \(reason)")
        let row = try #require(try rows(outcome.report, "runs").first)
        #expect(row["ended"] as? String == reason && row["last_stage"] as? String == "predicting 1")
    }

    @Test func aLaunchThatFailsAndAPhoneOutOfReachAfterwardsAreReported() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.fail("process launch", saying: "ERROR: the device was locked")
        try phone.fail("copy from", saying: "ERROR: not there")
        let outcome = try await run(model, on: attempt)
        #expect(outcome.failure == "not done, at the stage `launch`: ERROR: the device was locked")
        #expect(try rows(outcome.report, "runs").count == 1)
    }

    // MARK: Beside the Mac

    @Test func theDifferenceIsThatOfThePhonesOutputFromTheMacs() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        let mac = try await scores(of: model)
        try phone.make(Self.done, .scores(mac))
        let same = try #require(try rows(try await run(model, on: attempt).report, "difference").first)
        #expect(same["largest_difference"] as? Double == 0 && same["mean_difference"] as? Double == 0 && same["same_class"] as? Double == 1)
        #expect(same["phone_units"] as? String == "all" && same["mac_units"] as? String == "cpu")

        // The first pixel, which is background, becomes white rice.
        var changed = mac.scores
        changed[0] = 5
        try phone.make(Self.done, .scores(ClassScores(classes: mac.classes, size: mac.size, photo: mac.photo, scores: changed)))
        let outcome = try await run(model, on: attempt, macUnits: .all)
        let other = try #require(try rows(outcome.report, "difference").first)
        let change = Double(abs(5 - mac.scores[0]))
        #expect(abs((other["largest_difference"] as? Double ?? 0) - change) < 0.01 && other["mac_units"] as? String == "all")
        #expect(other["same_class"] as? Double == 1 - 1 / Double(mac.size.count))
        let means = try rows(outcome.report, "runs").map { $0["mean_difference"] as? Double }
        #expect(means.count == 2 && means.first == 0)
        #expect(try #require(means.last ?? nil) > 0)
    }

    @Test func aComparisonThatThrowsLeavesThePhonesFiguresKeptAndSaysSo() async throws {
        let (attempt, model) = try await (capture(), segmenter())
        try phone.make(Self.done, encoded: Data("no tensors".utf8))
        let runs = test.corpus[Corpus.phoneRuns(attempt)]
        var keptBefore: Bool?
        let outcome = try await run(model, on: attempt) { line in
            guard line.contains("not compared with the Mac") else { return }
            keptBefore = (try? Corpus.files(in: runs).first?.appending(path: "report.json").isThere) == true
        }
        #expect(keptBefore == true && outcome.failure == nil)
        #expect(try rows(outcome.report, "figures").first?["load_ms"] as? Double == 400 && rows(outcome.report, "runs").count == 1)
        #expect(try rows(outcome.report, "difference").isEmpty)
    }

    @Test func aModelThatFailsOnTheMacLeavesThePhonesFigures() async throws {
        let attempt = try await capture()
        // It takes depth of another size than the capture has, which Core ML finds at the prediction.
        let model = try completion(PixelSize(width: 40, height: 30))
        try phone.make(Self.done, .depth(await dome()))
        let outcome = try await run(model, as: .depthCompletion, on: attempt)
        #expect(outcome.failure == nil)
        #expect(try rows(outcome.report, "difference").isEmpty && rows(outcome.report, "figures").first?["load_ms"] as? Double == 400)
        let volume = try #require(try rows(outcome.report, "volumes").first)
        #expect(volume["phone_cm3"] is Double && volume["mac_cm3"] is NSNull)
    }

    @Test func aShapeModelsVolumesAreThoseOfEachOutput() async throws {
        let attempt = try await capture()
        let model = try completion(TestCapture.depthSize)
        try phone.make(Self.done, .depth(await dome(scale: 1.1)))
        let volume = try #require(try rows(try await run(model, as: .depthCompletion, on: attempt).report, "volumes").first)
        let (phone, mac) = try (#require(volume["phone_cm3"] as? Double), #require(volume["mac_cm3"] as? Double))
        let depth = try #require(volume["depth_cm3"] as? Double)
        #expect(volume["food"] as? String == "white_rice" && depth > 10)
        #expect(abs(mac / depth - 1) < 0.02)
        // So small an image has too few points for its volume to grow by the cube of 1.1.
        #expect(phone / depth > 1.05)
        #expect(abs(try #require(volume["phone_true_scale_cm3"] as? Double) / depth - 1) < 0.03)
    }

    @Test func aCaptureWithoutFoodsOrDepthHasNoVolumesAndSaysWhy() async throws {
        let model = try await package(TestModelFile.reconstruction(version: "rec-1", scale: 0.8, reliability: 0.4, in: folder.url))
        try phone.make(Self.done, .depth(await dome()))
        for (attempt, reason) in try await [(capture(hasDepth: false), "no usable depth"), (capture(hasFoods: false), "no recorded foods")] {
            let report = try await run(model, as: .reconstruction, on: attempt).report
            #expect(try rows(report, "volumes").isEmpty)
            #expect(report.skipped.filter { $0.count > 0 }.map(\.reason) == [reason])
        }
    }

    // MARK: What a run is given

    private func run(
        _ model: URL, as role: ModelRole = .segmenter, on attempt: UUID, macUnits: Units = .cpu, predictions: Int = 1, reportWait: Duration = .zero,
        say: @escaping (String) -> Void = { _ in }
    ) async throws -> PhoneRunner.Outcome {
        try await PhoneRunner(corpus: test.corpus, phone: phone.phone, reportWait: reportWait, say: say)
            .run(model, as: role, on: attempt, units: .app, macUnits: macUnits, predictions: predictions, limit: 60)
    }

    private func segmenter() throws -> URL {
        try package(TestModelFile.segmenter(version: "seg-1", in: folder.url))
    }

    private func completion(_ depth: PixelSize) throws -> URL {
        try package(TestModelFile.depthCompletion(version: "pda-1", depth: depth, in: folder.url))
    }

    private func package(_ model: URL) throws -> URL {
        let package = model.deletingPathExtension().appendingPathExtension("mlpackage")
        try TestModelFile.package(model, as: package)
        return package
    }

    private func capture(hasDepth: Bool = true, hasFoods: Bool = true) async throws -> UUID {
        let input = try await TestCapture.input(hasDepth: hasDepth)
        var record = await TestCapture.record(input)
        if !hasFoods { record.modelOutputs = nil }
        try test.add(record)
        return input.attempt
    }

    /// What the model gives on this Mac.
    private func scores(of model: URL) async throws -> ClassScores {
        let given = try await GivenModels(segmenter: model, reconstruction: nil, depthCompletion: nil, compiledIn: folder.url, units: .cpuOnly)
        let segmenter = try #require(given.segmenter)
        return try await segmenter.scores(for: Letterbox.make(PhotoDecoder.decode(TestCapture.photo()), side: segmenter.inputSide))
    }

    private static func scores() -> RunOutput {
        let size = TestCapture.size
        return .scores(ClassScores(classes: FoodList.classCount, size: size, photo: size, scores: Array(repeating: 0, count: FoodList.classCount * size.count)))
    }

    private func dome(scale: Float = 1) async throws -> DepthImage {
        let depth = try #require(try await TestCapture.input().top.depth)
        return DepthImage(size: depth.size, lens: depth.lens, millimetres: depth.distances.map { $0 * scale })
    }

    private static func line(_ stage: RunLine.Stage, milliseconds: Int? = nil) -> RunLine {
        var line = RunLine(stage: stage)
        line.milliseconds = milliseconds
        return line
    }

    /// Two predictions, the first with a line repeated for a fall of the memory left.
    private static var done: [RunLine] {
        var lines = [
            line(.started), line(.loading), line(.loaded, milliseconds: 400), line(.predicting(1)), line(.predicting(1)),
            line(.predicted(1), milliseconds: 90), line(.predicted(1), milliseconds: 90), line(.predicting(2)), line(.predicted(2), milliseconds: 70),
            line(.saving), line(.done),
        ]
        lines[0].runner = Runner(stamp: "abc1234", hasLargerLimit: false, system: "27.3.1", phone: "iPhone17,1")
        (lines[0].available, lines[0].thermalState) = (3_500_000_000, "nominal")
        lines[2].isFirstLoad = true
        let last = lines.count - 1
        (lines[last].leastAvailable, lines[last].peakFootprint, lines[last].thermalState) = (2_700_000_000, 900_000_000, "fair")
        return lines
    }

    /// As iOS 27.3.1 writes one, cut to what is read. 200,000 pages are 3,276.8 MB.
    private static func jetsam(reason: String?) -> String {
        """
        {"bug_type":"298","os_version":"iPhone OS 27.3.1 (24C101)"}
        {"memoryStatus": {"pageSize": 16384}, "processes": [
          {"name": "Other", "rpages": 10, "lifetimeMax": 20, "reason": "highwater"},
          {"name": "PhoneRunner", "rpages": 200000, "lifetimeMax": 210000\(reason.map { ", \"reason\": \"\($0)\"" } ?? "")}]}
        """
    }

    private static let crash = """
        {"app_name":"PhoneRunner","bug_type":"309","os_version":"iPhone OS 27.3.1 (24C101)"}
        {"procName": "PhoneRunner", "termination": {"flags": 0, "code": 6, "namespace": "SIGNAL", "indicator": "Abort trap: 6"}}
        """

    private func rows(_ report: Report, _ table: String) throws -> [[String: Any]] {
        let json = try #require(try JSONSerialization.jsonObject(with: report.json()) as? [String: Any])
        return try #require(json[table] as? [[String: Any]])
    }
}
