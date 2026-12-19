import Foundation
import MedataKit
import Observation
import SwiftUI
import UIKit

/// Settings' Export row (records 12.1, 12.6–12.8): builds the archive, showing the progress
/// indicator meanwhile, and hands it to the share sheet, which removes it when the share completes
/// or is cancelled. A build that throws shows `Export failed` beneath the row.
struct ExportRow: View {
    static let failureLine = "Export failed"

    let archive: ExportArchive
    /// The row's accessibility identifier, from the Settings rows.
    let identifier: String
    @State private var action = ExportAction()

    var body: some View {
        VStack(alignment: .leading) {
            Button {
                Task { await action.run(archive.build, share: share) }
            } label: {
                HStack {
                    Text("Export")
                    Spacer()
                    if action.isBuilding {
                        ProgressView()
                    }
                }
            }
            .disabled(action.isBuilding)
            .accessibilityIdentifier(identifier)

            if action.failed {
                Text(Self.failureLine)
                    .accessibilityIdentifier("ExportFailed")
            }
        }
    }

    /// The system share sheet, presented over whatever shows. Its completion handler runs when the
    /// share completes and when it is cancelled (12.7).
    private func share(_ url: URL) {
        let archive = archive
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in archive.remove(url) }
        guard let presenter = Self.topViewController() else {
            archive.remove(url)
            return
        }
        presenter.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var top = windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

/// What a press of the Export row does, apart from the view so the app tests can drive it.
@Observable
final class ExportAction {
    /// True while the archive is built; the row is disabled and shows the progress indicator (12.6).
    private(set) var isBuilding = false
    /// True after a build threw, until the next press (12.8).
    private(set) var failed = false

    /// Builds the archive unless a build is already running, and shares what it gives.
    func run(_ build: () async throws -> URL, share: (URL) -> Void) async {
        guard !isBuilding else { return }
        isBuilding = true
        failed = false
        defer { isBuilding = false }
        do {
            share(try await build())
        } catch {
            failed = true
        }
    }
}
