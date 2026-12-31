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
    /// The licence records the build's models carry, which About shows (platform 8.4).
    let modelLicences: [LicenceRecord]
    /// Read so the row follows a change made on its page.
    @AppStorage(RemoteDefaults.isOn) private var remoteIsOn = false
    @AppStorage(RemoteDefaults.model) private var remoteModel: String?

    var body: some View {
        NavigationStack(path: $path) {
            List(Row.shown(developerMode: developerMode.isOn), id: \.self, rowContent: row)
                .accessibilityIdentifier("SettingsPage")
                .noteScreen("Settings")
                .navigationTitle("Settings")
                .navigationDestination(for: Row.self) { [modelLicences] in $0.page(modelLicences: modelLicences) }
        }
    }

    @ViewBuilder
    private func row(_ row: Row) -> some View {
        if row == .export {
            ExportRow(archive: export)
        } else {
            NavigationLink(value: row) {
                if row == .remoteEstimation, remoteIsOn, let model = AppModels.remote.models.selected(remoteModel) {
                    LabeledContent(row.title, value: model.displayName)
                } else {
                    Text(row.title)
                }
            }
            .accessibilityIdentifier(row.identifier)
        }
    }

    /// The table of rows, in the order shown.
    enum Row: String, CaseIterable, Hashable {
        case glucose, capture, insulin, remoteEstimation, foodLookup, voice, export, about, developer, estimationLog, benchmark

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
            case .foodLookup: "Food lookup"
            case .voice: "Voice"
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
        func page(modelLicences: [LicenceRecord]) -> some View {
            switch self {
            case .glucose: GlucoseSettingsPage()
            case .capture: CaptureSettingsPage()
            case .insulin: InsulinSettingsPage()
            case .remoteEstimation: RemoteEstimationSettingsPage()
            case .foodLookup: FoodLookupSettingsPage()
            case .voice: VoiceSettingsPage()
            case .export: EmptyView()
            case .about:
                AboutPage(modelLicences: modelLicences, foodDatabaseLicences: AppModels.foodDatabase?.licence ?? [], remoteEstimation: AppModels.remote.status)
            case .developer: DeveloperPage()
            case .estimationLog: EstimationLogPage()
            case .benchmark: BenchmarkPage()
            }
        }
    }
}
