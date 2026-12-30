import Dosing
import Estimation
import Records
import SwiftUI
import Tokens
import UIKit

/// What a correction could not be written for, and so where `Couldn't save` shows (estimation
/// design, Error Handling).
enum FailedCorrection: Equatable {
    case row(Int)
    /// `Add a food`: the food has no row to show it beneath.
    case add
    /// A change to the whole meal, as `Portion eaten`.
    case meal
}

extension MealEditor {
    /// Applies an action of the user, one change for each part of a merged row (10.18). A write that
    /// throws leaves the state as it was, and `failed` then says where `Couldn't save` shows.
    @discardableResult
    func apply(_ changes: [Change], failed: Binding<FailedCorrection?>) -> Bool {
        guard let first = changes.first else { return true }
        do {
            try apply(changes.map { Correction(change: $0) })
            failed.wrappedValue = nil
            return true
        } catch {
            failed.wrappedValue = first.failure
            return false
        }
    }

    /// Closes the gram editor and applies what was typed in it. False where that could not be written.
    @discardableResult
    func close(_ editing: Binding<GramEditing?>, failed: Binding<FailedCorrection?>) -> Bool {
        apply(editing.wrappedValue.close(), failed: failed)
    }

    /// Applies an action after what was typed in the gram editor. Where the typed grams could not
    /// be written the action is not made either, so `Couldn't save` stays beneath their row.
    func apply(_ changes: [Change], closing editing: Binding<GramEditing?>, failed: Binding<FailedCorrection?>) {
        if close(editing, failed: failed) { apply(changes, failed: failed) }
    }
}

private extension Change {
    /// Where it shows that the change could not be written.
    var failure: FailedCorrection {
        switch self {
        case .food(let row, _, _), .amount(let row, _), .remove(let row), .restore(let row), .keepEstimate(let row): .row(row)
        case .split(let rows), .merge(let rows): rows.first.map(FailedCorrection.row) ?? .meal
        case .add: .add
        case .portion, .remote: .meal
        }
    }
}

/// `Portion eaten` (estimation 10.9): an inline picker for a page's menu, showing the fraction in effect.
struct PortionPicker: View {
    let editor: MealEditor
    @Binding var editing: GramEditing?
    @Binding var failed: FailedCorrection?

    var body: some View {
        Picker("Portion eaten", selection: Binding(
            get: { editor.state.fraction }, set: { editor.apply([.portion($0)], closing: $editing, failed: $failed) }
        )) {
            ForEach(Fraction.allCases, id: \.self) { Text(MealText.fraction($0)).tag($0) }
        }
        .pickerStyle(.inline)
    }
}

/// The list the review and meal detail share (estimation 9.1, 11.1): the photo with its outlines,
/// the total block, what the page puts beneath it, the signals, one row per food, `Add a food`
/// and the page's last rows. Every correction goes through the editor (section 10).
struct MealContent<Action: View, Footer: View>: View {
    let editor: MealEditor
    let photo: UIImage?
    let orientation: Estimation.Orientation
    let outlines: PhotoOutlines
    let services: MealServices
    let dose: SuggestedDoseModel
    /// The dose's subject for a total in whole grams, or for none.
    let subject: (Int?) -> Subject
    /// The open gram editor. The page holds it, to take what was typed before `Record` and on leaving.
    @Binding var editing: GramEditing?
    @Binding var failed: FailedCorrection?
    /// Whether this is meal detail, which adds `estimated N g` and `Placeholder estimate`.
    var recorded = false
    /// The page's own rows between the total block and the signals: the review's `Record`.
    @ViewBuilder var action: () -> Action
    /// The page's own rows after the foods: meal detail's capture line.
    @ViewBuilder var footer: () -> Footer

    /// The part tapped on the photo, by its number; the shown row that holds it is the selected one.
    @State private var selection: Int?
    @State private var showsWorking = false
    @State private var changing: Int?
    @State private var showsChange = false
    @State private var showsAdd = false

    /// The meal with what is being typed counted.
    private var state: MealState { editor.state(with: editing?.changes ?? []) }
    private var tier: ConfidenceTier? { state.estimate.tier.flatMap { ConfidenceTier(rawValue: $0.rawValue) } }
    private var markers: MealMarkers { MealMarkers(corrected: state.corrected, tag: state.modelTag) }
    private var totalGrams: Int? { state.totals.carbohydrate.map(MealText.whole) }

    var body: some View {
        ScrollViewReader { scroll in
            list
                // The list builds only the rows on screen, and an editor that is not built has no field
                // to bring up the number pad.
                .onChange(of: editing?.row) { showEditor(scroll) }
                // Once the pad is up there is room below the last row to bring the editor clear of the
                // pad's `Done`, which the list lets cover the number.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    withAnimation { showEditor(scroll) }
                }
        }
    }

    private func showEditor(_ scroll: ScrollViewProxy) {
        if editing != nil { scroll.scrollTo(Self.gramEditor, anchor: .center) }
    }

    /// The open gram editor's row in the list.
    private static var gramEditor: String { "GramEditor" }

    private var list: some View {
        List {
            rows
            footer()
        }
        .onChange(of: totalGrams, initial: true) { dose.subject = subject(totalGrams) }
        .task { await dose.observe() }
        .pageSheet(DoseWorkingPage.sheetName, isPresented: $showsWorking) {
            if let working = dose.working {
                DoseWorkingPage(working: working, tier: tier, markers: markers.words)
            }
        }
        .pageSheet(ChangeFoodSheet.sheetName, isPresented: $showsChange) { [changing] in
            if let changing, let row = state.shown(holding: changing) {
                changeSheet(for: row)
            }
        }
        .pageSheet(AddFoodSheet.sheetName, isPresented: $showsAdd) {
            AddFoodSheet(foods: services.foodIndex, merges: state.merges(changing: nil), add: add)
        }
    }

    @ViewBuilder
    private var rows: some View {
        Section {
            OutlinedPhoto(image: photo, outlines: outlines, orientation: orientation, rows: state.shown, selection: $selection)
                // Leaves the first screen room for the total, the dose and `Record` (9.7).
                .frame(height: Spacing.xxl * 6)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            total
            action()
        }
        let signals = Signals.of(state)
        if !signals.isEmpty {
            Section {
                ForEach(signals, id: \.self) { SignalRow(signal: $0) }
            }
        }
        Section {
            ForEach(state.shown) { row in
                foodRow(row)
            }
            Button("Add a food", systemImage: "plus") {
                closeGrams()
                showsAdd = true
            }
            .accessibilityIdentifier("AddFood")
            if failed == .add { couldntSave("add") }
        }
    }

    @ViewBuilder
    private var total: some View {
        let totals = state.totals
        let estimated = recorded ? state.estimatedTotal.map(MealText.whole) : nil
        if totals.carbohydrate != nil {
            TotalBlock(
                carbohydrate: totals.carbohydrate, plateMass: totals.plateMass, fat: totals.fat, markers: markers,
                suggestedDose: dose.working?.suggested, tier: tier,
                estimated: estimated.flatMap { $0 != totalGrams ? MealText.estimated($0) : nil },
                placeholder: recorded && state.estimate.stub
            ) {
                closeGrams()
                showsWorking = true
            }
        }
        if failed == .meal { couldntSave("meal") }
    }

    @ViewBuilder
    private func foodRow(_ row: MealState.ShownRow) -> some View {
        FoodRow(row: row, state: state, database: services.foods) {
            closeGrams()
            changing = row.number
            showsChange = true
        } editAmount: {
            edit(row.number)
        } setAmount: { amount in
            if state.amount(of: row).map(MealText.whole) != MealText.whole(amount) {
                apply(state.amounts(amount, of: row))
            }
        } restore: {
            apply(row.parts.map { .restore(row: $0.number) })
        } split: {
            apply([.split(rows: row.parts.map(\.number))])
        } merge: {
            // Every row of the food that is not removed (10.17).
            let food = state.foods.first { $0.parts.contains { $0.number == row.number } }
            apply([.merge(rows: food?.parts.map(\.number) ?? [])])
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !row.removed {
                Button("Remove", role: .destructive) { remove(row) }
            }
        }
        if let open = editing, open.row == row.number {
            // Whole grams from 0 to 9,999 (10.8).
            NumberField("Grams", entry: grams(of: open), unit: "g", focusedOnAppear: true) {
                // The field also loses the number pad to an editor opened on another row, which stays.
                if editing?.row == row.number { closeGrams() }
            }
            .accessibilityIdentifier("GramEditor")
            .id(Self.gramEditor)
        }
        if case .row(let number) = failed, row.parts.contains(where: { $0.number == number }) { couldntSave("\(row.number)") }
    }

    private func couldntSave(_ name: String) -> some View {
        Text(SaveButton.failureLine)
            .font(.metadata)
            .foregroundStyle(Color.textSecondary)
            .accessibilityIdentifier("CouldntSave.\(name)")
    }

    /// Applies an action after what was typed in the gram editor.
    private func apply(_ changes: [Change]) {
        editor.apply(changes, closing: $editing, failed: $failed)
    }

    private func remove(_ row: MealState.ShownRow) {
        apply(row.parts.map { .remove(row: $0.number) })
    }

    private func closeGrams() {
        editor.close($editing, failed: $failed)
    }

    /// Opens the gram editor on the shown row that holds a row.
    private func edit(_ row: Int) {
        closeGrams()
        editing = GramEditing(row: row, in: state)
    }

    /// What is typed in a row's editor. A key that arrives once another row's is open is dropped.
    private func grams(of open: GramEditing) -> Binding<NumberEntry> {
        Binding {
            if let editing, editing.row == open.row { editing.entry } else { open.entry }
        } set: { entry in
            if editing?.row == open.row { editing?.entry = entry }
        }
    }

    private func changeSheet(for row: MealState.ShownRow) -> some View {
        ChangeFoodSheet(
            row: row, shortlist: Shortlist.make(for: row, in: state.estimate, store: services.store, db: services.foods),
            foods: services.foodIndex, merges: state.merges(changing: row), estimated: valuesToKeep(row)
        ) { choice, source in
            apply(row.parts.map { .food(row: $0.number, to: choice, from: source) })
        } remove: {
            remove(row)
        } keep: {
            apply([.keepEstimate(row: row.number)])
        }
    }

    /// What `Keep` returns a changed row to, where it is not merged (10.2). A row a remote model
    /// made without measurements has no estimate to return to (12.8).
    private func valuesToKeep(_ row: MealState.ShownRow) -> MealState.Values? {
        guard !row.isMerged, let estimated = row.parts[0].estimated, estimated != row.parts[0].current else { return nil }
        return estimated
    }

    /// The food joins as a new row at one serving or 100 g, with the gram editor open on the row that
    /// shows it (10.12).
    private func add(_ food: Food) {
        let number = state.nextRowNumber
        apply([.add(row: number, food: food.id, grams: MealState.startingGrams(of: food))])
        if state.rows.contains(where: { $0.number == number }) { edit(number) }
    }
}
