import Dosing
import Estimation
import Records
import SwiftUI
import Tokens

/// The meal review (estimation section 9; copy from `visual/pages/meal-review.md`): the photo with
/// outlines, the total with the suggested dose and the mass line, `Record`, then the signals and the
/// food rows. It holds the estimate and its corrections in memory only (9.6), and reads nothing from
/// the camera, so `Record`, `Retake` and `Discard` work whatever its state (9.9). Going back from it
/// is `Retake`. A remote answer the order applied is among its corrections; one it held is applied
/// by `Use <model tag>` (12.4).
struct MealReviewPage: View {
    let meals: MealServices
    /// Sends `recorded`, `retake` and `discard` to the capture flow.
    let send: (CaptureFlow.Event) -> Void
    /// Given the meal's identifier once it is recorded; through it dosing opens the insulin sheet (dosing 8.6).
    let recorded: (UUID) -> Void

    /// The draft as the flow gave it, with a held answer and the remote record changed by `Use`.
    @State private var draft: MealDraft
    @State private var editor: MealEditor
    @State private var dose: SuggestedDoseModel
    @State private var photo: UIImage?
    @State private var outlines: PhotoOutlines?
    @State private var selected: Int?
    @State private var editing: GramEditing?
    @State private var showsWorking = false
    @State private var foodSheet = ChangeFoodSheet.Purpose.add
    @State private var showsFoodSheet = false
    @State private var asksQuickAddName = false
    @State private var quickAddName = ""

    init(draft: MealDraft, meals: MealServices, send: @escaping (CaptureFlow.Event) -> Void, recorded: @escaping (UUID) -> Void) {
        self.meals = meals
        self.send = send
        self.recorded = recorded
        _draft = State(initialValue: draft)
        _editor = State(initialValue: MealEditor(estimate: draft.estimate, corrections: draft.corrections, database: meals.foodDatabase))
        _dose = State(initialValue: meals.suggestedDose(.present))
    }

    /// The meal as shown: with the grams typed so far, while the gram editor is open.
    private var state: MealState {
        var state = editor.state
        if let typed = editing?.change {
            state.apply(meals.correction(typed))
        }
        return state
    }

    var body: some View {
        List {
            Section {
                OutlinedPhoto(
                    photo: photo, outlines: outlines, added: PhotoOutlines.added(state.rows),
                    removed: Set(state.rows.filter(\.removed).map(\.number)), selected: $selected
                )
                .containerRelativeFrame(.vertical) { length, _ in length * 0.42 }
                .listRowInsets(EdgeInsets())
            }
            Section {
                TotalBlock(
                    totals: state.totals, corrected: state.corrected, tag: state.modelTag, dose: dose.working?.suggested, tier: tier
                ) { showsWorking = true }
                SaveButton(MealFormat.recordLabel(total: state.totals.carbohydrate), close: closeAfterRecord, write: record)
                    .accessibilityIdentifier("MealRecord")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            let signals = Signals.of(state)
            if !signals.isEmpty {
                Section {
                    ForEach(signals, id: \.self) { SignalRow(signal: $0) }
                }
            }
            Section {
                MealFoodRows(state: state, database: meals.foodDatabase, editing: $editing, change: apply, closeEditor: closeEditor) { row in
                    presentFoodSheet(.change(row.number))
                } addFood: {
                    presentFoodSheet(.add)
                }
            }
        }
        .listSectionSpacing(.compact)
        .accessibilityIdentifier("MealReviewPage")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { menu }
        }
        .task {
            if outlines == nil {
                photo = PhotoOutlines.image(draft.input.top.photo, orientation: draft.input.top.displayOrientation)
                outlines = PhotoOutlines(
                    mask: draft.estimate.topMask, foods: draft.estimate.foods, photoSize: draft.input.top.size,
                    orientation: draft.input.top.displayOrientation
                )
            }
        }
        .task { await dose.observe() }
        .onChange(of: subject, initial: true) { dose.subject = subject }
        .pageSheet(DoseWorkingPage.sheetName, isPresented: $showsWorking) {
            if let working = dose.working {
                DoseWorkingPage(working: working, tier: tier, markers: markers)
            }
        }
        .pageSheet(ChangeFoodSheet.sheetName, isPresented: $showsFoodSheet) { [foodSheet] in
            NavigationStack { ChangeFoodSheet(purpose: foodSheet, state: state, meals: meals, change: apply) }
        }
        .alert("Save as quick-add", isPresented: $asksQuickAddName) {
            TextField("Name", text: $quickAddName)
                .accessibilityIdentifier("QuickAddName")
            Button("Save", action: saveQuickAdd)
                .disabled(quickAddPreset == nil)
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: The menu (10.9, 10.13, 10.14)

    private var menu: some View {
        Menu {
            Picker("Portion eaten", selection: portion) {
                ForEach(Fraction.allCases, id: \.self) { fraction in
                    Text(MealMenuCopy.fraction(fraction)).tag(fraction)
                }
            }
            .pickerStyle(.inline)
            Button("Save as quick-add", systemImage: "plus.square.on.square") {
                quickAddName = QuickAddName.make(state.rows.filter { !$0.removed }.map(\.current.name))
                asksQuickAddName = true
            }
            .disabled(QuickAddName.carbs(state.totals.carbohydrate) == nil)
            if draft.held != nil, let tag = draft.remote?.tag {
                Button("Use \(tag)", systemImage: "sparkles", action: useHeld)
                    .accessibilityIdentifier("UseRemote")
            }
            Button("Retake", systemImage: "camera") { send(.retake) }
            Button("Discard", systemImage: "trash", role: .destructive) { send(.discard) }
            weighedMass
        } label: {
            Label("Meal", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("MealMenu")
    }

    /// The slot for `Weighed mass`, which training fills while developer mode is on (10.13).
    @ViewBuilder
    private var weighedMass: some View {}

    /// Set in the same turn, so the menu shows the fraction in effect at once (10.9).
    private var portion: Binding<Fraction> {
        Binding { state.fraction } set: { apply(.portion($0)) }
    }

    private var quickAddPreset: Preset? {
        QuickAddName.carbs(state.totals.carbohydrate).flatMap { try? Presets.validated(Preset(name: quickAddName, carbs: $0)) }
    }

    /// Creates the preset of records 4.7; it keeps no reference to the meal.
    private func saveQuickAdd() {
        if let preset = quickAddPreset {
            try? meals.presets.save(preset)
        }
    }

    // MARK: Corrections and Record

    /// An added food opens with its gram editor (10.12).
    private func apply(_ change: Change) {
        closeEditor()
        editor.apply(meals.correction(change))
        if case .add(let row, _, _) = change {
            editing = GramEditing(row: row, in: editor.state)
        }
    }

    /// Closes the gram editor; what was typed becomes a correction.
    private func closeEditor() {
        if let typed = editing.close() {
            editor.apply(meals.correction(typed))
        }
    }

    /// `Use <model tag>`: the held answer as one correction by the model, applied by the user (12.4).
    private func useHeld() {
        closeEditor()
        if let correction = draft.useHeld(at: meals.now(), database: meals.foodDatabase) {
            editor.apply(correction)
        }
    }

    /// Sets what the sheet is for in the same step as presenting it.
    private func presentFoodSheet(_ purpose: ChangeFoodSheet.Purpose) {
        foodSheet = purpose
        showsFoodSheet = true
    }

    /// The draft with the corrections made here, written as one record (8.1).
    private func record() async throws {
        closeEditor()
        var draft = draft
        draft.corrections = editor.corrections
        try await meals.record(draft)
    }

    /// Once the write has succeeded: the flow closes the cover, the observers hear of the meal, and the
    /// shell is given its identifier (9.5).
    private func closeAfterRecord() {
        send(.recorded)
        let (observers, attempt) = (meals.observers, draft.id)
        Task.detached(priority: .utility) { observers.mealRecorded(attempt: attempt) }
        recorded(attempt)
    }

    // MARK: Derived

    /// Passed to the pill and its working only (6.5).
    private var tier: ConfidenceTier? {
        draft.estimate.tier.map(ConfidenceTier.init)
    }

    /// The meal's identity, so dosing does not count it twice once it is stored.
    private var subject: Subject {
        Subject(id: draft.id, time: LocalInstant(draft.input.top.takenAt, in: .current), grams: state.totals.carbohydrate.map(MealFormat.whole))
    }

    private var markers: [String] {
        (state.corrected ? [CorrectedMarker.copy] : []) + [state.modelTag].compactMap { $0 }
    }
}

/// The menu's copy (`visual/pages/meal-review.md`, Menu).
enum MealMenuCopy {
    static func fraction(_ fraction: Fraction) -> String {
        switch fraction {
        case .all: "All"
        case .threeQuarters: "¾"
        case .half: "½"
        case .quarter: "¼"
        }
    }
}
