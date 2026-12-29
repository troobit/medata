import Estimation
import Foundation
import Platform

/// The inputs of attempts whose bundle is not written yet, in `developer/inputs/`, so that the app's
/// end does not lose them (training 11.8 to 11.12; training design, Kept input). Each is a bundle of
/// an input alone, with the name of what started last beside it. No pull lists one.
public struct KeptInputs: Sendable {
    /// The mark of an attempt that has its log row.
    static let ended = "ended"

    private let inputs: URL
    private let temporary: URL
    private let log: Log

    public init(storage: Storage, log: Log = Log(category: "training")) {
        inputs = storage.developer.appending(path: "inputs", directoryHint: .isDirectory)
        temporary = storage.developer.appending(path: "tmp", directoryHint: .isDirectory)
        self.log = log
    }

    /// Returns once the input is in `inputs/`, whole.
    public func keep(_ input: CaptureInput, context: AttemptContext) throws {
        let start = ContinuousClock.now
        try FileManager.default.createDirectory(at: inputs, withIntermediateDirectories: true)
        try place(at: file(input.attempt)) { try CaptureBundle.write(input, context: context, to: $0) }
        let bytes = try file(input.attempt).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        log.info("input.kept", .id(input.attempt), .named("bytes", .count(bytes)), .ms(since: start))
    }

    /// Notes what starts: a stage, `remote`, or `ended`. Does nothing where the attempt's input is not kept.
    public func mark(_ name: String, attempt: UUID) throws {
        guard FileManager.default.fileExists(atPath: file(attempt).path) else { return }
        try place(at: stage(attempt)) { try Data(name.utf8).write(to: $0) }
    }

    /// The last mark, where there is one.
    func mark(of attempt: UUID) -> String? {
        try? String(contentsOf: stage(attempt), encoding: .utf8)
    }

    /// A failure is logged: at the next launch the mark `ended` tells that nothing is to be made of the input.
    public func remove(_ attempt: UUID) {
        for file in [file(attempt), stage(attempt)] where FileManager.default.fileExists(atPath: file.path) {
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                log.error("input.failed", .id(attempt), .code(error))
            }
        }
    }

    /// Every attempt that has a file here.
    public func attempts() -> [UUID] {
        let files = (try? FileManager.default.contentsOfDirectory(at: inputs, includingPropertiesForKeys: nil)) ?? []
        return Array(Set(files.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }))
    }

    /// The attempt as one that was interrupted, by the stage marked last. Its input leaves `inputs/`
    /// before it is read, for `tmp/`, which each launch empties: so it is tried once, whatever comes of it.
    public func take(_ attempt: UUID) throws -> AttemptRecord {
        let mark = mark(of: attempt)
        defer { remove(attempt) }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let taken = temporary.appending(path: UUID().uuidString)
        try FileManager.default.moveItem(at: file(attempt), to: taken)
        defer { try? FileManager.default.removeItem(at: taken) }
        let bundle = try CaptureBundle(contentsOf: taken)
        return AttemptRecord(interrupted: bundle.input, stage: mark == Self.ended ? nil : mark, context: bundle.context)
    }

    /// Writes a file in `tmp/` and renames it into place, over one that is there.
    private func place(at place: URL, _ write: (URL) throws -> Void) throws {
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let partial = temporary.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: partial) }
        try write(partial)
        try FileManager.default.rename(partial, to: place)
    }

    private func file(_ attempt: UUID) -> URL {
        inputs.appending(path: "\(attempt.uuidString).medatabundle")
    }

    private func stage(_ attempt: UUID) -> URL {
        inputs.appending(path: "\(attempt.uuidString).stage")
    }
}

extension LogField {
    /// An error's domain and code.
    static func code(_ error: any Error) -> LogField {
        let error = error as NSError
        return .code("\(error.domain).\(error.code)")
    }
}
