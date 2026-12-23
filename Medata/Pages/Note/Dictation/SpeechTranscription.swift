import AVFAudio
import Foundation
import Platform
import Speech

/// The system's transcription, on the phone only (training 10.4). The microphone's buffers go
/// straight to it, and none is written to a file.
actor SpeechTranscription: Transcriber {
    private static let locale = Locale(identifier: "en_IE")
    /// A fifth of a second at 48 kHz.
    private static let bufferSize: AVAudioFrameCount = 9600

    private let log = Log(category: "training")
    private var microphone: AsyncStream<AVReadOnlyAudioPCMBuffer>.Continuation?

    nonisolated var denied: DictationObstacle? {
        if AVAudioApplication.shared.recordPermission == .denied { return .microphoneDenied }
        return switch SFSpeechRecognizer.authorizationStatus() {
        case .denied, .restricted: .speechDenied
        case .notDetermined, .authorized: nil
        @unknown default: nil
        }
    }

    func transcribe(listening: @MainActor @Sendable () -> Void, heard: @MainActor @Sendable (String) -> Void) async throws {
        try await askForAccess()
        let locale = try await language()
        log.info("note.dictation_locale", .code(locale.identifier))
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        try await install(transcriber)
        let converter = try await AnalyzerInputConverter.converter(compatibleWith: [transcriber])
        try Task.checkCancellation()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record)
        try session.setActive(true)
        defer { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        let engine = AVAudioEngine()
        let (audio, microphone) = AsyncStream.makeStream(of: AVReadOnlyAudioPCMBuffer.self)
        try engine.inputNode.installAudioTap(onBus: 0, bufferSize: Self.bufferSize, format: nil) { buffer, _ in microphone.yield(buffer) }
        try engine.start()
        self.microphone = microphone
        defer {
            microphone.finish()
            engine.stop()
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (inputs, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: inputs)
        await listening()
        let feeding = Task {
            do {
                for await buffer in audio {
                    try converter.convert(AVAudioPCMBuffer(copying: buffer), at: nil).forEach { input.yield($0) }
                }
                engine.stop()
                try converter.flush().forEach { input.yield($0) }
                input.finish()
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                // The results end too, which they would otherwise never do.
                await analyzer.cancelAndFinishNow()
                throw error
            }
        }
        for try await result in transcriber.results {
            await heard(String(result.text.characters))
        }
        try Task.checkCancellation()
        try await feeding.value
    }

    func stop() {
        microphone?.finish()
    }

    /// The system asks once for each; after that these answer at once (10.5, platform 3.4).
    private func askForAccess() async throws {
        let microphone = await AVAudioApplication.requestRecordPermission()
        log.info("note.dictation_access", .named("microphone", .flag(microphone)))
        guard microphone else { throw DictationObstacle.microphoneDenied }
        let speech = await withCheckedContinuation { answered in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in answered.resume(returning: status) }
        }
        log.info("note.dictation_access", .named("speech", .flag(speech == .authorized)))
        guard speech == .authorized else { throw DictationObstacle.speechDenied }
    }

    /// Irish English, or the first English the phone transcribes.
    private func language() async throws -> Locale {
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Self.locale) { return locale }
        guard let english = await SpeechTranscriber.supportedLocales.first(where: { $0.language.languageCode == .english }) else {
            throw DictationObstacle.noLanguage
        }
        return english
    }

    /// Downloads the language where the phone lacks it.
    private func install(_ transcriber: SpeechTranscriber) async throws {
        await logAsset(of: transcriber)
        do {
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
            try await request.downloadAndInstall()
        } catch {
            throw DictationObstacle.languageMissing
        }
        await logAsset(of: transcriber)
    }

    private func logAsset(of transcriber: SpeechTranscriber) async {
        log.info("note.dictation_asset", .code("\(await AssetInventory.status(forModules: [transcriber]))"))
    }
}
