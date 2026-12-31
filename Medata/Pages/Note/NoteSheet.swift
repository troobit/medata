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
