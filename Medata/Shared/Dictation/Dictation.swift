import Observation
import Platform

/// Why there is no dictation (training 10.6).
nonisolated enum DictationObstacle: Error {
    case microphoneDenied, speechDenied
    /// The phone lacks the speech language and it could not be downloaded.
    case languageMissing
    /// The phone transcribes no English.
    case noLanguage
}

/// Turns speech into text. The app's is `SpeechTranscription`.
nonisolated protocol Transcriber: Sendable {
    /// Access refused earlier. Asks for nothing.
    var denied: DictationObstacle? { get }
    /// Asks for access and gets the language where either is wanting, then listens until `stop` or
    /// until its task is cancelled. Calls `listening` as the microphone opens, and `heard` with each
    /// piece of text once it is settled. Throws a `DictationObstacle` where there can be no dictation.
    func transcribe(listening: @MainActor @Sendable () -> Void, heard: @MainActor @Sendable (String) -> Void) async throws
    /// Closes the microphone. `transcribe` returns once the last words have been heard.
    func stop() async
}

/// A sheet's dictation: what its control shows, and the one transcription it runs at a time.
@Observable final class Dictation {
    enum State: Equatable {
        case idle
        /// Access or the language is awaited.
        case preparing
        case listening
        case unavailable(DictationObstacle)
    }

    private(set) var state: State
    @ObservationIgnored private let transcriber: any Transcriber
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var transcribing: Task<Void, Never>?
    /// Waits out the pause after the last piece heard.
    @ObservationIgnored private var pausing: Task<Void, Never>?

    init(transcriber: any Transcriber, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.transcriber = transcriber
        self.sleep = sleep
        state = transcriber.denied.map(State.unavailable) ?? .idle
    }

    /// The first use is what asks for access (10.5). With a `pause`, listening ends that long after the
    /// last piece heard, and not before there is one; without, it ends at `finish`.
    func start(pause: Duration? = nil, heard: @escaping @MainActor @Sendable (String) -> Void) {
        guard state == .idle else { return }
        state = .preparing
        transcribing = Task { [transcriber] in
            do {
                try await transcriber.transcribe(listening: { [weak self] in self?.state = .listening }) { [weak self] piece in
                    heard(piece)
                    if let pause { self?.finish(after: pause) }
                }
                state = .idle
            } catch let obstacle as DictationObstacle where !Task.isCancelled {
                state = .unavailable(obstacle)
            } catch {
                if !Task.isCancelled { Log(category: "training").error("note.dictation_failed") }
                state = .idle
            }
            pausing?.cancel()
        }
    }

    private func finish(after pause: Duration) {
        pausing?.cancel()
        pausing = Task { [sleep] in
            try? await sleep(pause)
            if !Task.isCancelled { await finish() }
        }
    }

    /// Returns once listening has ended, however it ends.
    func ended() async {
        await transcribing?.value
    }

    /// Closes the microphone, and returns once the last words have been heard. Dictation that has not
    /// begun to listen is given up.
    func finish() async {
        guard let transcribing else { return }
        if state == .listening {
            await transcriber.stop()
            await transcribing.value
        } else {
            cancel()
        }
    }

    /// Drops what has not been heard yet, as the sheet closes.
    func cancel() {
        pausing?.cancel()
        transcribing?.cancel()
        transcribing = nil
    }
}

extension String {
    /// Joins a piece of dictated text to what is already there.
    mutating func append(heard: String) {
        let joins = isEmpty || last?.isWhitespace == true || heard.first?.isWhitespace == true
        self += joins ? heard : " \(heard)"
    }
}
