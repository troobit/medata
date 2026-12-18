import SwiftUI
import Tokens

/// The control that saves a record, on every surface that saves one (platform 6.14–6.16, 9.5).
/// Its label names what it writes, as `Save 62 g`. While the write runs the button is disabled.
/// When the write returns it gives success feedback, then dismisses the surface. When the write
/// throws, the surface stays open with its values and `Couldn't save` shows beneath the button.
/// The accent is used here and in the brand mark, nowhere else.
struct SaveButton: View {
    static let failureLine = "Couldn't save"

    private let label: String
    private let write: () async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var action = SaveAction()

    init(_ label: String, write: @escaping () async throws -> Void) {
        self.label = label
        self.write = write
    }

    var body: some View {
        VStack(spacing: Spacing.s) {
            Button(label) {
                Task { await action.run(write, dismiss: { dismiss() }) }
            }
            .buttonStyle(.wideProminent)
            .tint(Color.medataAccent)
            .disabled(action.isSaving)

            if action.failed {
                Text(Self.failureLine)
            }
        }
        .sensoryFeedback(.success, trigger: action.successes)
    }
}

/// What a press of `SaveButton` does, apart from the view so the app tests can drive it.
@Observable
final class SaveAction {
    /// True while the write runs; the button is disabled meanwhile.
    private(set) var isSaving = false
    /// True after a write threw, until the next press.
    private(set) var failed = false
    /// Writes that returned; the success feedback plays each time this changes.
    private(set) var successes = 0

    /// Runs `write` unless one is already running. When it returns: success feedback, then
    /// `dismiss`. When it throws: `failed`, and nothing else changes.
    func run(_ write: () async throws -> Void, dismiss: () -> Void) async {
        guard !isSaving else { return }
        isSaving = true
        failed = false
        do {
            try await write()
        } catch {
            isSaving = false
            failed = true
            return
        }
        isSaving = false
        successes += 1
        dismiss()
    }
}
