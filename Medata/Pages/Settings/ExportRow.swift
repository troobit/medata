import MedataKit
import Platform
import SwiftUI
import Tokens
import UIKit

/// Settings' Export row (records 12.6–12.8): builds the archive and hands it to the system share
/// sheet. While the archive is built the row shows the progress indicator and is disabled; a
/// build that throws shows `Export failed` beneath it.
struct ExportRow: View {
    static let failureLine = "Export failed"

    let archive: ExportArchive
    @State private var action = ExportAction()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button {
                Task { await action.run(archive.build) }
            } label: {
                HStack {
                    Text(SettingsPage.Row.export.title)
                    Spacer()
                    if action.isBuilding {
                        ProgressView()
                            .accessibilityIdentifier("ExportBuilding")
                    }
                }
            }
            .disabled(action.isBuilding)
            .accessibilityIdentifier(SettingsPage.Row.export.identifier)

            if action.failed {
                Text(Self.failureLine)
            }
        }
        .sheet(isPresented: Binding(get: { action.archive != nil }, set: { if !$0 { shareEnded() } })) {
            if let url = action.archive {
                ShareSheet(url: url, ended: shareEnded)
            }
        }
    }

    private func shareEnded() {
        action.shareEnded(archive.remove)
    }
}

/// What a press of the Export row does, apart from the view so the app tests can drive it.
@MainActor
@Observable
final class ExportAction {
    /// True while the archive is being built (12.6).
    private(set) var isBuilding = false
    /// True after a build threw, until the next press (12.8).
    private(set) var failed = false
    /// The archive being shared.
    private(set) var archive: URL?

    private let log = Log(category: "export")

    /// Builds the archive unless one is already being built.
    func run(_ build: () async throws -> URL) async {
        guard !isBuilding else { return }
        isBuilding = true
        failed = false
        defer { isBuilding = false }
        do {
            let start = ContinuousClock.now
            archive = try await build()
            log.info("export_built", .ms(since: start))
        } catch {
            let error = error as NSError
            log.error("export_failed", .code("\(error.domain).\(error.code)"))
            failed = true
        }
    }

    /// The share has completed or been cancelled: the app's copy of the archive is removed (12.7).
    func shareEnded(_ remove: (URL) -> Void) {
        guard let archive else { return }
        self.archive = nil
        remove(archive)
    }
}

/// The system share sheet for one file.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    /// Called when the share has completed and when it was cancelled.
    let ended: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in ended() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
