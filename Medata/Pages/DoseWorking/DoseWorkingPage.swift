import Dosing
import Navigation
import SwiftUI
import Tokens

/// The working of a suggested dose (dosing section 7): the lines of `WorkingLines.make` for the
/// `DoseWorking` the pill was showing, and no other text (7.9). It reads nothing and writes nothing.
struct DoseWorkingPage: View {
    static let sheetName = "doseWorking"

    let working: DoseWorking
    /// The name of the meal's confidence tier and the meal's markers, where the presenter has them (7.7).
    var tier: String?
    var markers: [String] = []

    @Environment(AppRouter.self) private var router
    @Environment(EntryPrefill.self) private var prefill

    var body: some View {
        let lines = WorkingLines.make(working, zone: .current, tier: tier, markers: markers)
        List(Array(lines.enumerated()), id: \.offset) { _, line in
            WorkingRow(line: line) { subject, time in
                Self.openInsulin(subject: subject, time: time, prefill: prefill, router: router)
            }
        }
        .accessibilityIdentifier("DoseWorkingPage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("DoseWorkingClose")
            }
        }
    }

    /// A tap on a `no bolus recorded` line: the insulin sheet for a new bolus at that meal's or
    /// intake's time (7.12). The router opens it as its rules allow (platform 6.10, 6.11).
    static func openInsulin(subject: UUID, time: Date, prefill: EntryPrefill, router: AppRouter) {
        prefill.insulin = .unbolused(subject: subject, time: time)
        router.open(.entry(.insulin))
    }
}

/// One line of the working. A term shows its figure beside its text; a `no bolus recorded` line
/// is a button.
private struct WorkingRow: View {
    let line: WorkingLine
    let openInsulin: (UUID, Date) -> Void

    var body: some View {
        switch line.kind {
        case .unbolused(let subject, let time):
            Button(line.text) { openInsulin(subject, time) }
                .accessibilityIdentifier("DoseWorking.unbolused")
        case .item:
            text
                .font(.secondaryValue)
                .foregroundStyle(Color.textSecondary)
                .padding(.leading, Spacing.m)
        case .result:
            text.font(.row.monospacedDigit())
        default:
            if let units = line.units {
                LabeledContent {
                    Text(units.description).monospacedDigit()
                } label: {
                    text
                }
            } else {
                text
            }
        }
    }

    private var text: some View {
        Text(line.text)
            .accessibilityIdentifier("DoseWorking.\(name)")
    }

    private var name: String {
        switch line.kind {
        case .coverage: "coverage"
        case .reduction: "reduction"
        case .correction: "correction"
        case .remaining: "remaining"
        case .uncovered: "uncovered"
        case .item: "item"
        case .absent: "absent"
        case .unbolused: "unbolused"
        case .removed: "removed"
        case .result: "result"
        case .tier: "tier"
        case .marker: "marker"
        }
    }
}

extension View {
    /// Presents the working of `working`, the suggested dose a pill was showing when it was
    /// tapped (6.7), with the tier and markers its presenter has.
    func doseWorkingSheet(isPresented: Binding<Bool>, working: DoseWorking?, tier: String? = nil, markers: [String] = []) -> some View {
        pageSheet(DoseWorkingPage.sheetName, isPresented: isPresented) {
            if let working {
                NavigationStack {
                    DoseWorkingPage(working: working, tier: tier, markers: markers)
                }
            }
        }
    }
}
