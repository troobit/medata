import SwiftUI
import Tokens
import UIKit

/// The control that saves a record, on every surface that saves one (platform 6.14–6.16, 9.5).
/// Its label names what it writes, as `Save 62 g`. The button is disabled from the press until
/// the surface has closed, so a second press cannot write the record twice. When the write
/// returns it gives success feedback, then dismisses the surface. When the write throws, the
/// surface stays open with its values, the button is enabled again and `Couldn't save` shows
/// beneath it. The accent is used here and in the brand mark, nowhere else.
struct SaveButton: View {
    static let failureLine = "Couldn't save"

    private let label: String
    private let write: () async throws -> Void
    /// Closes the surface in place of the environment's `dismiss`, for a page whose own dismiss
    /// would mean something else: going back from the meal review is `Retake`.
    private let close: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var action = SaveAction()

    init(_ label: String, close: (() -> Void)? = nil, write: @escaping () async throws -> Void) {
        self.label = label
        self.close = close
        self.write = write
    }

    var body: some View {
        VStack(spacing: Spacing.s) {
            Button(label) {
                Task {
                    await action.run(write) {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } dismiss: {
                        if let close { close() } else { dismiss() }
                    }
                }
            }
            .buttonStyle(.wideProminent)
            .tint(Color.medataAccent)
            .disabled(action.isSaving)

            if action.failed {
                Text(Self.failureLine)
            }
        }
    }
}

/// What a press of `SaveButton` does, apart from the view so the app tests can drive it.
@Observable
final class SaveAction {
    /// True from the press until a write throws. After a write that returns it stays true while
    /// the surface closes; the button is disabled meanwhile.
    private(set) var isSaving = false
    /// True after a write threw, until the next press.
    private(set) var failed = false

    /// Runs `write` unless a press is already being handled. When it returns: `feedback`, then
    /// `dismiss`, in that order. When it throws: `failed`, and the button is enabled again.
    func run(_ write: () async throws -> Void, feedback: () -> Void, dismiss: () -> Void) async {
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
        feedback()
        dismiss()
    }
}
