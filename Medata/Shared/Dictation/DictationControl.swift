import Platform
import SwiftUI

/// `Dictate`, which becomes `Stop` while the microphone is open, or why there is no dictation (training 10.6).
/// The note sheet and the entry sheet both show it (voice 6.1).
struct DictationControl: View {
    /// The button's identifier, for the page it is on.
    var identifier = "NoteDictate"
    let state: Dictation.State
    let start: () -> Void
    let stop: () -> Void

    var body: some View {
        switch state {
        case .idle:
            Button("Dictate", systemImage: "microphone", action: start)
                .accessibilityIdentifier(identifier)
        case .preparing:
            ProgressView()
        case .listening:
            Button("Stop", systemImage: "stop.fill", action: stop)
                .accessibilityIdentifier(identifier)
        case .unavailable(let obstacle):
            PermissionNotice(obstacle.access, receivedData: false, deniedLine: obstacle.line, noDataLine: obstacle.line)
        }
    }
}

extension DictationObstacle {
    /// `Open Settings` helps where access was denied, and nowhere else.
    var access: PermissionState {
        switch self {
        case .microphoneDenied, .speechDenied: .denied
        case .languageMissing, .noLanguage: .undetermined
        }
    }

    var line: String {
        switch self {
        case .microphoneDenied: "Microphone access denied"
        case .speechDenied: "Speech access denied"
        case .languageMissing: "Speech language not downloaded"
        case .noLanguage: "No supported speech language"
        }
    }
}
