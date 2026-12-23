import Platform
import Records
import SwiftUI
import Tokens
import Training

/// The note sheet (training 10.3, 10.8, 10.9): one text field for what is typed and dictated, the
/// carbohydrate where the note is about a meal or a capture refusal, and `Save note`.
struct NoteSheet: View {
    static let sheetName = "Note"

    @State var model: NoteModel
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Note", text: $model.text, axis: .vertical)
                        .focused($typing)
                        .accessibilityIdentifier("NoteText")
                    DictationControl(state: model.dictation.state, start: model.dictate) { Task { await model.dictation.finish() } }
                }
                if model.raised.link != nil {
                    Section {
                        NumberField("Carbohydrate", entry: $model.stated, unit: "g")
                    }
                }
            }
            .accessibilityIdentifier("NotePage")
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton()
                        .accessibilityIdentifier("NoteClose")
                }
            }
            .safeAreaInset(edge: .bottom) {
                SaveButton("Save note", write: model.save)
                    .accessibilityIdentifier("NoteSave")
                    .padding(Spacing.m)
            }
        }
        .onAppear { typing = true }
    }
}

/// `Dictate`, which becomes `Stop` while the microphone is open, or why there is no dictation (10.6).
private struct DictationControl: View {
    let state: Dictation.State
    let start: () -> Void
    let stop: () -> Void

    var body: some View {
        switch state {
        case .idle:
            Button("Dictate", systemImage: "microphone", action: start)
                .accessibilityIdentifier("NoteDictate")
        case .preparing:
            ProgressView()
        case .listening:
            Button("Stop", systemImage: "stop.fill", action: stop)
                .accessibilityIdentifier("NoteDictate")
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
