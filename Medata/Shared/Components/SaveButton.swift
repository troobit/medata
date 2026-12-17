import SwiftUI
import Tokens
import UIKit

/// The one control that saves a record (platform 6.14 to 6.16), and the only control in the accent.
/// `label` names what is written, as in `Save 62 g`. Dismisses the surface it is on once `write` returns.
struct SaveButton: View {
    static let failureText = "Couldn't save"

    let label: String
    let write: () async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var save = SaveRun()

    var body: some View {
        VStack(spacing: Spacing.xSmall) {
            Button {
                Task {
                    await save.run(write) {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } dismiss: {
                        dismiss()
                    }
                }
            } label: {
                Text(label)
                    .foregroundStyle(Color.onAccent)
            }
            .buttonStyle(.largeGlassProminent)
            .tint(.medataAccent)
            .disabled(save.isRunning)
            .accessibilityIdentifier("save")

            if save.failed {
                Text(Self.failureText)
                    .font(.metadata)
                    .foregroundStyle(Color.textPrimary)
                    .accessibilityIdentifier("save.failed")
            }
        }
    }
}

/// One save button's state across its writes.
@Observable final class SaveRun {
    /// True from the tap until a write throws. It stays true after a write that returned, while the surface closes.
    private(set) var isRunning = false
    private(set) var failed = false

    /// Success feedback and dismissal come only after `write` returns, in that order.
    /// A throw leaves the surface open and sets `failed`.
    func run(_ write: () async throws -> Void, feedback: () -> Void, dismiss: () -> Void) async {
        guard !isRunning else { return }
        isRunning = true
        failed = false
        do {
            try await write()
            feedback()
            dismiss()
        } catch {
            failed = true
            isRunning = false
        }
    }
}
