import Foundation
import Platform
import Testing
@testable import Estimation
@testable import Training

/// `KeptInputs`: an attempt's input on disk, whole or not at all, and taken once (training 11.8 to 11.12).
struct KeptInputsTests {
    private let database: TrainingDatabase
    private let inputs: KeptInputs
    private let record = TestAttempt.record()

    init() throws {
        database = try TrainingDatabase()
        inputs = KeptInputs(storage: database.storage, log: database.training)
    }

    private var id: UUID { record.input.attempt }

    private func files(_ name: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: database.directory.appending(path: "developer/\(name)").path)) ?? []).sorted()
    }

    private var file: URL { database.directory.appending(path: "developer/inputs/\(id.uuidString).medatabundle") }

    @Test func aKeptInputIsReadBackAsItWasGivenWithItsContextAndItsLastStage() throws {
        #expect(inputs.attempts() == [])
        try inputs.keep(record.input, context: record.context)
        #expect(inputs.attempts() == [id] && files("inputs") == ["\(id.uuidString).medatabundle"] && files("tmp") == [])
        let bytes = try Data(contentsOf: file).count
        #expect(database.lines.all.count == 1 && database.lines.all[0].hasPrefix("event=input.kept id=\(id.uuidString) bytes=\(bytes) ms="))

        try inputs.mark("segment.top", attempt: id)
        try inputs.mark("volume.prepare", attempt: id)
        #expect(files("inputs") == ["\(id.uuidString).medatabundle", "\(id.uuidString).stage"] && files("tmp") == [])

        let taken = try inputs.take(id)
        #expect(taken.input == record.input && taken.context == record.context && taken.modelOutputs == nil)
        #expect(taken.outcome == .failed(kind: "interrupted.volume.prepare", partial: nil))
        #expect(inputs.attempts() == [] && files("inputs") == [] && files("tmp") == [])
    }

    @Test(arguments: [nil, "ended"])
    func withNoStageTheErrorIsInterruptedAlone(mark: String?) throws {
        try inputs.keep(record.input, context: record.context)
        if let mark { try inputs.mark(mark, attempt: id) }
        #expect(try inputs.take(id).outcome == .failed(kind: "interrupted", partial: nil))
    }

    @Test func aStageOfAnAttemptWhoseInputIsNotKeptLeavesNothing() throws {
        try inputs.mark("foods", attempt: id)
        #expect(files("inputs") == [] && files("tmp") == [])
        inputs.remove(id)
        #expect(database.lines.all == [])
    }

    @Test func oneRemovedIsGoneWithItsMarkAndTheOthersStay() throws {
        let other = TestAttempt.record()
        for record in [record, other] {
            try inputs.keep(record.input, context: record.context)
            try inputs.mark("foods", attempt: record.input.attempt)
        }
        inputs.remove(id)
        #expect(inputs.attempts() == [other.input.attempt] && files("inputs").count == 2)
    }

    /// 11.11: it is refused, and not tried again.
    @Test func oneThatIsCutShortIsRefusedAndRemoved() throws {
        try inputs.keep(record.input, context: record.context)
        let whole = try Data(contentsOf: file)
        try whole.prefix(whole.count / 2).write(to: file)
        #expect(throws: (any Error).self) { try inputs.take(id) }
        #expect(files("inputs") == [] && files("tmp") == [])
    }

    /// A write that ends early, here for a cancelled task, never shows in `inputs/`.
    @Test func aWriteCutShortLeavesNothing() async throws {
        let (inputs, record) = (inputs, record)
        let keeping = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try inputs.keep(record.input, context: record.context)
        }
        await #expect(throws: CancellationError.self) { try await keeping.value }
        #expect(files("inputs") == [] && files("tmp") == [])
    }
}
