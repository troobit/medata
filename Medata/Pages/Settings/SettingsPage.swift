import Platform
import SwiftUI

/// The Settings tab: a short list of rows that each open a page or perform one action (platform 8.1).
struct SettingsPage: View {
    /// The one table of rows, in the order they show.
    private enum Row: String, CaseIterable, Identifiable {
        case glucose, capture, insulin, remoteEstimation, export, about, developer
        case estimationLog, benchmark

        var id: Self { self }

        var title: String {
            switch self {
            case .glucose: "Glucose"
            case .capture: "Capture"
            case .insulin: "Insulin"
            case .remoteEstimation: "Remote estimation"
            case .export: "Export"
            case .about: "About"
            case .developer: "Developer"
            case .estimationLog: "Estimation log"
            case .benchmark: "Benchmark"
            }
        }

        /// Shown only while developer mode is on (platform 4.5, 4.6).
        var needsDeveloperMode: Bool { self == .estimationLog || self == .benchmark }
    }

    @Environment(DeveloperMode.self) private var developerMode

    var body: some View {
        NavigationStack {
            List(Row.allCases.filter { !$0.needsDeveloperMode || developerMode.isOn }) { row in
                Group {
                    if row == .export {
                        // An action, not a page. Records supplies it; until then the row is disabled.
                        Button(row.title) {}
                            .disabled(true)
                    } else {
                        NavigationLink(row.title, value: row)
                    }
                }
                .accessibilityIdentifier("settings.\(row.rawValue)")
            }
            .accessibilityIdentifier("page.settings")
            .navigationTitle("Settings")
            .navigationDestination(for: Row.self) { page(for: $0) }
        }
    }

    @ViewBuilder
    private func page(for row: Row) -> some View {
        switch row {
        case .glucose: GlucoseSettingsPage()
        case .capture: CaptureSettingsPage()
        case .insulin: InsulinSettingsPage()
        case .remoteEstimation: RemoteEstimationSettingsPage()
        case .export: EmptyView()
        // Training and estimation supply the records and the status; until then there are none and it is off.
        case .about: AboutPage(records: [], status: .off)
        case .developer: DeveloperPage()
        case .estimationLog: EstimationLogPage()
        case .benchmark: BenchmarkPage()
        }
    }
}
