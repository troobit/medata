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
    /// The bundled models' licence records, for About.
    let modelLicences: [LicenceRecord]
    /// The bundled food database's licence records, for About.
    let foodDatabaseLicences: [LicenceRecord]
    /// The build's estimate order, which Settings › Capture lists.
    let estimateOrder: EstimateOrder
    /// The bundled model list and the keys, for Remote estimation and About.
    let remote: RemoteServices?

    @AppStorage(RemoteServices.onKey) private var remoteOn = false
    @AppStorage(RemoteServices.modelKey) private var remoteModelID: String?

    var body: some View {
        NavigationStack(path: $path) {
            List(Row.shown(developerMode: developerMode.isOn), id: \.self, rowContent: row)
                .accessibilityIdentifier("SettingsPage")
                .navigationTitle("Settings")
                .navigationDestination(for: Row.self) { row in
                    row.page(
                        modelLicences: modelLicences, foodDatabaseLicences: foodDatabaseLicences, estimateOrder: estimateOrder, remote: remote,
                        remoteStatus: remoteStatus
                    )
                }
        }
    }

    @ViewBuilder
    private func row(_ row: Row) -> some View {
        switch row {
        case .export:
            ExportRow(archive: export)
        case .remoteEstimation:
            NavigationLink(value: row) { RemoteEstimationRow(title: row.title, remote: remote) }
                .accessibilityIdentifier(row.identifier)
        default:
            NavigationLink(row.title, value: row)
                .accessibilityIdentifier(row.identifier)
        }
    }

    /// The selected entry's provider and model while the switch is on (estimation 13.8).
    private var remoteStatus: RemoteEstimationStatus {
        remote?.status(on: remoteOn, modelID: remoteModelID) ?? .off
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
        func page(
            modelLicences: [LicenceRecord], foodDatabaseLicences: [LicenceRecord], estimateOrder: EstimateOrder, remote: RemoteServices?,
            remoteStatus: RemoteEstimationStatus
        ) -> some View {
            switch self {
            case .glucose: GlucoseSettingsPage()
            case .capture: CaptureSettingsPage(order: estimateOrder)
            case .insulin: InsulinSettingsPage()
            case .remoteEstimation: RemoteEstimationSettingsPage(remote: remote)
            case .export: EmptyView()
            case .about: AboutPage(modelLicences: modelLicences, foodDatabaseLicences: foodDatabaseLicences, remoteEstimation: remoteStatus)
            case .developer: DeveloperPage()
            case .estimationLog: EstimationLogPage()
            case .benchmark: BenchmarkPage()
            }
        }
    }
}
