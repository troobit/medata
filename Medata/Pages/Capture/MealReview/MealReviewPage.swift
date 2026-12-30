import Dosing
import Estimation
import Platform
import Records
import SwiftUI
import Tokens
import Training
import UIKit

/// The meal review (estimation section 9): what was found, with every correction a touch or two
/// away, and `Record`. It holds the estimate and its corrections unsaved, and reads nothing from
/// the camera, so `Record`, `Retake` and `Discard` work whatever the camera's state (9.6, 9.9).
struct MealReviewPage: View {
    /// The capture's meal, with a remote answer applied to it once the user asks for that.
    @State private var draft: MealDraft
    let services: MealServices
    /// The attempt's estimation-log entry; nothing where it was made with developer mode off.
    let logEntry: EstimationLogEntry?
    /// `recorded`, `retake` or `discard`, to the capture flow.
    let send: (CaptureFlow.Event) -> Void
    /// Given the meal's identifier once `Record` has written it.
    let recorded: (UUID) -> Void

    @Environment(DeveloperMode.self) private var developerMode
    @State private var editor: MealEditor
    @State private var dose: SuggestedDoseModel
    @State private var outlines: PhotoOutlines
    @State private var photo: UIImage?
    @State private var editing: GramEditing?
    @State private var failed: FailedCorrection?
    /// What was weighed, which `Record` writes with the meal (training 13.4).
    @State private var weighed: WeighedRecord?
    @State private var showsWeighedMass = false
    @State private var namesQuickAdd = false
    @State private var quickAddName = ""

    init(
        draft: MealDraft, services: MealServices, logEntry: EstimationLogEntry?, send: @escaping (CaptureFlow.Event) -> Void,
        recorded: @escaping (UUID) -> Void
    ) {
        _draft = State(initialValue: draft)
        self.services = services
        self.logEntry = logEntry
        self.send = send
        self.recorded = recorded
        _editor = State(initialValue: MealEditor(estimate: draft.estimate, corrections: draft.corrections, database: services.foods))
        _dose = State(initialValue: services.suggestedDose(.present))
        _outlines = State(initialValue: PhotoOutlines(estimate: draft.estimate))
        _photo = State(initialValue: UIImage(mealPhoto: draft.input.top.photo))
    }

    /// The meal with what is being typed counted.
    private var state: MealState { editor.state(with: [editing?.change].compactMap(\.self)) }

    var body: some View {
        MealContent(
            editor: editor, photo: photo, orientation: draft.input.top.displayOrientation, outlines: outlines, services: services,
            dose: dose, subject: subject, editing: $editing, failed: $failed
        ) {
            SaveButton(MealText.record(state.totals.carbohydrate), write: record)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("MealRecord")
        } footer: {}
        .accessibilityIdentifier("MealReviewPage")
        .noteScreen("Capture/MealReview", context: .init(attempt: draft.input.attempt, displayed: .init(state)))
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .primaryAction) { menu }
        }
        .pageSheet(WeighedMassSheet.sheetName, isPresented: $showsWeighedMass) {
            WeighedMassSheet(meal: draft.input.attempt, editor: editor, saved: weighed, services: services) { weighed = $0 }
        }
        .alert("Save as quick-add", isPresented: $namesQuickAdd) {
            TextField("Name", text: $quickAddName)
            Button("Save", action: saveQuickAdd)
                .disabled(quickAdd == nil)
            Button("Cancel", role: .cancel) {}
        }
    }

    private var menu: some View {
        Menu("More", systemImage: "ellipsis") {
            PortionPicker(editor: editor, editing: $editing, failed: $failed)
            Button("Save as quick-add") {
                closeGrams()
                quickAddName = QuickAddName.make(rows: editor.state.rows)
                namesQuickAdd = true
            }
            .disabled(!QuickAddName.allows(state.totals.carbohydrate))
            Button("Retake") { send(.retake) }
            Button("Discard", role: .destructive) { send(.discard) }
            if draft.heldAnswer != nil, let tag = draft.remote?.tag {
                Button("Use \(tag)", action: useHeldAnswer)
            }
            if developerMode.isOn {
                Button("Weighed mass") {
                    closeGrams()
                    showsWeighedMass = true
                }
            }
        }
        .accessibilityIdentifier("MealMenu")
    }

    /// The meal the dose is for: stored, it will have the attempt's identity, so it is not counted twice.
    private func subject(_ grams: Int?) -> Subject {
        Subject(id: draft.input.attempt, time: LocalInstant(draft.input.top.takenAt, in: .current), grams: grams)
    }

    /// Takes what was typed in the gram editor, whether or not the number pad was closed.
    private func closeGrams() {
        editor.close($editing, failed: $failed)
    }

    /// Applies the remote answer the order did not (12.4), over the corrections made so far.
    private func useHeldAnswer() {
        closeGrams()
        draft.corrections = editor.corrections
        draft.useHeldAnswer(database: services.foods)
        editor.take(draft)
    }

    private func record() async throws {
        closeGrams()
        var draft = draft
        draft.corrections = editor.corrections
        let meal = try await services.recorder.recordMeal(draft, extras: services.training.writing(
            attempt: draft.input.attempt, entry: developerMode.isOn ? logEntry : nil, weighed: weighed
        ))
        send(.recorded)
        recorded(meal)
    }

    /// The preset of records 4.7: the name and the total, with no macros. Nil while a preset may not have them.
    private var quickAdd: Preset? {
        editor.state.totals.carbohydrate.flatMap { try? Presets.validated(Preset(name: quickAddName, carbs: MealText.whole($0))) }
    }

    private func saveQuickAdd() {
        guard let quickAdd else { return }
        try? services.presets.save(quickAdd)
    }
}
