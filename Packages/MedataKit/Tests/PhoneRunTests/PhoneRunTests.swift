import CoreGraphics
import CoreML
import Foundation
import Synchronization
import Testing
@testable import Estimation
@testable import PhoneRun
@testable import Training

/// One model run on one capture (training design, Testing Strategy: `PhoneRun`), with tiny models on the CPU.
final class PhoneRunTests: Sendable {
    private let folder = URL.temporaryDirectory.appending(path: "phone-run-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let lines = Recorder<RunLine>()

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test(arguments: [ModelRole.segmenter, .reconstruction, .depthCompletion])
    func aRunRecordsEachStageInOrderAndKeepsTheOutput(role: ModelRole) async throws {
        let request = try await request(role, predictions: 2)
        let (folder, lines) = (folder, lines)
        let onDisk = Recorder<[RunLine]>()
        await PhoneRun(folder: folder).run(request) { line in
            lines.add(line)
            // Each is on disk when it is given.
            onDisk.add((try? Data(contentsOf: folder.appending(path: "\(request.run)/\(RunFile.lines)"))).map(RunLine.lines) ?? [])
        }
        #expect(lines.all.map(\.stage) == [.started, .loading, .loaded, .predicting(1), .predicted(1), .predicting(2), .predicted(2), .saving, .done])
        #expect(lines.all.map { $0.milliseconds != nil } == [false, false, true, false, true, false, true, false, false])
        #expect(lines.all.allSatisfy { ($0.peakFootprint ?? 0) > 0 && $0.thermalState != nil && $0.error == nil })
        #expect(lines.all.map { $0.runner != nil } == [true] + Array(repeating: false, count: 8))
        #expect(onDisk.all == (1...9).map { Array(lines.all.prefix($0)) })

        let output = try await RunOutput(contentsOf: folder.appending(path: "\(request.run)/\(RunFile.output)"), photo: Self.photo())
        let model = try RunModel(folder.appending(path: request.model), as: role, units: .cpu, load: BundledModels.loadFile)
        #expect(try await output == model.predict(Self.photo()))
        switch output {
        case .scores(let scores): #expect(role == .segmenter && scores.highestClass(x: 80, y: 60) == 0 && scores.highestClass(x: 0, y: 0) == FoodList.background)
        case .depth(let image): #expect(role != .segmenter && image.distances.allSatisfy { $0 > 200 && $0 < 400 })
        }
    }

    @Test func aModelThatThrowsEndsInFailedWithItsError() async throws {
        let request = try await request(.segmenter)
        await run(request, available: { 0 }) { FailingModel(model: $0) }
        #expect(lines.all.map(\.stage) == [.started, .loading, .loaded, .predicting(1), .failed])
        #expect(lines.all.last?.error == "no such layer")
        #expect(!isThere("\(request.run)/\(RunFile.output)"))
    }

    @Test func aModelThatFailsItsLoadChecksEndsInFailed() async throws {
        var request = try await request(.segmenter)
        request.role = .reconstruction
        await run(request)
        #expect(lines.all.map(\.stage) == [.started, .failed])
    }

    @Test func aRunPastItsLimitEndsInLimitAndAddsNothingAfter() async throws {
        let gate = Gate()
        let request = try await request(.segmenter, limit: 1)
        await run(request, available: { 0 }) { HeldModel(model: $0, gate: gate) }
        #expect(lines.all.map(\.stage) == [.started, .loading, .limit])
        gate.open()
        try await Task.sleep(for: .milliseconds(200))
        #expect(lines.all.count == 3)
    }

    @Test func aFallOfTheMemoryLeftGivesALineOfTheSameStage() async throws {
        let left = Mutex(1_000_000_000)
        let gate = Gate()
        let request = try await request(.segmenter, limit: 60)
        let running = Task { [self] in
            await run(request, available: { left.withLock { $0 } }) { HeldModel(model: $0, gate: gate) }
        }
        while lines.all.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        // Too small a fall, then one that is enough with it, then a rise.
        left.withLock { $0 = 960_000_000 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(lines.all.count == 2)
        left.withLock { $0 = 940_000_000 }
        while lines.all.count < 3 { try await Task.sleep(for: .milliseconds(5)) }
        left.withLock { $0 = 990_000_000 }
        try await Task.sleep(for: .milliseconds(300))
        gate.open()
        await running.value
        #expect(lines.all.map(\.stage) == [.started, .loading, .loading, .loaded, .predicting(1), .predicted(1), .saving, .done])
        #expect(lines.all.map(\.available) == [1_000_000_000, 1_000_000_000, 940_000_000] + Array(repeating: 990_000_000, count: 5))
        #expect(lines.all.map(\.leastAvailable) == [1_000_000_000, 1_000_000_000] + Array(repeating: 940_000_000, count: 6))
    }

    @Test func aRunDeletesEveryOtherAndRemoveAndClearDeleteWhatTheySay() async throws {
        let request = try await request(.segmenter)
        try place(UUID())
        try Data().write(to: folder.appending(path: "0123.ready"))
        await run(request)
        let models: Set = ["model.mlmodelc", "model.mlmodelc.loaded-cpu", "0123.ready"]
        #expect(try names() == models.union([request.run.uuidString]))

        try PhoneRun(folder: folder).remove(request.run)
        #expect(try names() == models)
        try PhoneRun(folder: folder).clear()
        #expect(try names() == [])
    }

    /// Else a model left half deleted would be taken as whole, and not sent again.
    @Test func clearDeletesTheReadyFilesFirst() throws {
        let model = folder.appending(path: "4.mlmodelc")
        try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
        try Data().write(to: model.appending(path: "weights"))
        for number in 0..<10 { try Data().write(to: folder.appending(path: "\(number).ready")) }
        // What the folder holds cannot be deleted.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: model.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: model.path) }
        #expect(throws: (any Error).self) { try PhoneRun(folder: folder).clear() }
        #expect(try names() == ["4.mlmodelc"])
    }

    @Test func aLoadIsTheFirstOnceForEachModelAndUnits() async throws {
        var request = try await request(.segmenter)
        await run(request)
        await run(request)
        request.units = .all
        await run(request)
        #expect(lines.all.compactMap(\.isFirstLoad) == [true, false, true])
    }

    @Test func theRequestIsReadFromItsFileAndALineCutShortIsLeftOut() throws {
        let request = RunRequest(run: UUID(), role: .depthCompletion, model: "a.mlmodelc", units: .neuralEngine, predictions: 3, limitSeconds: 600)
        try place(request.run)
        try JSONEncoder().encode(request).write(to: folder.appending(path: "\(request.run)/\(RunFile.request)"))
        #expect(try PhoneRun(folder: folder).request(request.run) == request)

        #expect(RunLine.lines(Data(#"{"stage":"predicted 12"}"#.utf8) + Data("\n{\"stage\":\"do".utf8)).map(\.stage) == [.predicted(12)])
    }

    // MARK: What a run is given

    /// A run with its model and its capture in the folder.
    private func request(_ role: ModelRole, predictions: Int = 1, limit: Int = 60) async throws -> RunRequest {
        let made = switch role {
        case .segmenter: try TestModelFile.segmenter(version: "seg-1", in: folder)
        case .reconstruction: try await TestModelFile.reconstruction(version: "rec-1", scale: 0.8, reliability: 0.4, in: folder)
        case .depthCompletion: try TestModelFile.depthCompletion(version: "pda-1", depth: Self.depthSize, shift: 0.01, in: folder)
        }
        try FileManager.default.moveItem(at: try await MLModel.compileModel(at: made), to: folder.appending(path: "model.mlmodelc"))
        try FileManager.default.removeItem(at: made)
        let request = RunRequest(run: UUID(), role: role, model: "model.mlmodelc", units: .cpu, predictions: predictions, limitSeconds: limit)
        try place(request.run)
        let photo = try await Self.photo()
        let input = CaptureInput(
            attempt: UUID(), path: .oneView, top: photo, oblique: nil, card: nil,
            settings: CaptureSettings(path: .oneView, hasDepthSensor: true, obliqueTiltUnlocked: false)
        )
        let context = AttemptContext(
            foodDatabase: Data("{}".utf8), foodDatabaseEdition: "1", order: .default, foodListVersion: FoodList.version, buildStamp: "abc1234"
        )
        try CaptureBundle.write(input, context: context, to: folder.appending(path: "\(request.run)/\(RunFile.capture)"))
        return request
    }

    private func place(_ run: UUID) throws {
        try FileManager.default.createDirectory(at: folder.appending(path: run.uuidString), withIntermediateDirectories: true)
    }

    private func run(
        _ request: RunRequest, available: @escaping @Sendable () -> Int = { 0 }, model: @escaping @Sendable (any CoreMLModel) -> any CoreMLModel = { $0 }
    ) async {
        await PhoneRun(folder: folder, load: { try model(BundledModels.loadFile($0, $1)) }, available: available).run(request) { [lines] in lines.add($0) }
    }

    private static let depthSize = PixelSize(width: 80, height: 60)

    /// A white disc on black, and the depth of a dome there.
    private static func photo() async throws -> CapturedFrame {
        let size = TestModelFile.size
        let context = try #require(CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fillEllipse(in: CGRect(x: 48, y: 28, width: 64, height: 64))
        let photo = try PhotoEncoder.heic(#require(context.makeImage()))
        let lens = LensParameters(fx: 116, fy: 116, cx: 80, cy: 60, size: size)
        let dome = try await StubReconstruction().reconstruct(photo: photo, lens: lens.scaled(to: depthSize)).depth
        return CapturedFrame(
            role: .topDown, takenAt: Date(timeIntervalSince1970: 1_800_000_000), photo: photo, size: size, lens: lens,
            pose: CameraPose(worldFromCamera: .rotation(about: Vector3(1, 0, 0), degrees: 90, translation: Vector3(0, 350, 0))),
            depth: DepthMap(
                size: depthSize, lens: dome.lens, millimetres: dome.distances,
                confidence: [UInt8](repeating: DepthMap.highestConfidence, count: depthSize.count)
            ),
            sessionGeneration: 1, displayOrientation: .right
        )
    }

    private func isThere(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: name).path(percentEncoded: false))
    }

    private func names() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))
    }
}

/// A loaded model whose prediction throws.
private struct FailingModel: CoreMLModel {
    struct Failure: Error, CustomStringConvertible {
        let description = "no such layer"
    }

    let model: any CoreMLModel
    var declared: DeclaredModel { model.declared }

    func prediction(from input: any MLFeatureProvider) async throws -> any MLFeatureProvider { throw Failure() }
}

/// A model whose load waits at a gate.
private struct HeldModel: CoreMLModel {
    let model: any CoreMLModel
    let gate: Gate
    var declared: DeclaredModel { model.declared }

    func load() async throws { await gate.pass() }
    func prediction(from input: any MLFeatureProvider) async throws -> any MLFeatureProvider { try await model.prediction(from: input) }
}
