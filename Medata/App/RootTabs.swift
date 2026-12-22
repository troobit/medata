import Dosing
import Glucose
import MedataKit
import Navigation
import SwiftUI

/// The tab bar, the capture cover and the entry sheet (platform 6.1–6.6). Which tab shows and what
/// is presented is the router's state; this view reflects it and reports each close with `didDismiss`.
struct RootTabs: View {
    @Environment(AppRouter.self) private var router
    @Environment(GlucoseService.self) private var glucose
    @Environment(EntryPrefill.self) private var prefill
    /// What the entry sheet writes through.
    let entry: EntryServices
    /// What Records deletes through.
    let deletion: RecordDeletion
    /// What Settings' Export row builds.
    let export: ExportArchive
    /// The question a saved dose raised about a scheduled dose, and what `Yes` writes (dosing 11.10).
    let question: ScheduleQuestionHolder
    let confirm: (ScheduleQuestion) -> Void
    @State private var selection: Selection = .tab(.home)
    @State private var showsCapture = false
    @State private var showsEntry = false
    /// What the entry sheet took from `prefill` as it appeared.
    @State private var taken = EntryPrefill.Taken()

    /// Every `Tab` needs a selection value, so Capture has one here. It never reaches the router:
    /// `router.tab` is never Capture.
    private enum Selection: Hashable {
        case tab(AppTab)
        case capture
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Home", systemImage: "house", value: Selection.tab(.home)) { HomePage() }
            Tab("Graph", systemImage: "chart.xyaxis.line", value: Selection.tab(.graph)) {
                GraphPage(services: entry, target: glucose.settings.target.lower...glucose.settings.target.upper)
            }
            Tab("Records", systemImage: "list.bullet", value: Selection.tab(.records)) { RecordsPage(services: entry, deletion: deletion) }
            Tab("Settings", systemImage: "gearshape", value: Selection.tab(.settings)) { SettingsPage(export: export) }
            Tab("Capture", systemImage: "camera", value: Selection.capture, role: .prominent) {
                Color.clear.onAppear { router.open(.capture) }
            }
        }
        .fullScreenCover(isPresented: $showsCapture, onDismiss: { router.didDismiss(.capture) }) {
            NavigationStack {
                CapturePage()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            CloseButton()
                                .accessibilityIdentifier("CaptureClose")
                        }
                    }
            }
        }
        // `taken` is read only in the sheet's content, so it is named here: without that the
        // sheet is first made with what was taken for the open before.
        .sheet(isPresented: $showsEntry, onDismiss: entryDidDismiss) { [taken] in
            if let entryMode {
                NavigationStack {
                    EntryPage(
                        configuration: EntryConfiguration(mode: entryMode, taking: taken), services: entry,
                        setMode: router.setEntryMode, holdsWork: setEntryHoldsWork
                    )
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                CloseButton()
                                    .accessibilityIdentifier("EntryClose")
                            }
                        }
                }
            }
        }
        .onChange(of: selection) {
            if case .tab(let tab) = selection { router.select(tab) }
        }
        .onChange(of: router.tab, initial: true) { selection = .tab(router.tab) }
        .onChange(of: capturePresented, initial: true) { showsCapture = capturePresented }
        .onChange(of: entryPresented, initial: true) { showEntry() }
        .onChange(of: prefill.insulin) {
            // The insulin form is already showing, so the router opens nothing (6.12) and the
            // form takes the prefill where it is.
            if prefill.insulin != nil, showsEntry, entryMode == .insulin { taken = prefill.take() }
        }
        .scheduleQuestion(question, confirm: confirm)
        .onChange(of: showsCapture) {
            // The earlier tab is selected again as the cover starts to close, so it is already
            // showing when the tab bar is uncovered.
            if !showsCapture { selection = .tab(router.tab) }
        }
    }

    private var capturePresented: Bool {
        router.surfaces.contains(.capture) && router.dismissing != .capture
    }

    private func entryDidDismiss() {
        if let entryMode {
            router.didDismiss(.entry(entryMode))
        }
        // A destination that waited for this close can be the entry sheet in another mode. The
        // surface is then replaced in one step, `entryPresented` never reads false, and its
        // `onChange` does not run.
        showEntry()
    }

    /// Presents or closes the entry sheet as the router has it. A sheet about to appear takes
    /// the prefill in the same step, so its form is made with it.
    private func showEntry() {
        if entryPresented, !showsEntry { taken = prefill.take() }
        showsEntry = entryPresented
    }

    private func setEntryHoldsWork(_ holds: Bool) {
        if let entryMode {
            router.setHoldsWork(holds, for: .entry(entryMode))
        }
    }

    /// The mode of the entry surface, while there is one.
    private var entryMode: EntryMode? {
        for case .entry(let mode) in router.surfaces {
            return mode
        }
        return nil
    }

    private var entryPresented: Bool {
        guard let entryMode else { return false }
        return router.dismissing != .entry(entryMode)
    }
}
