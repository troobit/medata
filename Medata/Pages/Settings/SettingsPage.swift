import Estimation
import MedataKit
import Platform
import SwiftUI

/// Settings' top level (platform 8.1): rows that open a page, and Export, which performs one action.
struct SettingsPage: View {
    @Environment(DeveloperMode.self) private var developerMode
    /// The pages open above the top level.
    @Binding var path: [Row]
    /// What the Export row builds.
    let export: ExportArchive
    /// The bundled food database's licence records, for About.
    let foodDatabaseLicences: [LicenceRecord]
    /// The build's estimate order, which Settings › Capture lists.
    let estimateOrder: EstimateOrder

    var body: some View {
        NavigationStack(path: $path) {
            List(Row.shown(developerMode: developerMode.isOn), id: \.self, rowContent: row)
                .accessibilityIdentifier("SettingsPage")
                .navigationTitle("Settings")
                .navigationDestination(for: Row.self) { $0.page(foodDatabaseLicences: foodDatabaseLicences, estimateOrder: estimateOrder) }
        }
    }

    @ViewBuilder
    private func row(_ row: Row) -> some View {
        if row == .export {
            ExportRow(archive: export)
        } else {
            NavigationLink(row.title, value: row)
                .accessibilityIdentifier(row.identifier)
        }
    }

    /// The table of rows, in the order shown.
    enum Row: String, CaseIterable, Hashable {
        case glucose, capture, insulin, remoteEstimation, export, about, developer, estimationLog, benchmark

        /// The row's accessibility identifier, `SettingsRow.<case>`, which the UI tests find it by.
        var identifier: String {
            "SettingsRow.\(rawValue)"
        }

        /// The rows shown; Estimation log and Benchmark only while developer mode is on (4.5, 4.6).
        static func shown(developerMode: Bool) -> [Row] {
            allCases.filter { developerMode || !$0.isDeveloperTool }
        }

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

        private var isDeveloperTool: Bool {
            self == .estimationLog || self == .benchmark
        }

        @ViewBuilder
        func page(foodDatabaseLicences: [LicenceRecord], estimateOrder: EstimateOrder) -> some View {
            switch self {
            case .glucose: GlucoseSettingsPage()
            case .capture: CaptureSettingsPage(order: estimateOrder)
            case .insulin: InsulinSettingsPage()
            case .remoteEstimation: RemoteEstimationSettingsPage()
            case .export: EmptyView()
            // Training supplies the models' licence records and estimation the remote status; until
            // then there are none and remote estimation is off.
            case .about: AboutPage(modelLicences: [], foodDatabaseLicences: foodDatabaseLicences, remoteEstimation: .off)
            case .developer: DeveloperPage()
            case .estimationLog: EstimationLogPage()
            case .benchmark: BenchmarkPage()
            }
        }
    }
}
