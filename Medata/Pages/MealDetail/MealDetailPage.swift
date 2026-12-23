import Dosing
import Estimation
import Records
import SwiftUI
import Tokens

/// Meal detail (estimation section 11), pushed by a meal's row on Records and the Graph. It reads
/// the meal through database observation (11.3), so a change made here, or the meal's deletion,
/// shows at once; a deleted meal pops the page. An event with no meal stored shows an empty page.
struct MealDetailPage: View {
    /// The meal's event.
    let meal: UUID
    /// Nil where the food database failed its load checks.
    let meals: MealServices?

    @Environment(\.dismiss) private var dismiss
    @State private var recorded: RecordedMeal?

    var body: some View {
        Group {
            if let meals, let recorded {
                MealDetail(recorded: recorded, meals: meals)
            } else {
                List {}
                    .accessibilityIdentifier("MealDetailPage")
            }
        }
        .task(id: meal) {
            guard let meals else { return }
            for await value in meals.store.observe(meal) {
                if value == nil, recorded != nil {
                    dismiss()
                }
                recorded = value
            }
        }
    }
}

/// The page over one stored meal: the review's shared elements, the `estimated N g` line and the
/// capture line; each correction is written as it is made (10.1, 11.1, 11.2).
private struct MealDetail: View {
    let recorded: RecordedMeal
    let meals: MealServices

    @State private var editor: MealEditor
    @State private var dose: SuggestedDoseModel
    @State private var photo: UIImage?
    @State private var outlines: PhotoOutlines?
    @State private var selected: Int?
    @State private var editing: GramEditing?
    /// Where the last correction could not be written: a row's number, or nil with `failedOnMeal`.
    @State private var failedRow: Int?
    @State private var failedOnMeal = false
    @State private var deleteFailed = false
    @State private var showsWorking = false
    @State private var foodSheet = ChangeFoodSheet.Purpose.add
    @State private var showsFoodSheet = false

    init(recorded: RecordedMeal, meals: MealServices) {
        self.recorded = recorded
        self.meals = meals
        _editor = State(initialValue: MealEditor(meal: recorded, id: recorded.event.id, store: meals.store))
        _dose = State(initialValue: meals.suggestedDose(.at(LocalInstant(of: recorded.event))))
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
                    totals: state.totals, corrected: state.corrected, tag: state.modelTag, dose: dose.working?.suggested, tier: tier,
                    placeholder: recorded.estimate.stub
                ) { showsWorking = true }
                if let estimated {
                    Text(MealFormat.estimated(estimated))
                        .font(.metadata)
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("MealEstimatedTotal")
                }
                Text(captureLine)
                    .font(.metadata)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("MealCaptureLine")
                if failedOnMeal {
                    Text(SaveButton.failureLine)
                        .font(.metadata)
                }
            }
            let signals = Signals.of(state)
            if !signals.isEmpty {
                Section {
                    ForEach(signals, id: \.self) { SignalRow(signal: $0) }
                }
            }
            Section {
                MealFoodRows(state: state, database: meals.foodDatabase, editing: $editing, failed: failedRow, change: append, closeEditor: closeEditor) { row in
                    presentFoodSheet(.change(row.number))
                } addFood: {
                    presentFoodSheet(.add)
                }
            }
        }
        .listSectionSpacing(.compact)
        .accessibilityIdentifier("MealDetailPage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { menu }
        }
        .onDisappear(perform: closeEditor)
        .task { await loadFiles() }
        .task { await dose.observe() }
        .onChange(of: subject, initial: true) { dose.subject = subject }
        .onChange(of: recorded.corrections) {
            // Only another writer can make these differ: this page's own writes are already in the editor.
            if editor.corrections != recorded.corrections {
                editor = MealEditor(meal: recorded, id: recorded.event.id, store: meals.store)
            }
        }
        .pageSheet(DoseWorkingPage.sheetName, isPresented: $showsWorking) {
            if let working = dose.working {
                DoseWorkingPage(working: working, tier: tier, markers: markers)
            }
        }
        .pageSheet(ChangeFoodSheet.sheetName, isPresented: $showsFoodSheet) { [foodSheet] in
            NavigationStack { ChangeFoodSheet(purpose: foodSheet, state: state, meals: meals, change: append) }
        }
        .alert("Delete failed", isPresented: $deleteFailed) {}
    }

    // MARK: The menu (10.9, 11.2)

    private var menu: some View {
        Menu {
            Picker("Portion eaten", selection: portion) {
                ForEach(Fraction.allCases, id: \.self) { fraction in
                    Text(MealMenuCopy.fraction(fraction)).tag(fraction)
                }
            }
            .pickerStyle(.inline)
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            weighedMass
        } label: {
            Label("Meal", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("MealMenu")
    }

    /// The slot for `Weighed mass`, which training fills while developer mode is on (11.2).
    @ViewBuilder
    private var weighedMass: some View {}

    private var portion: Binding<Fraction> {
        Binding { state.fraction } set: { append(.portion($0)) }
    }

    /// Deletes the event, which takes every row and file of the meal with it (8.8); the observation
    /// then finds no meal and the page pops.
    private func delete() {
        let (deletion, seq) = (meals.deletion, recorded.event.seq)
        Task {
            do {
                _ = try await deletion.delete(.rows(events: [seq], readings: []))
            } catch {
                deleteFailed = true
            }
        }
    }

    // MARK: Corrections

    /// Written as it is made; a write that throws changes nothing and shows `Couldn't save` beneath
    /// the row, or beneath the total for a change to the whole meal (10.1). An added food opens with
    /// its gram editor (10.12).
    private func append(_ change: Change) {
        write([editing.close(), change].compactMap { $0 })
    }

    /// Closes the gram editor; what was typed is written.
    private func closeEditor() {
        if let typed = editing.close() {
            write([typed])
        }
    }

    /// Writes the changes in order, stopping at one that cannot be written.
    private func write(_ changes: [Change]) {
        let corrections = changes.map(meals.correction)
        Task {
            for correction in corrections {
                let change = correction.change
                do {
                    try await editor.append(correction)
                    (failedRow, failedOnMeal) = (nil, false)
                    if case .add(let row, _, _) = change {
                        editing = GramEditing(row: row, in: editor.state)
                    }
                } catch {
                    (failedRow, failedOnMeal) = (change.row, change.row == nil)
                    return
                }
            }
        }
    }

    /// Sets what the sheet is for in the same step as presenting it.
    private func presentFoodSheet(_ purpose: ChangeFoodSheet.Purpose) {
        foodSheet = purpose
        showsFoodSheet = true
    }

    // MARK: Files

    /// The top-down photo and its mask; a file that is missing or unreadable leaves the placeholder,
    /// or the photo without outlines, and blocks nothing (8.4).
    private func loadFiles() async {
        let (artefacts, id, estimate, orientation) = (meals.artefacts, recorded.event.id, recorded.estimate, recorded.displayOrientation)
        let read = { (name: String) in artefacts.url(meal: id, name: name).flatMap { try? Data(contentsOf: $0) } }
        let mask = read("top.mask.png").flatMap { try? FoodMask(png: $0, photoWidth: estimate.photoSize.width) }
        photo = read("top.heic").flatMap { PhotoOutlines.image($0, orientation: orientation) }
        outlines = PhotoOutlines(mask: mask, foods: estimate.foods, photoSize: estimate.photoSize, orientation: orientation)
    }

    // MARK: Derived

    /// The estimated total, while it exists and the total shown differs from it (11.1).
    private var estimated: Int? {
        guard let estimated = state.estimatedTotal.map(MealFormat.whole) else { return nil }
        return state.totals.carbohydrate.map(MealFormat.whole) == estimated ? nil : estimated
    }

    private var captureLine: String {
        MealFormat.captureLine(path: recorded.estimate.path, method: recorded.estimate.chosen?.rawValue, time: recorded.event.time)
    }

    /// Passed to the pill and its working only (6.5).
    private var tier: ConfidenceTier? {
        recorded.estimate.tier.map(ConfidenceTier.init)
    }

    /// The meal at its own time, so dosing does not count it twice.
    private var subject: Subject {
        Subject(id: recorded.event.id, time: LocalInstant(of: recorded.event), grams: state.totals.carbohydrate.map(MealFormat.whole))
    }

    private var markers: [String] {
        (state.corrected ? [CorrectedMarker.copy] : []) + [state.modelTag].compactMap { $0 }
    }
}
