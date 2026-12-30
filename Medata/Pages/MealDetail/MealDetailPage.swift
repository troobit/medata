import Dosing
import Estimation
import Platform
import Records
import SwiftUI
import Tokens
import UIKit

/// Meal detail (estimation section 11), pushed by a meal's row on Records and the Graph: the
/// review's elements over the recorded meal. Each correction is written as it is made (10.1).
struct MealDetailPage: View {
    /// The meal's event.
    let meal: UUID

    @Environment(MealServices.self) private var services: MealServices?
    @Environment(DeveloperMode.self) private var developerMode
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var shown: Shown?
    @State private var editing: GramEditing?
    @State private var failed: FailedCorrection?
    @State private var showsWeighedMass = false
    @State private var leaving = false

    /// What the page shows once the meal is read.
    private struct Shown {
        let editor: MealEditor
        let dose: SuggestedDoseModel
        let outlines: PhotoOutlines
        let photo: UIImage?
        let orientation: Estimation.Orientation
        let event: Event
    }

    var body: some View {
        Group {
            if let shown, let services {
                MealContent(
                    editor: shown.editor, photo: shown.photo, orientation: shown.orientation, outlines: shown.outlines, services: services,
                    dose: shown.dose, subject: { Subject(id: meal, time: LocalInstant(of: shown.event), grams: $0) },
                    editing: $editing, failed: $failed, recorded: true
                ) {} footer: {
                    Section {
                        Text(MealText.captureLine(path: shown.editor.state.estimate.path, method: shown.editor.state.estimate.chosenMethod, time: shown.event.time))
                            .font(.metadata)
                            .foregroundStyle(Color.textSecondary)
                            .accessibilityIdentifier("CaptureLine")
                    }
                }
            } else {
                // Until the meal is read.
                List {}
            }
        }
        .accessibilityIdentifier("MealDetailPage")
        .noteScreen("MealDetail", context: .init(attempt: meal, displayed: shown.map { .init($0.editor.state(with: [editing?.change].compactMap(\.self))) }))
        .toolbar {
            if let shown {
                ToolbarItem(placement: .primaryAction) { menu(shown) }
            }
        }
        .pageSheet(WeighedMassSheet.sheetName, isPresented: $showsWeighedMass) {
            if let shown, let services {
                WeighedMassSheet(
                    meal: meal, editor: shown.editor, saved: services.weighedRecord(meal), services: services, save: services.save
                )
            }
        }
        .task(id: meal) { await observe() }
        // Grams typed count as entered, whether or not the number pad was closed (10.8).
        .onDisappear { closeGrams() }
        // The system can end the app in the background with nothing more said to it (10.1).
        .onChange(of: scenePhase) { if scenePhase == .background { closeGrams() } }
    }

    private func closeGrams() {
        shown?.editor.close($editing, failed: $failed)
    }

    private func menu(_ shown: Shown) -> some View {
        Menu("More", systemImage: "ellipsis") {
            PortionPicker(editor: shown.editor, editing: $editing, failed: $failed)
            Button("Delete", role: .destructive) { delete(shown.event) }
            if developerMode.isOn {
                Button("Weighed mass") {
                    shown.editor.close($editing, failed: $failed)
                    showsWeighedMass = true
                }
            }
        }
        .accessibilityIdentifier("MealMenu")
    }

    /// Reads the meal through database observation (11.3), and leaves once it is deleted.
    private func observe() async {
        guard let services else { return }
        for await recorded in services.store.observe(meal) {
            // A meal that was shown and is no longer stored was deleted. One never stored, as a
            // seeded event with no estimate is, shows an empty page.
            guard let recorded else {
                if shown != nil { return leave() }
                continue
            }
            if let shown {
                shown.editor.take(recorded)
                continue
            }
            guard let event = await services.event(meal) else { continue }
            let photo = services.photo(meal)
            shown = Shown(
                editor: MealEditor(meal: recorded, store: services.store, database: services.foods),
                dose: services.suggestedDose(.at(LocalInstant(of: event))), outlines: PhotoOutlines(estimate: recorded.estimate),
                photo: photo.flatMap(UIImage.init(mealPhoto:)), orientation: photo.map(Estimation.Orientation.init(ofPhoto:)) ?? .up, event: event
            )
        }
    }

    /// `Delete` removes the meal, with what was being typed, and returns to the list it was opened from (11.2).
    private func delete(_ event: Event) {
        guard let services else { return }
        editing = nil
        Task {
            _ = try? await services.deletion.delete(.rows(events: [event.seq], readings: []))
        }
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        dismiss()
    }
}
