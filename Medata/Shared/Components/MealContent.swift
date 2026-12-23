import Dosing
import Estimation
import Records
import SwiftUI
import Tokens
import UIKit

/// What a correction could not be written for (estimation design, Error Handling).
enum FailedCorrection: Equatable {
    case row(Int)
    /// A change to the whole meal, as `Portion eaten`.
    case meal
}

extension MealEditor {
    /// Applies a correction by the user. A write that throws leaves the state as it was, and
    /// `failed` then says where `Couldn't save` shows.
    func apply(_ change: Change, failed: Binding<FailedCorrection?>) {
        do {
            try apply(Correction(change: change))
            failed.wrappedValue = nil
        } catch {
            failed.wrappedValue = change.editedRow.map { .row($0) } ?? .meal
        }
    }
}

private extension Change {
    var editedRow: Int? {
        switch self {
        case .food(let row, _, _), .amount(let row, _), .remove(let row), .restore(let row), .keepEstimate(let row), .add(let row, _, _): row
        case .portion, .remote: nil
        }
    }
}

/// `Portion eaten` (estimation 10.9): an inline picker for a page's menu, showing the fraction in effect.
struct PortionPicker: View {
    let editor: MealEditor
    @Binding var failed: FailedCorrection?

    var body: some View {
        Picker("Portion eaten", selection: Binding(get: { editor.state.fraction }, set: { editor.apply(.portion($0), failed: $failed) })) {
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
    @Binding var failed: FailedCorrection?
    /// Whether this is meal detail, which adds `estimated N g` and `Placeholder estimate`.
    var recorded = false
    /// The page's own rows between the total block and the signals: the review's `Record`.
    @ViewBuilder var action: () -> Action
    /// The page's own rows after the foods: meal detail's capture line.
    @ViewBuilder var footer: () -> Footer

    @State private var selection: Int?
    @State private var showsWorking = false
    @State private var changing: Int?
    @State private var showsChange = false
    @State private var showsAdd = false
    /// The row whose gram editor is open, and what is typed in it.
    @State private var editing: Int?
    @State private var grams = NumberEntry(decimals: 0, maximum: Int(MealState.amountRange.upperBound))

    private var state: MealState { editor.state }
    private var tier: ConfidenceTier? { state.estimate.tier.flatMap { ConfidenceTier(rawValue: $0.rawValue) } }
    private var markers: MealMarkers { MealMarkers(corrected: state.corrected, tag: state.modelTag) }
    private var totalGrams: Int? { state.totals.carbohydrate.map(MealText.whole) }

    var body: some View {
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
            if let row = state.rows.first(where: { $0.number == changing }) {
                changeSheet(for: row)
            }
        }
        .pageSheet(AddFoodSheet.sheetName, isPresented: $showsAdd) {
            AddFoodSheet(foods: services.foods.foods.filter { $0.kind == .solid }, add: add)
        }
    }

    @ViewBuilder
    private var rows: some View {
        Section {
            OutlinedPhoto(image: photo, outlines: outlines, orientation: orientation, rows: state.rows, selection: $selection)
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
            ForEach(state.rows) { row in
                foodRow(row)
            }
            Button("Add a food", systemImage: "plus") { showsAdd = true }
                .accessibilityIdentifier("AddFood")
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
            ) { showsWorking = true }
        }
        if failed == .meal { couldntSave("meal") }
    }

    @ViewBuilder
    private func foodRow(_ row: MealState.Row) -> some View {
        FoodRow(row: row, state: state, database: services.foods) {
            changing = row.number
            showsChange = true
        } editAmount: {
            edit(row)
        } setAmount: { amount in
            if state.amount(of: row).map(MealText.whole) != MealText.whole(amount) {
                editor.apply(.amount(row: row.number, grams: amount), failed: $failed)
            }
        } restore: {
            editor.apply(.restore(row: row.number), failed: $failed)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !row.removed {
                Button("Remove", role: .destructive) { editor.apply(.remove(row: row.number), failed: $failed) }
            }
        }
        if editing == row.number {
            // Whole grams from 0 to 9,999 (10.8). Stored as the field loses the number pad.
            NumberField("Grams", entry: $grams, unit: "g", focusedOnAppear: true) {
                if let typed = grams.value, state.amount(of: row).map(MealText.whole) != MealText.whole(typed) {
                    editor.apply(.amount(row: row.number, grams: typed), failed: $failed)
                }
                editing = nil
            }
            .accessibilityIdentifier("GramEditor")
        }
        if failed == .row(row.number) { couldntSave("\(row.number)") }
    }

    private func couldntSave(_ name: String) -> some View {
        Text(SaveButton.failureLine)
            .font(.metadata)
            .foregroundStyle(Color.textSecondary)
            .accessibilityIdentifier("CouldntSave.\(name)")
    }

    private func edit(_ row: MealState.Row) {
        grams = NumberEntry(decimals: 0, maximum: Int(MealState.amountRange.upperBound), prefilled: state.amount(of: row).map(MealText.whole))
        editing = row.number
    }

    private func changeSheet(for row: MealState.Row) -> some View {
        // A row a remote model made without measurements has no estimate to return to (12.8).
        let revertible = state.estimate.foods.first { $0.number == row.number }?.origin == .device
        return ChangeFoodSheet(
            row: row, shortlist: Shortlist.make(for: row, in: state.estimate, store: services.store, db: services.foods),
            allFoods: Shortlist.allFoods(for: row, db: services.foods),
            offersKeep: revertible && row.estimated.map { $0 != row.current } == true
        ) { choice, source in
            editor.apply(.food(row: row.number, to: choice, from: source), failed: $failed)
        } remove: {
            editor.apply(.remove(row: row.number), failed: $failed)
        } keep: {
            editor.apply(.keepEstimate(row: row.number), failed: $failed)
        }
    }

    /// The food joins as a new row at one serving or 100 g, with the gram editor open (10.12).
    private func add(_ food: Food) {
        let number = state.nextRowNumber
        editor.apply(.add(row: number, food: food.id, grams: MealState.startingGrams(of: food)), failed: $failed)
        if let row = state.rows.first(where: { $0.number == number }) { edit(row) }
    }
}
