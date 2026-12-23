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
    /// What the capture page estimates with.
    let capture: CaptureServices
    /// What the review and meal detail read and write through; nil where the food database failed its load checks.
    let meals: MealServices?
    @State private var selection: Selection = .tab(.home)
    /// The Settings pages open, kept here so Home can open one.
    @State private var settingsPath: [SettingsPage.Row] = []
    @State private var showsCapture = false
    @State private var showsEntry = false
    /// What the entry sheet was opened with.
    @State private var carried = EntryPrefill.Carried()
    /// Counts the prefills taken. The page starts again with each.
    @State private var prefillsTaken = 0
    /// Whether an insulin dose just saved was the scheduled one, until it is answered (dosing 11.10).
    @State private var question: ScheduleQuestion?

    /// Every `Tab` needs a selection value, so Capture has one here. It never reaches the router:
    /// `router.tab` is never Capture.
    private enum Selection: Hashable {
        case tab(AppTab)
        case capture
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Home", systemImage: "house", value: Selection.tab(.home)) {
                HomePage {
                    settingsPath = [.insulin]
                    router.select(.settings)
                }
            }
            Tab("Graph", systemImage: "chart.xyaxis.line", value: Selection.tab(.graph)) {
                GraphPage(services: entry, mealServices: meals, target: glucose.settings.target.lower...glucose.settings.target.upper)
            }
            Tab("Records", systemImage: "list.bullet", value: Selection.tab(.records)) { RecordsPage(services: entry, deletion: deletion, mealServices: meals) }
            Tab("Settings", systemImage: "gearshape", value: Selection.tab(.settings)) {
                SettingsPage(
                    path: $settingsPath, export: export, modelLicences: capture.modelLicences, foodDatabaseLicences: capture.foodDatabaseLicences,
                    estimateOrder: capture.order, remote: capture.remote
                )
            }
            Tab("Capture", systemImage: "camera", value: Selection.capture, role: .prominent) {
                Color.clear.onAppear { router.open(.capture) }
            }
        }
        .fullScreenCover(isPresented: $showsCapture, onDismiss: { router.didDismiss(.capture) }) {
            NavigationStack {
                CapturePage(services: capture, meals: meals) { [entry, router] meal in
                    // Dosing opens the insulin sheet as the cover closes, where the meal suggests a dose (dosing 8.6).
                    Task { await entry.offerBolus(for: meal, through: router) }
                }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            CloseButton()
                                .accessibilityIdentifier("CaptureClose")
                        }
                    }
            }
        }
        // Captured here, so the body reads what was carried and gives the sheet a closure that has it.
        // Read only inside the closure, it would be as it was before `showEntry` took the prefill.
        .sheet(isPresented: $showsEntry, onDismiss: entryDidDismiss) { [carried, prefillsTaken] in
            if let entryMode {
                NavigationStack {
                    EntryPage(
                        configuration: EntryConfiguration(mode: entryMode, carrying: carried), services: entryServices,
                        setMode: router.setEntryMode, setTime: setEntryTime, holdsWork: setEntryHoldsWork
                    )
                        .id(prefillsTaken)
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
        .onChange(of: prefillForShownForm) {
            // A form that holds typed input is kept, and the prefill waits for it to close (platform 6.10).
            if prefillForShownForm != nil, !router.holdsWork(.entry(.insulin)) { takePrefill() }
        }
        .onChange(of: router.pending) { dropReplacedPrefill() }
        .onChange(of: showsCapture) {
            // The earlier tab is selected again as the cover starts to close, so it is already
            // showing when the tab bar is uncovered.
            if !showsCapture { selection = .tab(router.tab) }
        }
        .scheduleQuestion($question, shows: router.surfaces.isEmpty, confirm: entry.confirm)
    }

    private var capturePresented: Bool {
        router.surfaces.contains(.capture) && router.dismissing != .capture
    }

    /// What the entry sheet does on a save, beside its write: a new intake can open the insulin mode,
    /// and an insulin dose can leave a question.
    private var entryServices: EntryServices {
        var services = entry
        services.afterCarbohydrateSave = { [entry, router] in await entry.offerBolus(for: $0.id, through: router) }
        services.ask = { question = $0 }
        return services
    }

    private func entryDidDismiss() {
        if let entryMode {
            carried = EntryPrefill.Carried()
            router.didDismiss(.entry(entryMode))
            // Set over an insulin form that held typed input. The router saw a link to the mode
            // already showing, so nothing is waiting there.
            if prefill.insulin != nil, router.surfaces.isEmpty { router.open(.entry(.insulin)) }
            // A waiting entry mode takes the closed one's place in the same step, so `entryPresented`
            // has not changed and has nothing to report (6.10).
            showEntry()
        }
    }

    private func showEntry() {
        if entryPresented { takePrefill() }
        showsEntry = entryPresented
    }

    /// Gives what an in-app open set to the page about to show, or to the insulin form already showing.
    private func takePrefill() {
        guard let taken = prefill.take() else { return }
        carried = taken
        prefillsTaken += 1
    }

    /// The insulin prefill set while the insulin form shows with nothing over it, as from its own working.
    private var prefillForShownForm: InsulinPrefill? {
        router.surfaces.last == .entry(.insulin) && entryPresented ? prefill.insulin : nil
    }

    /// A later link replaces an open that was waiting (6.10), and what that open carried goes with
    /// it. Otherwise the next insulin sheet would open at the time of a meal nobody chose.
    private func dropReplacedPrefill() {
        guard let pending = router.pending else { return }
        if pending != .entry(.insulin) { prefill.insulin = nil }
        if pending != .entry(.intake) { prefill.time = nil }
    }

    /// The amount form opens on the time the preset list showed, which the user may have changed (dosing 15.3).
    private func setEntryTime(_ time: Date?) {
        carried.time = time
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
