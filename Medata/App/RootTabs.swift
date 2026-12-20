import Glucose
import MedataKit
import Navigation
import SwiftUI

/// The tab bar, the capture cover and the entry sheet (platform 6.1–6.6). Which tab shows and what
/// is presented is the router's state; this view reflects it and reports each close with `didDismiss`.
struct RootTabs: View {
    @Environment(AppRouter.self) private var router
    /// What the entry sheet writes through.
    let entry: EntryServices
    /// What Records deletes through.
    let deletion: RecordDeletion
    /// What Settings' Export row builds.
    let export: ExportArchive
    /// Current glucose and the glucose settings: Home, the Graph's band and Records' status colours.
    let glucose: GlucoseService
    /// The glucose sources, for Glucose settings.
    let glucoseSources: GlucoseSources
    @State private var selection: Selection = .tab(.home)
    @State private var showsCapture = false
    @State private var showsEntry = false

    /// Every `Tab` needs a selection value, so Capture has one here. It never reaches the router:
    /// `router.tab` is never Capture.
    private enum Selection: Hashable {
        case tab(AppTab)
        case capture
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Home", systemImage: "house", value: Selection.tab(.home)) { HomePage(glucose: glucose) }
            Tab("Graph", systemImage: "chart.xyaxis.line", value: Selection.tab(.graph)) {
                GraphPage(services: entry, target: glucose.settings.target.lower...glucose.settings.target.upper)
            }
            Tab("Records", systemImage: "list.bullet", value: Selection.tab(.records)) {
                RecordsPage(services: entry, deletion: deletion, glucose: glucose)
            }
            Tab("Settings", systemImage: "gearshape", value: Selection.tab(.settings)) { SettingsPage(export: export, glucose: glucose, glucoseSources: glucoseSources) }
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
        .sheet(isPresented: $showsEntry, onDismiss: entryDidDismiss) {
            if let entryMode {
                NavigationStack {
                    // Dosing's `EntryPrefill` joins the configuration here once it exists.
                    EntryPage(
                        configuration: EntryConfiguration(mode: entryMode), services: entry,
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
        .onChange(of: entryPresented, initial: true) { showsEntry = entryPresented }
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
